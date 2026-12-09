function R = lake_channel(file, opt)
% LAKE_CHANNEL  Phan tich kenh thuy am tu MOT file dump bang goc khi dang phat vong tham do (make_probe).
%   R = lake_channel(file, opt)
%   file : dump cua rx_log ('*_dump.txt', co RAW_BEGIN...RAW_END) hoac raw.bin (XSCT, lenh D)
%   opt  : .meta (struct hoac duong dan probe_meta.mat; mac dinh probe_meta.mat trong matlab/,
%                 khong co file thi tao lai bang make_probe)
%          .gain (gain_shift luc chup, de quy ve dBFS; mac dinh doc tu dong tuong ung cua runs.csv
%                 canh file dump (hoac data/runs.csv) neu co, khong thi NaN)
%          .tag .dist_m .depth_tx_m .depth_rx_m .water_m .temp_c .note   (metadata diem do)
%          .plot (true) .save (true) .summary_csv (data/lake_summary.csv; '' = khong ghi)
%          .verbose (true)
%
%   Cac buoc (tieu de [1]..[11] trong ma): loc phoi hop chirp (thu ca hai chieu quy uoc DDC),
%   tim chirp (nguong + che do SNR thap: cong khong ket hop theo luoi 0,4 s / 4 s), dap ung xung,
%   trai tre, H(f) + bang thong ket hop, bien doi theo thoi gian, tone (CFO), SNR, khung OFDM,
%   nhieu, kiem tra lien tuc giua cac goi DMA.
%   Muc dBFS: adc = |bb| / (4096 * 2^gain * FIR_GAIN), FIR_GAIN = 0,5 nhu app -- he so CHUA kiem
%   chung, chi tin chenh lech giua cac lan do cung gain.
%   Khong dung toolbox; chay duoc tren Octave.
if nargin < 2, opt = struct(); end
here = fileparts(mfilename('fullpath'));
opt = defopt(opt, 'meta', fullfile(here, 'probe_meta.mat'));
opt = defopt(opt, 'gain', []);
opt = defopt(opt, 'tag', '');
opt = defopt(opt, 'dist_m', NaN);  opt = defopt(opt, 'depth_tx_m', NaN);
opt = defopt(opt, 'depth_rx_m', NaN);  opt = defopt(opt, 'water_m', NaN);
opt = defopt(opt, 'temp_c', NaN);  opt = defopt(opt, 'note', '');
opt = defopt(opt, 'plot', true);  opt = defopt(opt, 'save', true);
if ~isfield(opt, 'summary_csv'), opt.summary_csv = fullfile(here, 'data', 'lake_summary.csv'); end
opt = defopt(opt, 'verbose', true);
vb = opt.verbose;

P   = ofdm_params();
fsb = P.fsb;
FIR_GAIN = 0.5;
meta = load_meta(opt.meta, P);
[~, Hf] = lake_ddc([], P);
PER  = meta.period_bb;                     % 32000
CH0  = meta.chirp_t0_bb(:).';              % 8000 + 3200 i
LC   = meta.chirp_len_bb;                  % 800
WIN  = (-16:320).';                        % -2 ms .. +40 ms quanh tia manh nhat
TAU  = WIN / fsb * 1e3;                    % ms
TONE_USE = round([0.52 0.98] * fsb);       % phan giua doan tone (bo suon cos + da duong)
CH_TRIM  = round(0.005 * fsb);             % bo 5 ms hai dau chirp khi do cong suat
SIL_USE  = round([-0.20 0.48] * fsb);      % 3,80 s vong truoc .. 0,48 s (bo duoi vang sau OFDM)
OFDM_T0  = meta.ofdm_bb(1);

[r, rinfo] = read_dump_samples(file);
N  = numel(r);
assert(N > 2 * LC, 'Dump qua ngan (%d mau)', N);

% ---- gain -> dBFS ----
gain = opt.gain;  gsrc = 'opt';
if isempty(gain), [gain, gsrc] = lookup_gain(file, here); end
if isnan(gain), sc = NaN; else, sc = 1 / (4096 * 2^gain * FIR_GAIN); end
db20 = @(a) 20 * log10(a * sc);  db10 = @(p) 10 * log10(p * sc^2);

R = init_result(opt, file, N, gain);
R.gain_src = gsrc;
R.npkt = N / 4096;
warn = {};

% ---- muc dinh, bao hoa ----
R.peak_lsb  = max(abs(r));
R.clip16    = sum(abs(real(r)) >= 32767 | abs(imag(r)) >= 32767);
R.peak_dbfs = db20(R.peak_lsb);
if R.clip16 > 0 || R.peak_dbfs > -3
    warn{end + 1} = sprintf('BAO HOA: dinh %.1f dBFS, %d mau cham int16 -> giam amp hoac gain', ...
                            R.peak_dbfs, R.clip16);
end

%% [1] loc phoi hop chirp, thu ca hai chieu
cn  = meta.chirp_bb(:) / norm(meta.chirp_bb);
oa  = abs(xcorr_fft(r, cn));  ob = abs(xcorr_fft(r, conj(cn)));
ma  = max(oa);  mb = max(ob);
if mb > ma * 10^(1.5 / 20)
    R.ddc_dir = 'nguoc';  r = conj(r);
elseif ma > mb * 10^(1.5 / 20)
    R.ddc_dir = 'thuan';
else
    R.ddc_dir = 'khong ro';
end
R.dir_ratio_db = 20 * log10(max(ma, mb) / max(min(ma, mb), eps));
om = xcorr_fft(r, cn);                                   % loc phoi hop (phat hien, snr_corr)
cw = cn .* hamming_(LC);  cw = cw / norm(cw);            % trong so Hamming (LFM: = cua so pho) -> bup phu thap
ow = xcorr_fft(r, cw);                                   % dung cho dap ung xung
Nv = N - LC + 1;                                         % om(n) hop le voi n <= Nv
a  = abs(om).^2;

%% [2] tim chirp: pha vong (che do SNR thap) + nguong tung chirp
cy = find_cycle(a(1:Nv), meta, N);
cy = refine_with_tone(cy, r, a(1:Nv), meta, N, TONE_USE);   % tone: khu lech o chirp, xac nhan o SNR thap
R.tone_peak_db = cy.tone_db;  R.tone_thr_db = cy.tone_thr_db;  R.cycle_z_chirp = cy.z_chirp;
R.cycle_tone_c0 = cy.tone_c0;  R.cycle_zw = cy.zw;
R.cycle_found = cy.found;  R.cycle_z = cy.z;  R.cycle_c0 = cy.c0;  R.drift_ppm = cy.eps * 1e6;
R.fold04 = cy.fold04;
idx_of = @(t_rel) cy.c0 + round(t_rel * (1 + cy.eps)) + 1;     % chi so 1-based tu thoi diem trong vong
mlist = cy.mmin:cy.mmax;

% chi so n ma cua so tuong quan [n, n+LC-1] nam tron trong im lang (khong cham tone ke tiep)
silv = [];
if cy.found
    for m = mlist
        i1 = idx_of(m * PER + SIL_USE(1));  i2 = idx_of(m * PER + SIL_USE(2)) - LC;
        silv = [silv, max(i1, 1):min(i2, Nv)]; %#ok<AGROW>
    end
end
if numel(silv) > 400
    floor_med = median(abs(om(silv)));
else
    floor_med = median(abs(om(1:Nv)));
end
R.corr_floor = floor_med;

slots = zeros(0, 4);                                      % [m i pk_du_doan det]
pkl = [];  detl = [];
if cy.found
    for m = mlist
        for i = 1:numel(CH0)
            pp = idx_of(m * PER + CH0(i));
            if pp + WIN(1) - 16 < 1 || pp + WIN(end) + 16 > Nv, continue; end
            w  = pp + (-16:16);
            [mx, j] = max(abs(om(w)));
            det = mx > 4 * floor_med;
            if det
                [~, j2] = max(abs(ow(w)));  pk = w(j2);
            else
                w1 = pp + (-1:1);  [~, j2] = max(abs(ow(w1)));  pk = w1(j2);
            end
            slots(end + 1, :) = [m i pp det]; %#ok<AGROW>
            pkl(end + 1) = pk; %#ok<AGROW>
            detl(end + 1) = det; %#ok<AGROW>
        end
    end
end
R.n_slots = size(slots, 1);
R.n_chirp = sum(detl);
if ~cy.found || R.n_slots == 0
    R.chirp_mode = 'none';
elseif R.n_chirp >= 0.5 * R.n_slots
    R.chirp_mode = 'cao';
else
    R.chirp_mode = 'thap';
end
switch R.chirp_mode
    case 'cao',  use = detl == 1;
    case 'thap', use = true(size(detl));
    otherwise,   use = false(size(detl));
end
pku = pkl(use);  slu = slots(use, :);
K = numel(pku);
R.n_chirp_used = K;
R.chirp_pk = pkl;  R.chirp_det = detl;  R.chirp_slot = slots;

%% [3] dap ung xung
ref = make_ref(cn, cw, WIN);                              % dap ung cua chinh he do (chirp sach)
R.tau_ms = TAU;
if K > 0
    C = zeros(numel(WIN), K);  mainc = zeros(1, K);
    for k = 1:K
        C(:, k) = ow(pku(k) + WIN);  mainc(k) = ow(pku(k));
    end
    gn  = sqrt(mean(abs(mainc).^2));
    cir = C .* repmat(exp(-1j * angle(mainc)), numel(WIN), 1) / gn;
    pdp = mean(abs(cir).^2, 2);
    pdc = abs(mean(cir, 2)).^2;
    if numel(silv) > 400
        nf = mean(abs(ow(silv)).^2) / gn^2;
    else
        nf = median(pdp(TAU >= 30));
    end
    R.cir = cir;  R.pdp = pdp;  R.pdp_coh = pdc;  R.pdp_nf = nf;  R.pdp_coh_nf = nf / K;
    R.main_amp = abs(mainc);                              % |tia chinh| sau loc trong so (LSB)
    R.main_phase_deg = angle(mainc) * 180 / pi;

    %% [4] trai tre (PDP trung binh, tru nhieu)
    % Mau "dang ke" khi vuot nhieu it nhat 6 dB theo MOT trong hai cach (nguong chon de bao dong gia
    % tren ca cua so 337 mau < ~2 %):
    %   - PDP trung binh (khong ket hop): pdp >= nf * (1 + 6/sqrt(K))  (K = 1: 7 nf = +8,5 dB)
    %   - PDP ket hop (cong phuc sau khi bu pha tia chinh, nhieu giam K lan): pdc >= 10 nf / K
    % Cong suat dung de tinh la pdp - nf (khong ket hop, khong lech), dai dong toi da 30 dB.
    thr = nf * (1 + 6 / sqrt(K));
    thc = 10 * nf / K;
    pkp = max(pdp);
    pc  = pdp - nf;
    sel = (pdp >= thr | pdc >= thc) & pc >= pkp * 10^(-30 / 10);
    pc(~sel) = 0;  pc = max(pc, 0);
    R.pdp_thr = thr;  R.pdp_coh_thr = thc;  R.pdp_sel = sel;
    [R.tau_mean_ms, R.tau_rms_raw_ms] = moments(pc, TAU);
    [~, sys_rms] = moments(ref.pdp .* (ref.pdp >= 1e-3), TAU);
    R.tau_sys_ms = sys_rms;
    R.tau_rms_ms = sqrt(max(R.tau_rms_raw_ms^2 - sys_rms^2, 0));
    R.excess10_ms = last_above(pc, TAU, pkp * 0.1);
    R.excess20_ms = last_above(pc, TAU, pkp * 0.01);
    % cac tia: CLEAN tren CIR trung binh ket hop voi dap ung he do da biet (tach duoc tia cach 4 mau)
    [R.path_delay_smp, R.path_power_db] = clean_taps(mean(cir, 2), ref.cir, WIN, max(thc, 1e-3 * max(pdc)));
    R.n_paths = numel(R.path_delay_smp);
    if R.excess20_ms > 4
        warn{end + 1} = sprintf('TRE -20 dB %.2f ms > CP 4 ms: da duong vuot CP', R.excess20_ms);
    end

    %% [5] H(f), bang thong ket hop
    NF = 512;
    fk = ((0:NF - 1).' - NF / 2) * fsb / NF;
    band = abs(fk) <= 1900;
    Hr = fftshift(fft(ref.cir, NF));
    firc = 10.^(Hf.resp_db(fk) / 20);
    Hk = fftshift(fft(cir, NF), 1) ./ repmat(Hr .* firc, 1, K);
    Hp = mean(abs(Hk).^2, 2);
    Hdb = 10 * log10(Hp / mean(Hp(band)));
    R.H_f_hz = fk(band);  R.H_db = Hdb(band);  R.H_inst = Hk(band, :);
    % CIR DA KHU dap ung he do (tu tuong quan chirp x FIR DDC), nhat quan voi R.H_inst -> *_cir.mat
    [R.cir_dec, R.cir_dec_inst] = deconv_cir(Hk, fk, band, WIN);
    R.ripple_db = max(R.H_db) - min(R.H_db);
    df = (0:5:4000).';
    tr = TAU(:).' * 1e-3;
    Rf = abs(exp(-2j * pi * df * tr) * pc) / max(sum(pc), eps);
    R.freq_corr_df = df;  R.freq_corr = Rf;
    R.bc50_hz = first_below(Rf, df, 0.5);
    R.bc90_hz = first_below(Rf, df, 0.9);

    %% [6] bien doi theo thoi gian
    msk = sel;  if nnz(msk) < 3, msk = abs(WIN) <= 3; end
    r04 = [];  r4 = [];  dph = [];
    for k = 1:K
        for k2 = k + 1:K
            sameM = slu(k2, 1) == slu(k, 1);
            if sameM && slu(k2, 2) == slu(k, 2) + 1
                r04(end + 1) = cc(cir(msk, k), cir(msk, k2)); %#ok<AGROW>
                dph(end + 1) = angle(mainc(k2) * conj(mainc(k))); %#ok<AGROW>
            elseif slu(k2, 1) == slu(k, 1) + 1 && slu(k2, 2) == slu(k, 2)
                r4(end + 1) = cc(cir(msk, k), cir(msk, k2)); %#ok<AGROW>
            end
        end
    end
    R.rho_04s = mean_or_nan(r04);  R.rho_4s = mean_or_nan(r4);
    R.rho_04s_all = r04;  R.rho_4s_all = r4;
    if numel(dph) >= 2
        z = exp(1j * dph);  d = angle(z * conj(mean(z)));
        R.ph_dev_deg = std(d) * 180 / pi;
    end
    R.ph_step_deg = dph * 180 / pi;
end

%% [7] tone
fblk = [];  ablk = [];  tblk = [];  fseg = [];  aseg = [];  tseg_idx = {};
if cy.found
    for m = mlist
        i1 = idx_of(m * PER + TONE_USE(1));  i2 = idx_of(m * PER + TONE_USE(2)) - 1;
        if i1 < 1 || i2 > N, continue; end
        x = r(i1:i2);
        fseg(end + 1) = est_freq(x, fsb); %#ok<AGROW>
        aseg(end + 1) = sqrt(mean(abs(x).^2)); %#ok<AGROW>
        tseg_idx{end + 1} = [i1 i2]; %#ok<AGROW>
        for b = i1:800:i2 - 799
            xb = r(b:b + 799);
            fblk(end + 1) = est_freq(xb, fsb); %#ok<AGROW>
            ablk(end + 1) = sqrt(mean(abs(xb).^2)); %#ok<AGROW>
            tblk(end + 1) = (b + 399) / fsb; %#ok<AGROW>
        end
    end
end
R.n_tone = numel(fseg);
if R.n_tone
    R.cfo_mean_hz = mean(fseg);                 % uoc luong tren ca doan 0,46 s (chinh xac hon khoi 0,1 s)
    R.cfo_std_hz  = std_or_nan(fblk);           % do lech theo khoi 0,1 s
    R.amp_std_db  = std_or_nan(20 * log10(ablk));
    R.tone_f_blk  = fblk;  R.tone_t_blk = tblk;  R.tone_a_blk = ablk;  R.tone_f_seg = fseg;
end

%% [8] SNR + [10] nhieu
segs_t = {};  segs_c = {};
if cy.found
    for m = mlist
        i1 = idx_of(m * PER + TONE_USE(1));  i2 = idx_of(m * PER + TONE_USE(2)) - 1;
        if i1 >= 1 && i2 <= N, segs_t{end + 1} = r(i1:i2); end %#ok<AGROW>
        for i = 1:numel(CH0)
            i1 = idx_of(m * PER + CH0(i) + CH_TRIM);  i2 = idx_of(m * PER + CH0(i) + LC - CH_TRIM) - 1;
            if i1 >= 1 && i2 <= N, segs_c{end + 1} = r(i1:i2); end %#ok<AGROW>
        end
    end
    nsil = {};
    for m = mlist
        i1 = idx_of(m * PER + SIL_USE(1));  i2 = idx_of(m * PER + SIL_USE(2)) - 1;
        if i1 >= 1 && i2 <= N, nsil{end + 1} = r(i1:i2); end %#ok<AGROW>
    end
    R.noise_src = 'im lang cua vong';
else
    nsil = quiet_blocks(r, 512, 0.10);
    R.noise_src = 'khoi yen nhat (khong thay vong tham do)';
end
[Pn, fpsd, Spsd] = inband_power(nsil, 256);
R.noise_f_hz = fpsd;
if ~isempty(Spsd)
    if isnan(sc), R.noise_psd_db = 10 * log10(Spsd + eps); R.noise_psd_unit = 'dB LSB^2/bin';
    else, R.noise_psd_db = db10(Spsd + eps); R.noise_psd_unit = 'dBFS/bin'; end
    R.noise_lsb_rms = sqrt(sum(Spsd));
    R.noise_inband_lsb2 = Pn;
    R.noise_dbfs = db10(Pn);
end
if R.n_tone                                   % muc tone: tru cong suat nhieu (do o doan im lang)
    pn_tot = 0;  if ~isempty(Spsd), pn_tot = sum(Spsd); end
    ptone = mean(aseg.^2) - pn_tot;
    if ptone > 0, R.tone_lsb = sqrt(ptone); R.tone_dbfs = db20(R.tone_lsb); end
end
Pt = inband_power(segs_t, 256);  Pc = inband_power(segs_c, 256);
R.snr_tone_db  = snr_db(Pt, Pn);  R.snr_chirp_db = snr_db(Pc, Pn);
nt = sum(cellfun(@numel, segs_t));  ncs = sum(cellfun(@numel, segs_c));
if nt + ncs > 0 && ~isnan(Pn)
    Ps = (nan2z(Pt) * nt + nan2z(Pc) * ncs) / (nt * ~isnan(Pt) + ncs * ~isnan(Pc));
    R.snr_inband_db = snr_db(Ps, Pn);
end
if K > 0 && numel(silv) > 400
    pkv = zeros(1, K);
    for k = 1:K, pkv(k) = max(abs(om(max(pku(k) - 2, 1):min(pku(k) + 2, Nv)))).^2; end
    fl = mean(abs(om(silv)).^2);
    R.snr_corr_db = snr_db(mean(pkv), fl);
    R.snr_in_from_corr_db = R.snr_corr_db - 10 * log10(meta.chirp_BT);
end

%% [9] khung OFDM
ofr = struct('start', {}, 'crc_ok', {}, 'cfo_hz', {}, 'snr_db', {}, 'nfix', {}, 'H', {});
try
    res = ofdm_rx_ref(r, P, 'baseband');
catch err
    res = [];  warn{end + 1} = ['ofdm_rx_ref loi: ' err.message];
end
for k = 1:numel(res)
    [q, ok, nfix] = ofdm_fec_unframe(res(k).bytes);
    if ok                                   % giai duoc: ma hoa lai -> ky hieu dung that su da phat
        qs = reshape(qpsk_(ofdm_payload_to_bits(ofdm_fec_frame(q), P)), numel(P.data), P.NSYM);
    else                                    % chua giai duoc: gia su la khung cua vong tham do (seq 0)
        qs = meta.ofdm_sym;
    end
    s = known_snr(res(k).zd, qs);
    if cy.found
        e = arrayfun(@(m) idx_of(m * PER + OFDM_T0), [mlist mlist(end) + 1]);
        keep = min(abs(res(k).start - e)) <= 400;
    else
        keep = ok || s > 6;
    end
    if ~keep, continue; end
    ofr(end + 1) = struct('start', res(k).start, 'crc_ok', ok, 'cfo_hz', res(k).cfo_hz, ...
                          'snr_db', s, 'nfix', nfix, 'H', res(k).H(:)); %#ok<AGROW>
end
R.ofdm_found = numel(ofr);
R.ofdm_crc_ok = 0;
if R.ofdm_found
    R.ofdm_crc_ok = sum([ofr.crc_ok]);
    R.ofdm_snr_db = 10 * log10(mean(10.^([ofr.snr_db] / 10)));
    R.ofdm_cfo_hz = mean([ofr.cfo_hz]);
    R.ofdm_nfix = [ofr.nfix];
    fsc = P.active(:) * fsb / P.N;
    Hl = [ofr.H] ./ repmat(10.^(Hf.resp_db(fsc) / 20), 1, R.ofdm_found);
    Hlp = mean(abs(Hl).^2, 2);
    bl = abs(fsc) <= 1900;
    R.ltf_f_hz = fsc;  R.ltf_H_db = 10 * log10(Hlp / mean(Hlp(bl)));
    if K > 0
        hc = interp1(R.H_f_hz, R.H_db, fsc(bl), 'linear');
        hc = hc - 10 * log10(mean(10.^(hc / 10)));
        hl = R.ltf_H_db(bl) - 10 * log10(mean(10.^(R.ltf_H_db(bl) / 10)));
        R.h_match_db = sqrt(mean((hc - hl).^2));
    end
end
R.ofdm = ofr;

%% [11] lien tuc giua cac goi DMA 4096 mau
[R.gap_warn, R.gap_checked, R.gap_info] = check_gaps(r, N, tseg_idx, fseg, Pn, pkl, detl, slots, cy, fsb);
if R.gap_warn > 0
    warn{end + 1} = sprintf('DUT GOI: %d bien goi 4096 mau nghi bi nhay (%s)', R.gap_warn, strjoin(R.gap_info, '; '));
end
if strcmp(R.chirp_mode, 'none')
    warn{end + 1} = 'QUA YEU: khong thay chirp ke ca o che do SNR thap (hoac khong phat vong tham do)';
end
R.warn = warn;

%% in tom tat
if vb
    [~, nm, ex] = fileparts(file);
    fprintf('\n===== lake_channel %s%s  %s  (%.2f s, gain %s) =====\n', nm, ex, R.tag, N / fsb, num2s(gain));
    fprintf('Muc      : tone %s dBFS, nhieu trong bang %s dBFS, dinh %s dBFS\n', ...
            num2s(R.tone_dbfs, '%.1f'), num2s(R.noise_dbfs, '%.1f'), num2s(R.peak_dbfs, '%.1f'));
    fprintf('SNR      : trong bang %s dB (tone %s, chirp %s) | tuong quan %s dB -> dau vao %s dB\n', ...
            num2s(R.snr_inband_db, '%.1f'), num2s(R.snr_tone_db, '%.1f'), num2s(R.snr_chirp_db, '%.1f'), ...
            num2s(R.snr_corr_db, '%.1f'), num2s(R.snr_in_from_corr_db, '%.1f'));
    fprintf('Chirp    : %d/%d vuot nguong, che do %s (z vong %.1f, troi dong ho %+.0f ppm, chieu DDC %s)\n', ...
            R.n_chirp, R.n_slots, R.chirp_mode, R.cycle_z, R.drift_ppm, R.ddc_dir);
    fprintf('Tre      : tau_rms %s ms, -10 dB %s ms, -20 dB %s ms (CP 4 ms), %d tia\n', ...
            num2s(R.tau_rms_ms, '%.2f'), num2s(R.excess10_ms, '%.2f'), num2s(R.excess20_ms, '%.2f'), R.n_paths);
    fprintf('Tan so   : nhap nho |H| %s dB, Bc50 %s Hz, Bc90 %s Hz\n', ...
            num2s(R.ripple_db, '%.1f'), num2s(R.bc50_hz, '%.0f'), num2s(R.bc90_hz, '%.0f'));
    fprintf('Thoi gian: rho 0,4 s %s, rho 4 s %s, CFO tone %s Hz (do lech %s), bien do lech %s dB\n', ...
            num2s(R.rho_04s, '%.3f'), num2s(R.rho_4s, '%.3f'), num2s(R.cfo_mean_hz, '%+.2f'), ...
            num2s(R.cfo_std_hz, '%.2f'), num2s(R.amp_std_db, '%.2f'));
    fprintf('OFDM     : %d khung, CRC (FEC) dung %d, SNR biet du lieu %s dB\n', ...
            R.ofdm_found, R.ofdm_crc_ok, num2s(R.ofdm_snr_db, '%.1f'));
    for k = 1:numel(warn), fprintf('  !! %s\n', warn{k}); end
end

%% luu
[d, nm] = fileparts(file);
base = fullfile(d, nm);
if opt.plot
    try
        R.png = [base '_lake.png'];
        plot_all(R, r, om, cy, meta, fsb, sc, R.png);
    catch err
        fprintf(2, 'Ve hinh loi: %s\n', err.message);
    end
end
R = full_fields(R);                  % sau plot_all (dung isfield): moi lan goi tra CUNG bo truong, thieu -> NaN
if opt.save || ~isempty(opt.summary_csv)
    % board gia tren path (kiem thu) -> khong ghi .mat / lake_summary vao matlab/data
    if opt.save, guard_datadir(fileparts(base)); end
    if ~isempty(opt.summary_csv), guard_datadir(opt.summary_csv); end
end
if opt.save
    save([base '_lake.mat'], '-v7', 'R');
    if K > 0
        ch = cir_export(R, WIN, TAU, fsb, file);
        save([base '_cir.mat'], '-v7', 'ch');
    end
    if vb, fprintf('Da luu %s_lake.mat%s\n', base, repmat(' + _cir.mat', 1, K > 0)); end
end
if ~isempty(opt.summary_csv)
    try
        append_summary(opt.summary_csv, R);
        if vb, fprintf('Da them 1 dong vao %s\n', opt.summary_csv); end
    catch err
        fprintf(2, 'Khong ghi duoc %s: %s\n', opt.summary_csv, err.message);
    end
end
end

%% ======================================================================
function R = init_result(opt, file, N, gain)
f = {'tone_dbfs','noise_dbfs','snr_inband_db','snr_corr_db','snr_in_from_corr_db','snr_tone_db', ...
     'snr_chirp_db','tau_mean_ms','tau_rms_ms','tau_rms_raw_ms','tau_sys_ms','excess10_ms','excess20_ms', ...
     'bc50_hz','bc90_hz','ripple_db','rho_04s','rho_4s','ph_dev_deg','cfo_mean_hz','cfo_std_hz', ...
     'amp_std_db','tone_lsb','ofdm_snr_db','ofdm_cfo_hz','h_match_db','noise_lsb_rms', ...
     'noise_inband_lsb2','pdp_nf','pdp_coh_nf','pdp_thr','peak_dbfs'};
R = struct();
R.time = datestr(now, 'yyyy-mm-dd HH:MM:SS');
R.file = file;  R.n = N;  R.gain = gain;
R.tag = opt.tag;  R.dist_m = opt.dist_m;  R.depth_tx_m = opt.depth_tx_m;  R.depth_rx_m = opt.depth_rx_m;
R.water_m = opt.water_m;  R.temp_c = opt.temp_c;  R.note = opt.note;
for i = 1:numel(f), R.(f{i}) = NaN; end
R.n_paths = 0;  R.n_chirp = 0;  R.n_slots = 0;  R.n_chirp_used = 0;  R.chirp_mode = 'none';
R.ofdm_found = 0;  R.ofdm_crc_ok = 0;  R.gap_warn = 0;  R.gap_checked = 0;  R.gap_info = {};
R.path_delay_smp = [];  R.path_power_db = [];  R.n_tone = 0;
R.noise_psd_db = [];  R.noise_f_hz = [];  R.noise_psd_unit = '';
end

function R = full_fields(R)
% Bo truong co dinh cua ket qua, de [R1 R2] / lake_summary / test_ho gom duoc dump co va khong co chirp / OFDM.
% Truong chua tinh trong lan chay nay = NaN. Them truong moi vao lake_channel thi them ten vao day
% (lake_selftest kiem tra moi ca tra cung bo truong).
ALL = {'time','file','n','gain','gain_src','npkt','tag','dist_m','depth_tx_m','depth_rx_m','water_m','temp_c','note', ...
    'peak_lsb','clip16','peak_dbfs','ddc_dir','dir_ratio_db', ...
    'tone_peak_db','cycle_tone_c0','cycle_found','cycle_c0','cycle_z','cycle_z_chirp','cycle_zw','fold04','drift_ppm', ...
    'corr_floor','n_slots','n_chirp','n_chirp_used','chirp_mode','chirp_pk','chirp_det','chirp_slot', ...
    'tau_ms','cir','main_amp','main_phase_deg','pdp','pdp_coh','pdp_nf','pdp_coh_nf','pdp_thr','pdp_coh_thr','pdp_sel', ...
    'tau_mean_ms','tau_rms_raw_ms','tau_sys_ms','tau_rms_ms','excess10_ms','excess20_ms','n_paths', ...
    'path_delay_smp','path_power_db','H_f_hz','H_db','H_inst','cir_dec','cir_dec_inst','ripple_db','freq_corr','freq_corr_df','bc50_hz','bc90_hz', ...
    'rho_04s','rho_04s_all','rho_4s','rho_4s_all','ph_dev_deg','ph_step_deg', ...
    'n_tone','tone_lsb','tone_dbfs','tone_thr_db','cfo_mean_hz','cfo_std_hz','amp_std_db', ...
    'tone_f_blk','tone_a_blk','tone_t_blk','tone_f_seg', ...
    'noise_src','noise_f_hz','noise_psd_db','noise_psd_unit','noise_lsb_rms','noise_inband_lsb2','noise_dbfs', ...
    'snr_tone_db','snr_inband_db','snr_corr_db','snr_in_from_corr_db','snr_chirp_db', ...
    'ofdm_found','ofdm_crc_ok','ofdm_snr_db','ofdm_cfo_hz','ofdm_nfix','ltf_f_hz','ltf_H_db','h_match_db','ofdm', ...
    'gap_warn','gap_checked','gap_info','warn','png'};
for i = 1:numel(ALL)
    if ~isfield(R, ALL{i}), R.(ALL{i}) = NaN; end
end
f = fieldnames(R);
extra = f(~ismember(f, ALL));                % truong moi chua khai bao: van giu, xep cuoi (selftest se bao)
R = orderfields(R, [ALL(:); sort(extra)]);
end

function meta = load_meta(m, P)
if isstruct(m), meta = m; return; end
if exist(m, 'file') == 2
    s = load(m);  meta = s.meta;
else
    fprintf('(khong thay %s -> tao lai meta bang make_probe)\n', m);
    [~, meta] = make_probe(P, struct('save', false, 'verbose', false));
end
end

function [g, src] = lookup_gain(file, here)
g = NaN;  src = 'khong co';
[d, nm, ex] = fileparts(file);
key = [nm ex];
cands = {fullfile(d, 'runs.csv'), fullfile(here, 'data', 'runs.csv')};
for c = 1:numel(cands)
    f = cands{c};
    if exist(f, 'file') ~= 2, continue; end
    t = fileread(f);
    L = regexp(t, '\r?\n', 'split');
    if isempty(L), continue; end
    hdr = strsplit(L{1}, ',');
    ig = find(strcmp(hdr, 'gain_shift'), 1);
    if isempty(ig), continue; end
    for k = numel(L):-1:2
        if ~isempty(strfind(L{k}, key))
            v = strsplit(L{k}, ',');
            if numel(v) >= ig, g = str2double(v{ig}); src = f; return; end
        end
    end
end
end

function o = xcorr_fft(r, c)
% o(n) = sum_k r(n+k-1) * conj(c(k)); o(n) = 0 khi cua so vuot qua cuoi
N = numel(r);  L = numel(c);
nf = 2^nextpow2(N + L);
o = ifft(fft(r(:), nf) .* conj(fft(c(:), nf)));
o = o(1:N);
o(N - L + 2:end) = 0;
end

function w = hamming_(L)
w = 0.54 - 0.46 * cos(2 * pi * (0:L - 1).' / (L - 1));
end

function [cm, ci] = deconv_cir(Hk, fk, band, WIN)
% CIR da khu dap ung he do. Hk (NF x K, luoi fk fftshift) = H(f) da chia cho dap ung he do -- chi tin
% duoc trong bang (|f| <= 1900 Hz, = R.H_inst). Ngoai bang: keo dai phang gia tri mep toi 2100 Hz
% (bang OFDM +-2000 Hz), giam cos toi 2400 Hz, 0 ngoai -> IFFT -> tre so voi tia chinh tren cua so WIN.
% Danh gia lai tren luoi fk trong bang: dung bang Hk (sai so chi do cat cua so WIN).
NF = numel(fk);
ib = find(band);  lo = ib(1);  hi = ib(end);
a  = abs(fk);
tp = (a <= 2100) + (a > 2100 & a < 2400) .* 0.5 .* (1 + cos(pi * (a - 2100) / 300));
neg = ~band & fk < 0;  pos = ~band & fk > 0;
H = zeros(size(Hk));
H(band, :) = Hk(band, :);
H(neg, :) = tp(neg) * Hk(lo, :);
H(pos, :) = tp(pos) * Hk(hi, :);
h  = ifft(ifftshift(H, 1));                    % hang n: tre n - 1 (vong NF)
ci = h(mod(WIN, NF) + 1, :);
cm = mean(ci, 2);
end

function ch = cir_export(R, WIN, TAU, fsb, file)
% Noi dung *_cir.mat: tap phuc DA KHU dap ung he do (nhat quan voi R.H_inst), mau 8 kHz, tre tinh tu tia
% manh nhat. Giu tap >= max(-40 dB so dinh, 6 dB tren san nhieu sau khu (trung vi |h|^2, tre >= 30 ms)).
% Kenh dung de mo phong: y = sum taps(k) x(n - delay_smp(k)).
cm = R.cir_dec(:);  pw = abs(cm).^2;
nfd = median(pw(TAU >= 30));
sel = pw >= max(1e-4 * max(pw), 4 * nfd);
ch = struct('fs', fsb, 'src', file, 'tag', R.tag, 'dist_m', R.dist_m, ...
            'note', ['tap phuc DA KHU dap ung he do (chirp x FIR DDC) = IFFT cua H trung binh trong bang ' ...
                     '+-1900 Hz (= mean(R.H_inst), keo dai phang toi 2100 Hz); tre tinh tu tia manh nhat, mau 8 kHz']);
ch.delay_smp = WIN(sel).';
ch.taps      = cm(sel).';
ch.power     = abs(ch.taps).^2;                          % tuyen tinh, tia chinh ~ 1
ch.power_db  = 10 * log10(ch.power + 1e-12);
ch.phase     = angle(ch.taps);
ch.cir_win   = cm.';                                     % ca cua so WIN (chua chon tap)
ch.cir_inst  = R.cir_dec_inst;                           % tung chirp, da khu (cot = chirp)
ch.cir_raw_inst = R.cir;                                 % dau ra loc phoi hop CHUA khu (tham khao)
ch.H_f_hz    = R.H_f_hz(:).';  ch.H = mean(R.H_inst, 2).';
ch.noise_floor = nfd;
ch.tau_ms = TAU;  ch.win_smp = WIN;
end

function ref = make_ref(cn, cw, WIN)
% dap ung cua loc trong so voi chirp sach: phan giai cua phep do
L = numel(cn);  pad = 200;
x = [zeros(pad, 1); cn; zeros(2 * L + 400, 1)];
o = xcorr_fft(x, cw);
pk = pad + 1;
ref.cir = o(pk + WIN) / o(pk);
ref.pdp = abs(ref.cir).^2;
end

function cy = find_cycle(a, meta, N)
% Cong khong ket hop |tuong quan|^2 theo luoi 0,4 s (fold04, de ve) va theo mau 6 chirp cua vong 4 s;
% tim pha c0 (mau 0..PER-1) va do troi dong ho eps (+-300 ppm). z = (max - trung vi) / (1,4826 MAD).
PER = meta.period_bb;  offs = meta.chirp_t0_bb(:).';  step = round(meta.chirp_step_s * meta.fsb);
Nv = numel(a);
cy = struct('found', false, 'z', 0, 'c0', NaN, 'eps', 0, 'mmin', 0, 'mmax', -1, 'fold04', [], 'tone_db', NaN, 'tone_thr_db', NaN, 'tone_c0', NaN, 'zw', NaN, 'z_chirp', NaN);
cy.mmin = -1;  cy.mmax = ceil(N / PER);
[mm, ii] = ndgrid(cy.mmin:cy.mmax, 1:numel(offs));
off0 = mm(:) * PER + offs(ii(:)).';
% luoi 0,4 s (thong tin)
nb = floor(Nv / step);
if nb >= 1, cy.fold04 = sum(reshape(a(1:nb * step), step, nb), 2); end
% tho: lam tron 9 mau, buoc 3/N
best = struct('z', -Inf, 'c0', 0, 'eps', 0);
a9 = conv(a, ones(9, 1), 'same');
ec = 3 / N;  E = (-300e-6:ec:300e-6);  E = unique([E 0]);
for e = E
    [S, z, p] = score(a9, off0, e, PER, Nv);
    if z > best.z, best = struct('z', z, 'c0', p, 'eps', e); end
end
% tinh: lam tron 3 mau, buoc 0,5/N quanh eps tot nhat
a3 = conv(a, ones(3, 1), 'same');
E2 = best.eps + (-ec:0.5 / N:ec);
best2 = struct('z', -Inf, 'c0', 0, 'eps', 0);
for e = E2
    [S, z, p] = score(a3, off0, e, PER, Nv);
    if z > best2.z, best2 = struct('z', z, 'c0', p, 'eps', e); end
end
cy.z = best2.z;  cy.c0 = best2.c0;  cy.eps = best2.eps;
cy.found = cy.z >= z_thr(N, PER);
cy.z_chirp = cy.z;
end

function [S, z, p] = score(as, off0, e, PER, Nv)
off = round(off0 * (1 + e));
S = zeros(PER, 1);  cnt = zeros(PER, 1);
for k = 1:numel(off)
    lo = off(k) + 1;  hi = off(k) + PER;               % chi so a cho p = 0..PER-1
    a1 = max(lo, 1);  a2 = min(hi, Nv);
    if a2 < a1, continue; end
    S(a1 - lo + 1:a2 - lo + 1) = S(a1 - lo + 1:a2 - lo + 1) + as(a1:a2);
    cnt(a1 - lo + 1:a2 - lo + 1) = cnt(a1 - lo + 1:a2 - lo + 1) + 1;
end
S = S ./ max(cnt, 1);
S(cnt == 0) = 0;
md = median(S);  mad = median(abs(S - md)) * 1.4826;
[mx, i] = max(S);
z = (mx - md) / max(mad, eps);
p = i - 1;
end

function [m, s] = moments(p, tau)
if sum(p) <= 0, m = NaN; s = NaN; return; end
m = sum(p .* tau) / sum(p);
s = sqrt(sum(p .* (tau - m).^2) / sum(p));
end

function t = last_above(p, tau, thr)
i = find(p >= thr & tau >= 0, 1, 'last');
if isempty(i), t = NaN; else, t = tau(i); end
end

function [dl, pw] = clean_taps(x, ref, WIN, thr)
% CLEAN tre le mau: lap lai tim dinh |phan du| (vi tri le mau bang noi suy parabol), tru di
% bien do * dap ung he do dich toi dung vi tri (dich bang FFT; dap ung chi chiem +-2 kHz trong 8 kHz
% nen noi suy chinh xac), dung khi dinh < nguong. Tre le mau la binh thuong: tia that khong nam dung
% luoi mau, va chirp LFM co ghep tre-Doppler (CFO 1,5 Hz dich dinh ~0,3 mau).
% Thanh phan cach nhau <= 1 mau duoc gop (cong suat cong lai, tre theo thanh phan manh nhat).
i0 = find(WIN == 0, 1);  M = 16;  NK = 64;
k0 = zeros(NK, 1);  k0(NK / 2 + 1 + (-M:M)) = ref(i0 + (-M:M));
Kf = fft(ifftshift(k0));
fq = ((0:NK - 1).' / NK);  fq(fq >= 0.5) = fq(fq >= 0.5) - 1;
res = x(:);  n = numel(res);  d = [];  a = [];
for it = 1:60
    [m, i] = max(abs(res));
    if m^2 < thr, break; end
    dlt = 0;
    if i > 1 && i < n
        aa = abs(res(i - 1));  bb = abs(res(i));  cc_ = abs(res(i + 1));
        den = aa - 2 * bb + cc_;
        if den < 0, dlt = max(min(0.5 * (aa - cc_) / den, 0.5), -0.5); end
    end
    kd = fftshift(ifft(Kf .* exp(-2j * pi * fq * dlt)));       % k(m - dlt), m = -NK/2..NK/2-1
    amp = res(i) / kd(NK / 2 + 1);
    for mo = -M:M
        j = i + mo;
        if j >= 1 && j <= n, res(j) = res(j) - amp * kd(NK / 2 + 1 + mo); end
    end
    d(end + 1) = WIN(i) + dlt;  a(end + 1) = amp; %#ok<AGROW>
end
dl = [];  pw = [];
if isempty(d), return; end
p = abs(a).^2;
[~, o] = sort(p, 'descend');
used = false(size(d));
for k = o
    if used(k), continue; end
    g = ~used & abs(d - d(k)) <= 1.01;
    dl(end + 1) = round(d(k) * 10) / 10;  pw(end + 1) = sum(p(g)); %#ok<AGROW>
    used = used | g;
end
[dl, o] = sort(dl);  pw = pw(o);
pw = 10 * log10(pw / max(pw));
end

function t = z_thr(N, PER)
% nguong z chirp (khong co tone): 12 khi ban ghi >= 1 vong; 25 khi ngan hon (nhieu thuan 2 s: z toi da 15,8 / 20 lan)
if N >= PER, t = 12; else, t = 25; end
end

function cy = refine_with_tone(cy, r, a, meta, N, TONE_USE)
% O SNR rat thap dinh chirp tot nhat co the la dinh nhieu, hoac lech dung 1-2 o (0,4 s). Doan tone
% (0,46 s, do loi bang hep ~32 dB) cho pha vong tho, khong nham o:
%   1. quet c0 theo buoc 50 ms, do tone (dinh pho +-50 Hz / muc pho TB, cong cac doan tone);
%   2. neu tone vuot nguong (TONE_THR theo so doan tone): tim lai c0 VA do troi eps bang diem chirp
%      trong +-600 mau quanh pha tone; tim thay vong khi z chirp tai do >= 4;
%   3. khong thi chi tin chirp khi z >= 12 (nhieu thuan: z toi da ~9 trong 30 lan thu); ban ghi ngan
%      hon 1 vong (vd 4 goi = 2 s) it o chirp -> thong ke z lech (nhieu thuan z ~12-16) -> can z >= 25.
TONE_THR = [13 11 10];                       % 1 / 2 / >=3 doan tone
cy.tone_db = NaN;
if isnan(cy.c0), return; end
PER = meta.period_bb;  Nv = numel(a);
[mm, ii] = ndgrid(cy.mmin:cy.mmax, 1:numel(meta.chirp_t0_bb));
off0 = mm(:) * PER + meta.chirp_t0_bb(ii(:)).';
tb = -Inf;  cb = cy.c0;  nt = 0;
for c = 0:400:PER - 1
    [t, n] = tone_stat(r, c, cy, PER, N, TONE_USE);
    if t > tb, tb = t; cb = c; nt = n; end
end
thr = TONE_THR(min(max(nt, 1), 3));
cy.tone_db = tb;  cy.tone_thr_db = thr;  cy.tone_c0 = cb;
if tb >= thr
    w = mod(cb + (-600:600), PER) + 1;
    a3 = conv(a, ones(3, 1), 'same');
    best = struct('z', -Inf, 'c', cb, 'e', 0);
    for e = (-300e-6:0.5 / N:300e-6)
        S = score(a3, off0, e, PER, Nv);
        md = median(S);  sd = max(median(abs(S - md)) * 1.4826, eps);
        [mx, k] = max(S(w));
        z = (mx - md) / sd;
        if z > best.z, best = struct('z', z, 'c', w(k) - 1, 'e', e); end
    end
    cy.zw = best.z;
    if best.z >= 4
        cy.c0 = best.c;  cy.eps = best.e;  cy.z = best.z;  cy.found = true;
        return;
    end
end
cy.found = cy.z >= z_thr(N, PER);
if cy.found, cy.tone_db = tone_stat(r, cy.c0, cy, PER, N, TONE_USE); end
end

function [t, n] = tone_stat(r, c0, cy, PER, N, TONE_USE)
% dinh pho trong +-50 Hz so voi muc TB pho trong 100..2000 Hz, cong pho cac doan tone (dB); n = so doan
acc = [];  L = TONE_USE(2) - TONE_USE(1);  n = 0;
nf = 2^nextpow2(4 * L);
for m = cy.mmin:cy.mmax
    i1 = c0 + round((m * PER + TONE_USE(1)) * (1 + cy.eps)) + 1;
    if i1 < 1 || i1 + L - 1 > N, continue; end
    X = abs(fft(r(i1:i1 + L - 1), nf)).^2;
    n = n + 1;
    if isempty(acc), acc = X; else, acc = acc + X; end
end
t = -Inf;
if isempty(acc), return; end
f = (0:nf - 1).' * 8000 / nf;  f(f >= 4000) = f(f >= 4000) - 8000;
ref = acc(abs(f) >= 100 & abs(f) <= 2000);
t = 10 * log10(max(acc(abs(f) <= 50)) / max(mean(ref), eps));
end

function f = first_below(Rf, df, thr)
i = find(Rf < thr, 1);
if isempty(i), f = Inf;
elseif i == 1, f = 0;
else, f = df(i - 1) + (df(i) - df(i - 1)) * (Rf(i - 1) - thr) / (Rf(i - 1) - Rf(i));
end
end

function v = cc(x, y)
v = abs(x' * y) / max(norm(x) * norm(y), eps);
end

function f = est_freq(x, fs)
% tan so tone: FFT dem 0 (x16) + noi suy parabol tren |X|, tim trong +-200 Hz
n = numel(x);
nf = 2^nextpow2(n * 16);
X = abs(fft(x(:), nf));
fr = (0:nf - 1).' * fs / nf;  fr(fr >= fs / 2) = fr(fr >= fs / 2) - fs;
cand = find(abs(fr) <= 200);
[~, j] = max(X(cand));  k = cand(j);
km = mod(k - 2, nf) + 1;  kp = mod(k, nf) + 1;
a = X(km);  b = X(k);  c = X(kp);
d = 0.5 * (a - c) / (a - 2 * b + c);
if ~isfinite(d), d = 0; end
f = fr(k) + d * fs / nf;
end

function [P, f, S] = inband_power(segs, nfft)
% cong suat trong +-2 kHz (che pho bang FFT, cua so Hann tu viet, trung binh doan 50 %)
P = NaN;  f = [];  S = [];
if isempty(segs), return; end
w = 0.5 - 0.5 * cos(2 * pi * (0:nfft - 1).' / nfft);
U = sum(w.^2);
acc = zeros(nfft, 1);  cnt = 0;
for s = 1:numel(segs)
    x = segs{s}(:);
    if numel(x) < nfft, continue; end
    for b = 1:nfft / 2:numel(x) - nfft + 1
        X = fft(x(b:b + nfft - 1) .* w);
        acc = acc + abs(X).^2 / U;  cnt = cnt + 1;
    end
end
if cnt == 0, return; end
S = fftshift(acc / cnt) / nfft;                     % sum(S) = cong suat TB |x|^2
f = ((0:nfft - 1).' - nfft / 2) * 8000 / nfft;
P = sum(S(abs(f) <= 2000));
end

function s = snr_db(Ps, Pn)
if isnan(Ps) || isnan(Pn) || Pn <= 0, s = NaN; return; end
s = 10 * log10(max(Ps - Pn, Pn * 1e-4) / Pn);
end

function segs = quiet_blocks(r, L, frac)
nb = floor(numel(r) / L);
p = zeros(nb, 1);
for b = 1:nb, p(b) = mean(abs(r((b - 1) * L + (1:L))).^2); end
[~, o] = sort(p);
k = o(1:max(1, round(frac * nb)));
segs = cell(1, numel(k));
for i = 1:numel(k), segs{i} = r((k(i) - 1) * L + (1:L)); end
end

function v = qpsk_(b)
b = double(b(:));
v = ((1 - 2 * b(1:2:end)) + 1j * (1 - 2 * b(2:2:end))) / sqrt(2);
end

function s = known_snr(zd, q)
% SNR theo EVM co biet du lieu: zd ~ a * q + nhieu
zd = zd(:);  q = q(:);
a = (q' * zd) / (q' * q);
e = zd - a * q;
s = 10 * log10(abs(a)^2 * (q' * q) / max(e' * e, eps));
end

function [nw, nchk, info] = check_gaps(r, N, tseg, fseg, Pn, pkl, detl, slots, cy, fsb)
% (a) pha / bien do tone o hai phia bien goi 4096 mau nam trong doan tone
% (b) khoang cach hai chirp lien tiep (cung vong) bi lech > 2 mau khi co bien goi o giua
% Luu y: tone gan DC nen mat it mau gan nhu khong lam nhay pha; (b) nhay hon voi mat mau.
nw = 0;  nchk = 0;  info = {};
B = 4096 * (1:floor(N / 4096) - 1) + 1;
L = 256;
for s = 1:numel(tseg)
    i1 = tseg{s}(1);  i2 = tseg{s}(2);  f = fseg(s);
    for b = B(B - L >= i1 & B + L - 1 <= i2)
        n1 = (b - L:b - 1).';  n2 = (b:b + L - 1).';
        z1 = sum(r(n1) .* exp(-2j * pi * f * (n1 - b) / fsb));
        z2 = sum(r(n2) .* exp(-2j * pi * f * (n2 - b) / fsb));
        A  = (abs(z1) + abs(z2)) / (2 * L);
        sig = sqrt(max(Pn, eps) / (2 * L * max(A^2, eps))) * sqrt(2) * 2;   % ~ do lech pha (rad), noi rong
        thr = max(0.35, 6 * sig);
        dp = angle(z2 * conj(z1));  da = 20 * log10(abs(z2) / max(abs(z1), eps));
        nchk = nchk + 1;
        if abs(dp) > thr || abs(da) > 3
            nw = nw + 1;
            info{end + 1} = sprintf('mau %d (tone): pha %+.2f rad, bien do %+.1f dB', b, dp, da); %#ok<AGROW>
        end
    end
end
if cy.found
    for k = 1:numel(pkl) - 1
        if ~(detl(k) && detl(k + 1)), continue; end
        if slots(k + 1, 1) ~= slots(k, 1) || slots(k + 1, 2) ~= slots(k, 2) + 1, continue; end
        bb = B(B > pkl(k) & B <= pkl(k + 1));
        if isempty(bb), continue; end
        nchk = nchk + 1;
        expd = slots(k + 1, 3) - slots(k, 3);
        if abs((pkl(k + 1) - pkl(k)) - expd) > 2
            nw = nw + 1;
            info{end + 1} = sprintf('mau %d (chirp): khoang cach lech %+d mau', bb(1), ...
                                    (pkl(k + 1) - pkl(k)) - expd); %#ok<AGROW>
        end
    end
end
end

function append_summary(f, R)
cols = {'time','tag','file','dist_m','depth_tx_m','depth_rx_m','water_m','temp_c','gain', ...
        'tone_dbfs','noise_dbfs','snr_inband_db','snr_corr_db','n_chirp','tau_rms_ms','excess10_ms', ...
        'excess20_ms','bc50_hz','bc90_hz','ripple_db','rho_04s','rho_4s','cfo_mean_hz','cfo_std_hz', ...
        'amp_std_db','ofdm_found','ofdm_crc_ok','ofdm_snr_db','gap_warn','note'};
d = fileparts(f);
if ~isempty(d) && exist(d, 'dir') ~= 7, mkdir(d); end
newf = exist(f, 'file') ~= 2;
fid = fopen(f, 'a');
assert(fid > 0, 'khong mo duoc file (dang mo trong Excel?)');
if newf, fprintf(fid, '%s\n', strjoin(cols, ',')); end
for i = 1:numel(cols)
    v = R.(cols{i});
    if ischar(v)
        v = strrep(strrep(v, '"', ''''), char(10), ' ');
        fprintf(fid, '"%s"', v);
    else
        fprintf(fid, '%.6g', v);
    end
    if i < numel(cols), fprintf(fid, ','); end
end
fprintf(fid, '\n');
fclose(fid);
end

function plot_all(R, r, om, cy, meta, fsb, sc, png)
fig = figure('Name', ['lake_channel ' R.tag], 'Color', 'w', 'Position', [60 60 1200 820]);
t = (0:numel(r) - 1).' / fsb;
dsz = max(1, floor(numel(r) / 20000));
subplot(3, 2, 1);
plot(t(1:dsz:end), abs(r(1:dsz:end)), 'Color', [.2 .3 .8]); hold on; grid on;
if cy.found
    yl = get(gca, 'YLim');
    for m = cy.mmin:cy.mmax
        t0 = (cy.c0 + m * meta.period_bb * (1 + cy.eps)) / fsb;
        if t0 >= 0 && t0 <= t(end), plot([t0 t0], yl, 'k:'); end
        tt = t0 + meta.tone_s(1);
        if tt >= 0 && tt <= t(end), plot([tt tt], yl, 'g--'); end
        to = t0 + meta.ofdm_s(1);
        if to >= 0 && to <= t(end), plot([to to], yl, 'm--'); end
    end
end
xlabel('s'); ylabel('|bb| (LSB)');
title(sprintf('|bb|: dinh %s dBFS (k: dau vong, g: tone, m: OFDM)', num2s(R.peak_dbfs, '%.1f')));
subplot(3, 2, 2);
od = 20 * log10(abs(om) + eps);  od(om == 0) = NaN;
plot(t(1:dsz:end), od(1:dsz:end), 'Color', [.5 .5 .5]); hold on; grid on;
if ~isempty(R.chirp_pk)
    pk = R.chirp_pk;  dt = R.chirp_det == 1;
    plot(t(pk(dt)), od(pk(dt)), 'r^');
    plot(t(pk(~dt)), od(pk(~dt)), 'bo');
end
plot([0 t(end)], 20 * log10(4 * R.corr_floor) * [1 1], 'k--');
xlabel('s'); ylabel('dB');
title(sprintf('Loc phoi hop chirp: %d/%d vuot nguong, che do %s, z %.1f', R.n_chirp, R.n_slots, ...
              R.chirp_mode, R.cycle_z));
subplot(3, 2, 3);
if isfield(R, 'pdp')
    plot(R.tau_ms, 10 * log10(R.pdp + 1e-9), 'b'); hold on; grid on;
    plot(R.tau_ms, 10 * log10(R.pdp_coh + 1e-9), 'Color', [.9 .5 0]);
    plot(R.tau_ms([1 end]), 10 * log10(R.pdp_thr) * [1 1], 'k:');
    plot([4 4], [-50 5], 'r--');
    ylim([-50 5]); xlim([R.tau_ms(1) min(R.tau_ms(end), 20)]);
    legend('PDP TB', 'PDP ket hop', 'nguong', 'CP');
    title(sprintf('PDP: tau_{rms} %.2f ms, -20 dB %.2f ms', R.tau_rms_ms, R.excess20_ms));
else
    title('PDP: khong co chirp');
end
xlabel('tre (ms)'); ylabel('dB');
subplot(3, 2, 4);
if isfield(R, 'H_db')
    plot((33000 + R.H_f_hz) / 1e3, R.H_db, 'b'); hold on;
end
if isfield(R, 'ltf_H_db')
    plot((33000 + R.ltf_f_hz) / 1e3, R.ltf_H_db, 'ro');
end
grid on; xlabel('kHz'); ylabel('|H| (dB)');
title(sprintf('|H|: chirp (xanh) / LTF (do), nhap nho %s dB', num2s(R.ripple_db, '%.1f')));
subplot(3, 2, 5);
if R.n_tone
    plot(R.tone_t_blk, R.tone_f_blk, 'o-'); grid on;
end
xlabel('s'); ylabel('Hz');
title(sprintf('Tone: CFO %s Hz, do lech %s Hz', num2s(R.cfo_mean_hz, '%+.2f'), num2s(R.cfo_std_hz, '%.2f')));
subplot(3, 2, 6);
if ~isempty(R.noise_psd_db)
    plot((33000 + R.noise_f_hz) / 1e3, R.noise_psd_db); grid on;
end
xlabel('kHz'); ylabel(R.noise_psd_unit);
title(sprintf('Nhieu (%s): %s dBFS trong bang', R.noise_src, num2s(R.noise_dbfs, '%.1f')));
print(fig, '-dpng', '-r100', png);
end

function v = mean_or_nan(x), if isempty(x), v = NaN; else, v = mean(x); end, end
function v = std_or_nan(x), if numel(x) < 2, v = NaN; else, v = std(x); end, end
function v = nan2z(x), if isnan(x), v = 0; else, v = x; end, end
function s = num2s(x, fmt)
if nargin < 2, fmt = '%g'; end
if isempty(x) || (isnumeric(x) && isnan(x)), s = 'NaN'; else, s = sprintf(fmt, x); end
end
function o = defopt(o, f, d)
if ~isfield(o, f), o.(f) = d; end
end

function R = ben_sim(opt, outd)
% BEN_SIM  Mo phong so sanh cac phuong an tang do ben lien ket (docs/CLAUDE_TASK_BEN.md, giai doan 1).
%   R = ben_sim()                       chay tat ca kenh, luu matlab/ben_results/ben_<kenh>_<sync>.mat
%   R = ben_sim(struct('channels', {{'awgn'}}, 'nfr', 100))
%   ben_sim('report' [, thu muc])      gom cac file .mat -> bang (results.md, thresholds.csv) + hinh PNG
%   ben_sim('check')                    tu kiem: ma hoa / giai ma khong nhieu, Viterbi cung = ofdm_fec_unframe
%
%   Phuong an (QPSK cho tat ca; bo phat + bo thu):
%     B0  R=1/2 (133,171) K=7, xen ke 16x112, quyet dinh cung (nhu board)         toc do tin 1
%     B1  B0 + cat dinh 7 dB (cung BIEN DO DINH voi B0 -> cong suat cao hon)       1
%     S0  B0, Viterbi mem, gia tri D = Z.conj(C) (trong so tu nhien)               1
%     E1  B0 + H lam tron theo tan so (cua so opt.h_smooth song mang)              1
%     E2  B0 + 2 LTF dau khung, H = trung binh                                    18/19
%     R2h 55 byte tin, R=1/2, xen ke 16x56, lap x2 theo tan so (song mang i, i+28), cung + xoa   1/2
%     R2s nhu R2h, cong gia tri mem hai ban + Viterbi mem                         1/2
%     C3  73 byte tin, R=1/3 (133,165,171) K=7, cung                              73/111
%   Tuy chon (khong mac dinh, them vao opt.schemes): S1 = S0 + E1 (mem + lam tron H), R2e = R2s + E1
%   Kenh: 'awgn' | '4tap' (mo hinh sim/mc: h[0]=1, h[37]=0,5, h[90]=-0,3, h[150]=0,15 @96 kHz)
%         'ho'  (4 CIR do o ho 06/12, data/ho_20261206/*_cir.mat -- tap da khu dap ung he do, chon ngau nhien)
%         'be'  (CIR khop |H| LTF dump be 07/12 19:58: ho ~33,2 kHz, -15 dB so TB / -20 dB so dinh)
%         'be_rand' (cung hinh dang, ho doi ngau nhien trong bang)
%         'ho_var'  (CIR ho bien doi cham: rho(0,4 s) ~0,975 nhu do, bi quan)
%   Suy giam (moi khung): CFO ngau nhien +-opt.cfo_max Hz (bo thu tu uoc luong), SCO opt.ppm,
%   luong tu int16 voi |bb| rms opt.lsb_rms LSB (nhu dump that ~45 LSB).
%   SNR = SNR trong bang 4 kHz cua tin hieu THU (sau kenh), dinh nghia nhu sim/mc (BER QPSK = Q(sqrt(SNR))).
%   opt.sync = 'real' (Schmidl-Cox cua ofdm_rx_ref, mat khung = loi) | 'genie' (biet n0, CFO: chi so giai ma).
%
%   Chi dung ham loi MATLAB; bo thu = ofdm_rx_ref (tuy chon nltf / h_smooth / n0 them cho ben_sim).
%
%   Gia tri mem 8 bit nhu PL (giai doan 3, docs/CLAUDE_TASK_SOFT.md pha A; them vao opt.schemes):
%     S0q / R2sq    S0 / R2s voi lambda = ofdm_soft_q(Y nguyen, opt.soft_sh, opt.soft_mode) -- bit-exact
%                   eq_ctrl -> cmpy -> demap tu dau ra FFT nguyen (FFT/CORDIC xap xi nhu sim/mc)
%     S0qf / R2sqf  nhu tren, bien the chot theo khung ('nrm' -> 'nrmf', 'sym' -> 'frame')
%     S0qd / R2sqd  dung cong thuc thiet ke 1.2 nguyen van ('sym', SOFT_SH = opt.soft_sh_d)
%     R2sqk<k>      R2sq + kep |lambda| <= k * trung vi |lambda| cua khung (tren A53), vd R2sqk4
%   opt.impulse = [nmin nmax ms_min ms_max db_min db_max]: nhieu xung Gauss phuc (so xung / khung,
%     do dai ms, cong suat dB tren nen nhieu) cong vao bang goc truoc luong tu; opt.tag them vao ten file.
%   ben_sim('lamstats', opt): phan bo |lambda| / ti le bao hoa theo kenh, SNR, mode, SOFT_SH (pha A muc 2).
%   F = ben_sim('lamgen', opt): khung lambda 8 bit nhu DMA cua bitstream rev 5 (nrmf, SOFT_SH 16, chua bo lam
%     trang) cho test_soft_dec.m: opt.channels, opt.snr, opt.nfr (moi loai, moi diem), opt.types ([0 1 2]).
%     F(i): .lam (1792 int8) .type .info .snr .channel .ref1 / .ref0 (byte tin do viterbi() cua ben_sim giai
%     mem, co / khong kep 4 x trung vi -- de doi chieu bo giai app voi mo phong pha A).
if nargin < 1, opt = struct(); end
here = fileparts(mfilename('fullpath'));
if ischar(opt)
    switch opt
        case 'report'
            if nargin < 2, outd = fullfile(here, 'ben_results'); end
            R = report(outd);
        case 'check',  R = selfcheck();
        case 'lamstats'
            if nargin < 2, outd = struct(); end
            R = lamstats(outd, here);
        case 'dumps'
            if nargin < 2, outd = struct(); end
            R = dumps(outd, here);
        case 'softreport'
            if nargin < 2, outd = fullfile(here, 'ben_results', 'soft'); end
            R = soft_report(outd);
        case 'lamgen'
            if nargin < 2, outd = struct(); end
            R = lamgen(outd, here);
    end
    return;
end
d = ben_defaults(here);
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
if ~exist(opt.out, 'dir'), mkdir(opt.out); end
P = ofdm_params();
K = codec_tables(opt.r2map);
R = struct();
for ic = 1:numel(opt.channels)
    chn = opt.channels{ic};
    rng(opt.seed + 1000 * ic, 'twister');
    CH = make_channel(chn, P, here);
    if any(ismember({'B0p', 'B1p', 'R2hp', 'R2cp'}, opt.schemes)), opt.pref = peak_ref(P, K, 1000, opt.peak_q, opt.clip_db); end
    r = run_channel(CH, P, K, opt);
    r.channel = chn;  r.desc = CH.desc;  r.opt = opt;
    if opt.save
        save(fullfile(opt.out, sprintf('ben_%s%s_%s.mat', chn, opt.tag, opt.sync)), 'r', '-v7');
    end
    R.(matlab.lang.makeValidName(chn)) = r;
end
end

function d = ben_defaults(here)
d = struct('channels', {{'awgn', '4tap', 'ho', 'be', 'be_rand', 'ho_var'}}, 'snr', -2:25, ...
           'nfr', 200, 'nfr_min', 50, 'nfr_max', 600, 'schemes', {{'B0', 'B1', 'S0', 'E1', 'E2', 'R2h', 'R2s', 'C3'}}, ...
           'sync', 'real', 'seed', 1, 'out', fullfile(here, 'ben_results'), 'h_smooth', 5, 'clip_db', 7, ...
           'ppm', 40, 'cfo_max', 1, 'lsb_rms', 45, 'peak_q', 0.99, 'r2map', 'spread', 'save', true, 'verbose', true, ...
           'soft_mode', 'nrm', 'soft_sh', 18, 'soft_sh_d', 16, 'soft_lim', 127, 'impulse', [], 'tag', '');
end

function F = lamgen(o, here)
% khung lambda nhu DMA rev 5 (pha C, test_soft_dec): phat khung loai t (0 khong ma 222 + CRC, 1 FEC, 2 REP2)
% -> kenh -> ofdm_rx_ref -> ofdm_soft_q(FFT nguyen, 16, 'nrmf') (chua bo lam trang)
d = ben_defaults(here);
d.channels = {'awgn', 'ho', 'be'};  d.snr = [2 4 6 8 10 12 16];  d.nfr = 6;  d.types = [0 1 2];
d.soft_mode = 'nrmf';  d.soft_sh = 16;  d.seed = 11;  d.verbose = false;
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(o, f{i}), o.(f{i}) = d.(f{i}); end, end
P = ofdm_params();  K = codec_tables(o.r2map);
F = struct('lam', {}, 'type', {}, 'info', {}, 'snr', {}, 'channel', {}, 'ref1', {}, 'ref0', {});
pre = 300;  post = 400;
for ic = 1:numel(o.channels)
    rng(o.seed + 1000 * ic, 'twister');
    CH = make_channel(o.channels{ic}, P, here);
    for snr = o.snr
        for t = o.types
            for k = 1:o.nfr
                switch t
                    case 0, info = rand_info(224);  bits = ofdm_payload_to_bits(info, P);
                    case 1, info = rand_info(111);  bits = ofdm_payload_to_bits(ofdm_fec_frame(info), P);
                    case 2, info = rand_info(55);   bits = enc_rep2(info, P, K);
                end
                x = ofdm_build_frame(bits, P);  x = x / sqrt(mean(abs(x).^2));
                h = CH.draw();  cfo = (2 * rand - 1) * o.cfo_max;
                w = (randn(pre + post + 3240, 1) + 1j * randn(pre + post + 3240, 1)) / sqrt(2);
                [y, ~, ~, meta] = channel_rx(x, h, cfo, o, P, snr, w, pre, post, []);
                rx = receive(y, P, o, meta, struct());
                if isempty(rx), continue; end
                lam = ofdm_soft_q(fftq(y, rx, P), o.soft_sh, o.soft_mode, o.soft_lim);
                ref = cell(1, 2);
                for kc = 0:1
                    l = lam;
                    if kc, c = floor(4 * median(abs(l)));  l = min(max(l, -c), c); end
                    l = l .* (1 - 2 * P.whiten);
                    switch t
                        case 0, ref{kc + 1} = [];
                        case 1, u = viterbi(reshape(l(K.il16), 2, []), K.o2);  ref{kc + 1} = bits2bytes(u(1:888));
                        case 2, u = viterbi(reshape(l(K.rep1) + l(K.rep2), 2, []), K.o2);  ref{kc + 1} = bits2bytes(u(1:440));
                    end
                end
                F(end + 1) = struct('lam', int8(lam), 'type', t, 'info', info, 'snr', snr, ...
                                    'channel', o.channels{ic}, 'ref1', ref{2}, 'ref0', ref{1}); %#ok<AGROW>
            end
        end
    end
end
end

%% ======================================================================
%%                          MOT KENH: QUET SNR
%% ======================================================================
function r = run_channel(CH, P, K, opt)
S = opt.schemes;  ns = numel(S);  nq = numel(opt.snr);
z = zeros(nq, ns);
r = struct('snr', opt.snr, 'schemes', {S}, 'nfr', z, 'nfe', z, 'nbe', z, 'nbits', z, 'ndet', z, ...
           'raw_err', zeros(nq, 1), 'raw_bits', zeros(nq, 1), 'snr_meas', zeros(nq, 1), 'secs', 0);
t0 = tic;
for iq = 1:nq
    snr = opt.snr(iq);
    n = 0;  target = opt.nfr_min;
    while n < target
        o = one_trial(CH, P, K, opt, snr);
        n = n + 1;
        for j = 1:ns
            e = o.(S{j});
            r.nfr(iq, j) = r.nfr(iq, j) + 1;  r.nfe(iq, j) = r.nfe(iq, j) + e.fe;
            r.nbe(iq, j) = r.nbe(iq, j) + e.be;  r.nbits(iq, j) = r.nbits(iq, j) + e.nb;
            r.ndet(iq, j) = r.ndet(iq, j) + e.det;
        end
        r.raw_err(iq) = r.raw_err(iq) + o.raw_err;  r.raw_bits(iq) = r.raw_bits(iq) + o.raw_bits;
        r.snr_meas(iq) = r.snr_meas(iq) + o.snr_meas;
        if n == target
            fer = r.nfe(iq, :) ./ r.nfr(iq, :);
            if n == opt.nfr_min && all(fer == 1), break; end              % moi phuong an deu hong: du
            if n < opt.nfr, target = opt.nfr;
            elseif n < opt.nfr_max && any(fer > 0.002 & fer < 0.3), target = min(opt.nfr_max, n + 100); end
        end
    end
    r.snr_meas(iq) = r.snr_meas(iq) / n;
    if opt.verbose
        fprintf('[%s %s] SNR %3d dB, %3d khung: FER %s  (%.0f s)\n', CH.name, opt.sync, snr, n, ...
                strjoin(cellfun(@(a, b) sprintf('%s %.3f', a, b), S, num2cell(r.nfe(iq, :) ./ r.nfr(iq, :)), ...
                                'UniformOutput', false), '  '), toc(t0));
    end
    % bo cac diem SNR cao khi 2 diem lien tiep moi phuong an deu FER 0 (ghi so khung 0 -> bang hieu la 0)
    if iq >= 2 && all(r.nfe(iq, :) == 0) && all(r.nfe(iq - 1, :) == 0) && all(r.nfr(iq, :) >= opt.nfr)
        r.skip_from = iq + 1;  break;
    end
end
r.secs = toc(t0);
end

%% ======================================================================
%%                     MOT KHUNG: PHAT -> KENH -> THU
%% ======================================================================
function o = one_trial(CH, P, K, opt, snr)
pre = 300;  post = 400;
want = @(varargin) any(ismember(varargin, opt.schemes));
h = CH.draw();                                       % mot hien thuc kenh (dung chung cho moi phuong an)
cfo = (2 * rand - 1) * opt.cfo_max;
nmax = pre + post + 2880 + 160 + 200;
w = (randn(nmax, 1) + 1j * randn(nmax, 1)) / sqrt(2);   % nhieu don vi (dung chung)
if ~isempty(opt.impulse)                             % nhieu xung (dung chung cho moi phuong an)
    w = w + impulses(opt.impulse, nmax, pre, 2880 + 160);
end
o = struct();
% ---- nhom khung chuan (B0 / S0 / E1) va B1 (cung bit, cat dinh) ----
info = rand_info(111);
bits = ofdm_payload_to_bits(ofdm_fec_frame(info), P);
x0 = ofdm_build_frame(bits, P);
x0 = x0 / sqrt(mean(abs(x0).^2));
[y, sig2, gq, meta] = channel_rx(x0, h, cfo, opt, P, snr, w, pre, post, []);
o.snr_meas = meta.snr_meas;
rx = receive(y, P, opt, meta, struct());
o.raw_bits = 1792;  o.raw_err = 896;
if ~isempty(rx), o.raw_err = sum(rx.bits ~= bits); end
o.B0 = dec_std_hard(rx, info, P);
if want('S0'), o.S0 = dec_std_soft(rx, info, P, K); end
qs = opt.schemes(startsWith(opt.schemes, 'S0q'));
for j = 1:numel(qs), o.(qs{j}) = dec_std_softq(rx, y, info, P, K, opt, qs{j}); end
if want('E1', 'S1')
    rx1 = receive(y, P, opt, meta, struct('h_smooth', opt.h_smooth));
    o.E1 = dec_std_hard(rx1, info, P);
    if want('S1'), o.S1 = dec_std_soft(rx1, info, P, K); end
end
if want('B1')
    xc = clip_frame(x0, opt.clip_db);  xc = xc * max(abs(x0)) / max(abs(xc));     % cung bien do dinh voi B0
    yc = channel_rx(xc, h, cfo, opt, P, snr, w, pre, post, sig2, gq);
    o.B1 = dec_std_hard(receive(yc, P, opt, meta, struct()), info, P);
end
if want('B1w')                                       % cat dinh, CUNG CONG SUAT voi B0 (truc SNR cua chinh no)
    xw = clip_frame(x0, opt.clip_db);  xw = xw / sqrt(mean(abs(xw).^2));
    [yw, ~, ~, mw] = channel_rx(xw, h, cfo, opt, P, snr, w, pre, post, []);
    o.B1w = dec_std_hard(receive(yw, P, opt, mw, struct()), info, P);
end
% ---- E2: 2 LTF ----
if want('E2')
    x2 = ofdm_build_frame(bits, P);  SL = P.N + P.CP;
    x2 = [x2(1:2 * SL); x2(SL + 1:2 * SL); x2(2 * SL + 1:end)];
    x2 = x2 / sqrt(mean(abs(x2).^2));
    [y2, ~, ~, m2] = channel_rx(x2, h, cfo, opt, P, snr, w, pre, post, []);
    o.E2 = dec_std_hard(receive(y2, P, opt, m2, struct('nltf', 2)), info, P);
    o.E2.nb = o.B0.nb;
end
% ---- R2: lap x2 theo tan so ----
if want('R2h', 'R2s', 'R2e', 'R2cw', 'R2hp', 'R2cp') || any(startsWith(opt.schemes, 'R2sq'))
    info2 = rand_info(55);
    br = enc_rep2(info2, P, K);
    xr = ofdm_build_frame(br, P);  xr = xr / sqrt(mean(abs(xr).^2));
end
qs = opt.schemes(startsWith(opt.schemes, 'R2sq'));
if want('R2h', 'R2s', 'R2e') || ~isempty(qs)
    [yr, ~, ~, mr] = channel_rx(xr, h, cfo, opt, P, snr, w, pre, post, []);
    rxr = receive(yr, P, opt, mr, struct());
    [o.R2h, o.R2s] = dec_rep2(rxr, info2, P, K);
    for j = 1:numel(qs), o.(qs{j}) = dec_rep2q(rxr, yr, info2, P, K, opt, qs{j}); end
    if want('R2e')
        [~, o.R2e] = dec_rep2(receive(yr, P, opt, mr, struct('h_smooth', opt.h_smooth)), info2, P, K);
    end
end
if want('R2cw')                                      % R2h + cat dinh, cung cong suat
    xw = clip_frame(xr, opt.clip_db);  xw = xw / sqrt(mean(abs(xw).^2));
    [yw, ~, ~, mw] = channel_rx(xw, h, cfo, opt, P, snr, w, pre, post, []);
    o.R2cw = dec_rep2(receive(yw, P, opt, mw, struct()), info2, P, K);
end
% ---- CUNG BIEN DO DINH (nhu ofdm_tx_signal: dinh cua CA tin hieu nhieu khung = amp -> moi khung cung he so):
%      phuong an X phat voi cong suat co dinh opt.pref.X = 1 / PAPR_q(X) (dinh = 1; PAPR phan vi opt.peak_q
%      tren nhieu khung, peak_ref). Nhieu co dinh theo truc "SNR cua B0 cung dinh": sig2 = 2 opt.pref.B0 / SNR. ----
if want('B0p', 'B1p', 'R2hp', 'R2cp')
    pr = opt.pref;
    s2 = 2 * pr.B0 / 10^(snr / 10);  g2 = opt.lsb_rms / sqrt(pr.B0 + s2);
    pw = @(x, p) x / sqrt(mean(abs(x).^2)) * sqrt(p);
    rxp = @(x, p) channel_rx(pw(x, p), h, cfo, opt, P, snr, w, pre, post, s2, g2);
    if want('B0p'), o.B0p = dec_std_hard(receive(rxp(x0, pr.B0), P, opt, meta, struct()), info, P); end
    if want('B1p'), o.B1p = dec_std_hard(receive(rxp(clip_frame(x0, opt.clip_db), pr.B1), P, opt, meta, struct()), info, P); end
    if want('R2hp'), o.R2hp = dec_rep2(receive(rxp(xr, pr.R2), P, opt, meta, struct()), info2, P, K); end
    if want('R2cp'), o.R2cp = dec_rep2(receive(rxp(clip_frame(xr, opt.clip_db), pr.R2c), P, opt, meta, struct()), info2, P, K); end
end
% ---- C3: R = 1/3 ----
if want('C3')
    info3 = rand_info(73);
    b3 = enc_c3(info3, P, K);
    x3 = ofdm_build_frame(b3, P);  x3 = x3 / sqrt(mean(abs(x3).^2));
    [y3, ~, ~, m3] = channel_rx(x3, h, cfo, opt, P, snr, w, pre, post, []);
    o.C3 = dec_c3(receive(y3, P, opt, m3, struct()), info3, P, K);
end
end

function pr = peak_ref(P, K, n, q, clip_db)
% cong suat trung binh khi dinh = 1, theo PAPR phan vi q tren n khung (bang goc 8 kHz), cho 4 loai khung
pa = zeros(n, 4);
papr = @(x) max(abs(x).^2) / mean(abs(x).^2);
for i = 1:n
    x = ofdm_build_frame(ofdm_payload_to_bits(ofdm_fec_frame(rand_info(111)), P), P);
    xr = ofdm_build_frame(enc_rep2(rand_info(55), P, K), P);
    pa(i, :) = [papr(x), papr(clip_frame(x, clip_db)), papr(xr), papr(clip_frame(xr, clip_db))];
end
v = sort(pa);  k = max(1, round(q * n));
pr = struct('B0', 1 / v(k, 1), 'B1', 1 / v(k, 2), 'R2', 1 / v(k, 3), 'R2c', 1 / v(k, 4), 'q', q, ...
            'papr_db', 10 * log10(v(k, :)));
end

function info = rand_info(nbytes)
% nbytes - 2 byte ngau nhien + CRC-16/CCITT (big-endian), nhu khung that
u = floor(256 * rand(1, nbytes - 2));
c = crc16_ccitt(u);
info = uint8([u, floor(c / 256), mod(c, 256)]);
end

function [y, sig2, gq, meta] = channel_rx(x, h, cfo, opt, P, snr, w, pre, post, sig2, gq)
% kenh + CFO + SCO + nhieu (sig2: [] -> dat theo SNR cua chinh tin hieu nay; cho truoc -> B1 dung nhieu cua B0)
% + luong tu int16. meta: n0 ly tuong, CFO that, SNR do lai
xs = [zeros(pre, 1); x; zeros(post, 1)];
yc = h.apply(xs);
n = (0:numel(yc) - 1).';
yc = yc .* exp(2j * pi * cfo / P.fsb * n);
if opt.ppm ~= 0                                     % dong ho ADC nhanh hon ppm: lay mau tai n (1 + e)
    ti = n * (1 + opt.ppm * 1e-6);  ti = ti(ti <= n(end));
    yc = interp1(n, yc, ti, 'spline');
end
fr = pre + (1:numel(x));  fr = fr(fr <= numel(yc));
p = mean(abs(yc(fr)).^2);
if nargin < 10 || isempty(sig2), sig2 = 2 * p / 10^(snr / 10); end     % SNR trong bang 4 kHz = p / (sig2 / 2)
y = yc + sqrt(sig2) * w(1:numel(yc));
if nargin < 11 || isempty(gq), gq = opt.lsb_rms / sqrt(p + sig2); end
y = min(max(round(real(y) * gq), -32768), 32767) + 1j * min(max(round(imag(y) * gq), -32768), 32767);
meta = struct('n0', pre + 1 + 3 * P.CP / 4 + h.main, 'cfo', cfo, 'snr_meas', 10 * log10(p / (sig2 / 2)));
end

function rx = receive(y, P, opt, meta, ro)
% ofdm_rx_ref (bo thu FPGA, float); dong bo that: chon khung gan n0 ly tuong nhat (+-40 mau), khong co -> mat
if strcmp(opt.sync, 'genie'), ro.n0 = round(meta.n0);  ro.cfo_hz = meta.cfo; end
res = ofdm_rx_ref(double(y), P, 'baseband', ro);
rx = [];
if isempty(res), return; end
[dmin, k] = min(abs([res.start] - meta.n0));
if dmin <= 40, rx = res(k); end
end

function x = clip_frame(x, db)                      % nhu ofdm_tx_signal (papr_clip_db)
a = sqrt(mean(abs(x).^2)) * 10^(db / 20);
k = abs(x) > a;  x(k) = a * x(k) ./ abs(x(k));
end

%% ======================================================================
%%                          MA HOA / GIAI MA
%% ======================================================================
function K = codec_tables(r2map)
if nargin < 1, r2map = 'spread'; end
K.m2 = [91 121];          % 133, 171 (bat phan)
K.m3 = [91 117 121];      % 133, 165, 171
k = (0:1791).';  K.il16 = mod(k, 112) * 16 + floor(k / 112) + 1;   % xen ke 16 x 112 (bit ma k -> vi tri)
% lap x2 (khung rep2): bit ma k -> hai vi tri bit kenh (song mang i va i + 28), bang chung voi bo phat
M = ofdm_rep2_map(r2map);  K.r2map = r2map;
K.rep1 = M.pos1;  K.rep2 = M.pos2;
for nm = {'m2', 'm3'}
    m = K.(nm{1});  o = zeros(128, numel(m));
    for rg = 0:127, for i = 1:numel(m), o(rg + 1, i) = mod(sum(bitget(bitand(rg, m(i)), 1:7)), 2); end, end
    K.(['o' nm{1}(2)]) = o;
end
end

function u = bytes2bits(b), b = double(b(:));  u = reshape(mod(floor(b * 2.^(-(0:7))), 2).', [], 1); end
function b = bits2bytes(u), b = uint8(reshape(u(:), 8, []).' * (2.^(0:7)).').'; end

function c = conv_enc(u, m)
% ma chap K = 7: reg = b*64 + state (bit moi o MSB), ra parity(reg & m_i), nhu ofdm_fec_frame
c = zeros(numel(m), numel(u));  st = 0;
for t = 1:numel(u)
    rg = u(t) * 64 + st;
    for i = 1:numel(m), c(i, t) = mod(sum(bitget(bitand(rg, m(i)), 1:7)), 2); end
    st = floor(rg / 2);
end
c = c(:);
end

function bits = enc_rep2(info, P, K)
u = [bytes2bits(info); 0; 0; zeros(6, 1)];          % 440 + 2 dem + 6 duoi = 448
c = conv_enc(u, K.m2);                              % 896
b = zeros(1792, 1);  b(K.rep1) = c;  b(K.rep2) = c; % xen ke + lap x2 theo tan so (ofdm_rep2_map)
bits = double(xor(b, P.whiten));                    % lam trang SAU khi lap
end

function bits = enc_c3(info, P, K)
u = [bytes2bits(info); zeros(6, 1)];                % 584 + 6 = 590 -> 1770 bit ma
c = [conv_enc(u, K.m3); double(rand(22, 1) > 0.5)]; % + 22 bit dem
x = zeros(1792, 1);  x(K.il16) = c;
bits = double(xor(x, P.whiten));
end

function lam = soft_from_rx(rx, P)
% gia tri mem cho 1792 bit kenh theo thu tu phat, da bo lam trang: > 0 -> bit 0
D = rx.D(:);
lam = reshape([real(D).'; imag(D).'], [], 1);
lam = lam .* (1 - 2 * P.whiten);
end

function e = res_of(dec, info)
nb = 8 * numel(info);
if isempty(dec), e = struct('fe', 1, 'be', nb / 2, 'nb', nb, 'det', 0); return; end
be = sum(bytes2bits(dec) ~= bytes2bits(info));
e = struct('fe', double(be > 0), 'be', be, 'nb', nb, 'det', 1);
end

function e = dec_std_hard(rx, info, P)
if isempty(rx), e = res_of([], info); return; end
dec = ofdm_fec_unframe(ofdm_bits_to_payload(rx.bits, P));   % Viterbi cung cua board (bit-exact)
e = res_of(dec, info);
end

%% ---------------- gia tri mem 8 bit (PL, ofdm_soft_q) ----------------
function Y = fftq(y, rx, P)
% dau ra FFT nguyen cua RTL cho khung rx (n0 = rx.start, CFO = rx.cfo_hz): cart_sat (bb_shift 2: +-8191),
% CORDIC rotate (lam tron xuong), FFT khong chia (lam tron) -- nhu sim/mc rtl_model.rot_fft
N = P.N;  SL = N + P.CP;  L = N / 2;
nn = (0:SL * 17 + N - 1).';
r = double(y(:));  r = min(max(real(r), -8191), 8191) + 1j * min(max(imag(r), -8191), 8191);
phi = rx.cfo_hz * pi * N / P.fsb;
seg = r(rx.start + nn) .* exp(-1j * phi / L * nn);
seg = floor(real(seg)) + 1j * floor(imag(seg));
Y = zeros(N, 17);
for s = 1:17, v = fft(seg(s * SL + (1:N)));  Y(:, s) = round(real(v)) + 1j * round(imag(v)); end
end

function [mode, ss, k] = qcfg(opt, name)
% S0q / R2sq: opt.soft_mode; ..f: bien the khung; ..d: thiet ke 1.2 ('sym', opt.soft_sh_d); ..k<k>: kep
mode = opt.soft_mode;  ss = opt.soft_sh;  k = 0;
t = regexprep(name, '^(S0q|R2sq)', '');
tk = regexp(t, '_s(\d+)$', 'tokens', 'once');                 % ..._s<SS>: SOFT_SH rieng cho phuong an nay
if ~isempty(tk), ss = str2double(tk{1});  t = regexprep(t, '_s\d+$', ''); end
if startsWith(t, 'f'), mode = [mode, 'f'];  if strcmp(mode, 'symf'), mode = 'frame'; end, t = t(2:end); end
if startsWith(t, 'd'), mode = 'sym';  ss = opt.soft_sh_d;  t = t(2:end); end
if startsWith(t, 'k'), k = str2double(t(2:end)); end
end

function lam = soft_q(rx, y, P, opt, name)
% lambda 8 bit nhu PL, theo thu tu phat, da bo lam trang (> 0 -> bit 0), kep theo trung vi neu ..k<k>
[mode, ss, k] = qcfg(opt, name);
lam = ofdm_soft_q(fftq(y, rx, P), ss, mode, opt.soft_lim);
if k > 0
    c = floor(k * median(abs(lam)));
    lam = min(max(lam, -c), c);
end
lam = lam .* (1 - 2 * P.whiten);
end

function e = dec_std_softq(rx, y, info, P, K, opt, name)
if isempty(rx), e = res_of([], info); return; end
lam = soft_q(rx, y, P, opt, name);
u = viterbi(reshape(lam(K.il16), 2, []), K.o2);
e = res_of(bits2bytes(u(1:888)), info);
end

function e = dec_rep2q(rx, y, info, P, K, opt, name)
if isempty(rx), e = res_of([], info); return; end
lam = soft_q(rx, y, P, opt, name);
u = viterbi(reshape(lam(K.rep1) + lam(K.rep2), 2, []), K.o2);
e = res_of(bits2bytes(u(1:440)), info);
end

function v = impulses(cfg, n, pre, nfr)
% cfg = [nmin nmax ms_min ms_max db_min db_max]: so xung ngau nhien trong khung, moi xung Gauss phuc,
% do dai va cong suat (dB so voi nhieu nen, nhieu nen = 1) ngau nhien deu
v = zeros(n, 1);
nx = randi([cfg(1) cfg(2)]);
for i = 1:nx
    len = round(8 * (cfg(3) + (cfg(4) - cfg(3)) * rand));
    a = 10^((cfg(5) + (cfg(6) - cfg(5)) * rand) / 20);
    s0 = pre + randi(max(1, nfr - len));
    v(s0 + (1:len)) = a * (randn(len, 1) + 1j * randn(len, 1)) / sqrt(2);
end
end

function e = dec_std_soft(rx, info, P, K)
if isempty(rx), e = res_of([], info); return; end
lam = soft_from_rx(rx, P);
c = lam(K.il16);
u = viterbi(reshape(c, 2, []), K.o2);
e = res_of(bits2bytes(u(1:888)), info);
end

function [eh, es] = dec_rep2(rx, info, P, K)
if isempty(rx), eh = res_of([], info);  es = eh; return; end
lam = soft_from_rx(rx, P);
l1 = lam(K.rep1);  l2 = lam(K.rep2);
hb = (sign(l1) + sign(l2)) / 2;                     % cung: giong nhau -> +-1, khac nhau -> 0 (xoa)
u = viterbi(reshape(hb, 2, []), K.o2);              % l1, l2 da theo thu tu bit ma
eh = res_of(bits2bytes(u(1:440)), info);
sb = l1 + l2;                                       % mem: cong hai ban
u = viterbi(reshape(sb, 2, []), K.o2);
es = res_of(bits2bytes(u(1:440)), info);
end

function e = dec_c3(rx, info, P, K)
if isempty(rx), e = res_of([], info); return; end
hb = 1 - 2 * double(xor(rx.bits, P.whiten));        % cung +-1
c = hb(K.il16);  c = c(1:1770);
u = viterbi(reshape(c, 3, []), K.o3);
e = res_of(bits2bytes(u(1:584)), info);
end

function u = viterbi(lam, o)
% Viterbi K = 7, ket thuc o trang thai 0 (6 bit duoi). lam: n x T (> 0 -> bit 0; 0 = xoa / khong biet).
% Do do nhanh = -sum lam_i (1 - 2 c_i) (cung +-1 -> tuong duong khoang cach Hamming). o: 128 x n bang ra.
[n, T] = size(lam);
ns  = (0:63).';  bin = floor(ns / 32);
s0  = mod(ns, 32) * 2;  s1 = s0 + 1;  r0 = bin * 64 + s0;  r1 = bin * 64 + s1;
g0 = 1 - 2 * o(r0 + 1, :);  g1 = 1 - 2 * o(r1 + 1, :);     % 64 x n
pm = [0; inf(63, 1)];
surv = false(64, T);
for t = 1:T
    l = lam(:, t);
    m0 = pm(s0 + 1) - g0 * l;  m1 = pm(s1 + 1) - g1 * l;
    pick = m1 < m0;
    pm = m0;  pm(pick) = m1(pick);
    surv(:, t) = pick;
end
u = zeros(T, 1);  s = 0;
for t = T:-1:1
    u(t) = floor(s / 32);
    s = mod(s, 32) * 2 + surv(s + 1, t);
end
if n < 0, u = []; end
end

%% ======================================================================
%%                              KENH
%% ======================================================================
function CH = make_channel(name, P, here)
CH = struct('name', name, 'desc', '');
switch name
    case 'awgn'
        CH.desc = 'AWGN, 1 tia';
        CH.draw = @() taps_ch(0, 1);
    case '4tap'
        CH.desc = '4 tia sim/mc: h[0]=1, h[37]=0,5, h[90]=-0,3, h[150]=0,15 (mau 96 kHz)';
        tau = [0 37 90 150] / 96000;  g = [1 0.5 -0.3 0.15] .* exp(-2j * pi * P.fc * tau);
        CH.draw = @() taps_ch(tau * P.fsb, g);
    case {'ho', 'ho_var'}
        % *_cir.mat cua lake_channel: tap DA KHU dap ung he do (ban 08/12; ban cu chua khu -> bao loi)
        fl = dir(fullfile(here, 'data', 'ho_20261206', '*_cir.mat'));
        assert(~isempty(fl), 'Khong thay data/ho_20261206/*_cir.mat (tao bang lake_channel)');
        C = cell(1, numel(fl));
        for i = 1:numel(fl)
            s = load(fullfile(fl(i).folder, fl(i).name));
            assert(isfield(s.ch, 'cir_win'), ['%s: _cir.mat ban cu (tap chua khu dap ung he do) -> ' ...
                   'tao lai bang lake_channel'], fl(i).name);
            C{i} = cir_stats(s.ch);
        end
        if strcmp(name, 'ho')
            CH.desc = sprintf('ho 06/12: %d CIR (_cir.mat da khu he do, ripple %s dB, nang luong ngoai CP %s dB, tre toi %.1f ms)', numel(C), ...
                              strjoin(cellfun(@(c) sprintf('%.0f', c.ripple), C, 'UniformOutput', false), '/'), ...
                              strjoin(cellfun(@(c) sprintf('%.0f', c.out_cp), C, 'UniformOutput', false), '/'), ...
                              max(cellfun(@(c) max(c.delay_smp), C)) / 8);
            CH.draw = @() pick_ho(C, false);
        else
            CH.desc = 'ho 06/12 bien doi cham: 93 % co dinh + 7 % khuech tan, tau_c 0,9 s (rho(0,4 s) ~0,975)';
            CH.draw = @() pick_ho(C, true);
        end
    case {'be', 'be_rand'}
        [Hm, f] = be_measured(P, here);
        if strcmp(name, 'be')
            [d, g] = fit_cir(Hm, f, P);
            CH.desc = sprintf('be 07/12 19:58 (|H| tu LTF): ho %.1f dB so TB tai %.0f Hz', min(db(Hm)), P.fc + 62.5 * f(argmin(db(Hm))));
            CH.draw = @() taps_ch(d, g * exp(2j * pi * rand));
        else
            nsft = 32;  V = cell(1, nsft);
            for i = 1:nsft
                [d, g] = fit_cir(circshift(Hm, 2 * (i - 1)), f, P);  V{i} = struct('d', d, 'g', g);
            end
            CH.desc = 'be 07/12, hinh dang |H| doi vong ngau nhien (buoc 2 song mang): ho o vi tri bat ky trong bang';
            CH.draw = @() pick_v(V);
        end
    otherwise
        error('kenh "%s" khong biet', name);
end
end

function y = db(H), y = 20 * log10(abs(H) / sqrt(mean(abs(H).^2))); end
function k = argmin(v), [~, k] = min(v); end

function c = cir_stats(ch)
% tap tu *_cir.mat + ripple |H| tren 64 song mang va nang luong ngoai CP (de mo ta kenh)
c = struct('delay_smp', ch.delay_smp(:).', 'taps', ch.taps(:).');
fa = (-32:32);  fa(fa == 0) = [];
Ha = exp(-2j * pi * fa(:) * c.delay_smp / 128) * c.taps(:);
c.ripple = 20 * log10(max(abs(Ha)) / min(abs(Ha)));
c.out_cp = 10 * log10(sum(abs(c.taps(c.delay_smp > 32 | c.delay_smp < -8)).^2) / sum(abs(c.taps).^2));
end

function h = pick_v(V)
v = V{randi(numel(V))};
h = taps_ch(v.d, v.g * exp(2j * pi * rand));
end

function h = pick_ho(C, vary)
c = C{randi(numel(C))};
g = c.taps(:).' * exp(2j * pi * rand);
if ~vary, h = taps_ch(c.delay_smp(:).', g); return; end
h = taps_var(c.delay_smp(:).', g, 0.93, 0.9);
end

function h = taps_ch(d, g)
% kenh tap tre (mau 8 kHz, co the le / am), ap dung trong mien tan so tren ca chuoi.
% Chuan hoa: |H|^2 trung binh tren 64 song mang tich cuc = 1 (cong suat thu trong bang = cong suat phat)
g = inband_norm(d, g);
[~, k] = max(abs(g));
h = struct('main', round(d(k)), 'apply', @(x) apply_taps(x, d, g));
end

function g = inband_norm(d, g)
fa = [-32:-1, 1:32].';
H = exp(-2j * pi * fa * d(:).' / 128) * g(:);
g = g / sqrt(mean(abs(H).^2));
end

function y = apply_taps(x, d, g)
n = numel(x);  nf = 2^nextpow2(n + 256);
k = [0:nf / 2 - 1, -nf / 2:-1].';
Hf = exp(-2j * pi * k * d(:).' / nf) * g(:);
y = ifft(fft(x, nf) .* Hf);
y = y(1:n);
end

function h = taps_var(d, g, mu2, tauc)
% moi tap: g_k (sqrt(mu2) + sqrt(1 - mu2) a_k(n)), a_k AR(1) phuc don vi voi hang so thoi gian tauc (s)
g = inband_norm(d, g);
[~, k] = max(abs(g));
h = struct('main', round(d(k)), 'apply', @(x) apply_var(x, d, g, mu2, tauc));
end

function y = apply_var(x, d, g, mu2, tauc)
n = numel(x);  y = zeros(n, 1);
a = exp(-1 / (tauc * 8000));
for k = 1:numel(d)
    e = (randn(n, 1) + 1j * randn(n, 1)) / sqrt(2) * sqrt(1 - a^2);
    v = filter(1, [1 -a], [(randn + 1j * randn) / sqrt(2) / sqrt(1 - a^2) * sqrt(1 - a^2); e]);
    v = v(2:end);
    gk = g(k) * (sqrt(mu2) + sqrt(1 - mu2) * v);
    xs = zeros(n, 1);
    if d(k) >= 0, xs(d(k) + 1:n) = x(1:n - d(k)); else, xs(1:n + d(k)) = x(1 - d(k):n); end
    y = y + gk .* xs;
end
end

function [Hm, f] = be_measured(P, here)
% |H| va pha tu LTF cac khung cua dump be 07/12 19:58 (ho sau nhat), trung binh phuc sau khi can pha
fd = fullfile(here, 'data', 'gui_20261207_195006', '20261207_195852_d__dump.txt');
assert(exist(fd, 'file') == 2, 'Khong thay dump be %s', fd);
res = ofdm_rx_ref(double(read_dump_samples(fd)), P, 'baseband');
H = [res.H];  ref = H(:, 1);
for i = 1:size(H, 2), H(:, i) = H(:, i) * exp(-1j * angle(ref' * H(:, i))); end
Hm = mean(H, 2);  f = P.active(:);
end

function [d, g] = fit_cir(Hm, f, P)
% tap tre nguyen (8 kHz) -16..48 khop H tai 64 song mang (LS co rang buoc nho)
d = -16:48;
A = exp(-2j * pi * f * d / P.N);
g = (A' * A + 1e-3 * eye(numel(d)) * trace(A' * A) / numel(d)) \ (A' * Hm);
g = g.';
end

%% ======================================================================
%%                               TU KIEM
%% ======================================================================
function ok = selfcheck()
P = ofdm_params();  K = codec_tables();  rng(7);
c = true(1, 7);
for t = 1:20
    info = rand_info(111);
    bits = ofdm_payload_to_bits(ofdm_fec_frame(info), P);
    rx = struct('bits', bits, 'D', reshape(complex(1 - 2 * bits(1:2:end), 1 - 2 * bits(2:2:end)), 56, 16));
    % 30 bit loi ngau nhien: Viterbi cung (ham nay) va ofdm_fec_unframe phai cho cung ket qua
    be = bits;  k = randperm(1792, 30);  be(k) = 1 - be(k);
    a = ofdm_fec_unframe(ofdm_bits_to_payload(be, P));
    lam = (1 - 2 * double(xor(be, P.whiten)));
    u = viterbi(reshape(lam(K.il16), 2, []), K.o2);
    c(1) = c(1) && isequal(a(:), bits2bytes(u(1:888)).');  c(2) = c(2) && dec_std_hard(rx, info, P).fe == 0;
    c(3) = c(3) && dec_std_soft(rx, info, P, K).fe == 0;
    info2 = rand_info(55);  br = enc_rep2(info2, P, K);
    rx2 = struct('bits', br, 'D', reshape(complex(1 - 2 * br(1:2:end), 1 - 2 * br(2:2:end)), 56, 16));
    [eh, es] = dec_rep2(rx2, info2, P, K);
    info3 = rand_info(73);  b3 = enc_c3(info3, P, K);
    rx3 = struct('bits', b3, 'D', []);
    c(4) = c(4) && eh.fe == 0;  c(5) = c(5) && es.fe == 0;  c(6) = c(6) && dec_c3(rx3, info3, P, K).fe == 0;
end
% lap x2: hai ban sao o song mang c va c + 28 cung symbol, cung I/Q
c(7) = all(K.rep2 - K.rep1 == 56) && numel(unique([K.rep1; K.rep2])) == 1792;
ok = all(c);
fprintf('ben_sim check (viterbi=unframe, B0, S0, R2h, R2s, C3, rep): %s -> %s\n', mat2str(c), ifs(ok, 'PASS', 'FAIL'));
end

function s = ifs(c, a, b), if c, s = a; else, s = b; end, end

%% ======================================================================
%%            PHAN BO |lambda| THEO SOFT_SH (pha A muc 2) + BANG KET QUA MEM
%% ======================================================================
function T = lamstats(o, here)
d = struct('channels', {{'awgn', 'be', 'ho', 'ho_var'}}, 'snr', 6:2:16, 'nfr', 60, 'levels', [15 45 135], ...
           'ss', 8:24, 'modes', {{'sym', 'frame', 'nrm', 'nrmf'}}, 'seed', 11, 'sync', 'genie', ...
           'out', fullfile(here, 'ben_results', 'soft'));
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(o, f{i}), o.(f{i}) = d.(f{i}); end, end
if ~exist(o.out, 'dir'), mkdir(o.out); end
P = ofdm_params();
base = struct('sync', o.sync, 'ppm', 40, 'cfo_max', 1, 'impulse', []);
T = struct('channel', {}, 'level', {}, 'snr', {}, 'mode', {}, 'ss', {}, 'nfr', {}, 'sat', {}, 'med', {}, ...
           'p10', {}, 'small', {}, 'clamp', {}, 'eqsh', {}, 'psh', {}, 'm', {});
t0 = tic;
for ic = 1:numel(o.channels)
    CH = make_channel(o.channels{ic}, P, here);
    for lv = o.levels
        opt = base;  opt.lsb_rms = lv;
        for snr = o.snr
            rng(o.seed + 1000 * ic + 10 * snr + lv, 'twister');
            A = cell(numel(o.modes), numel(o.ss));  [A{:}] = deal(zeros(0, 1));
            nc = zeros(numel(o.modes), numel(o.ss));  eqs = [];  pshs = [];  ms = [];  n = 0;
            for t = 1:o.nfr
                h = CH.draw();  cfo = (2 * rand - 1);
                info = rand_info(111);
                x0 = ofdm_build_frame(ofdm_payload_to_bits(ofdm_fec_frame(info), P), P);
                x0 = x0 / sqrt(mean(abs(x0).^2));
                nmax = 300 + 400 + 2880 + 160 + 200;
                w = (randn(nmax, 1) + 1j * randn(nmax, 1)) / sqrt(2);
                [y, ~, ~, meta] = channel_rx(x0, h, cfo, opt, P, snr, w, 300, 400, []);
                rx = receive(y, P, opt, meta, struct());
                if isempty(rx), continue; end
                Y = fftq(y, rx, P);  n = n + 1;
                for im = 1:numel(o.modes)
                    for is = 1:numel(o.ss)
                        [l, ~, inf_] = ofdm_soft_q(Y, o.ss(is), o.modes{im}, Inf);    % Inf: gia tri chua bao hoa
                        A{im, is} = [A{im, is}; l];  nc(im, is) = nc(im, is) + inf_.nclamp;
                    end
                end
                eqs(end + 1) = inf_.eq_sh;  pshs = [pshs; inf_.psh];  ms = [ms; inf_.m]; %#ok<AGROW>
            end
            for im = 1:numel(o.modes)
                for is = 1:numel(o.ss)
                    a = abs(A{im, is});
                    T(end + 1) = struct('channel', o.channels{ic}, 'level', lv, 'snr', snr, 'mode', o.modes{im}, ...
                        'ss', o.ss(is), 'nfr', n, 'sat', mean(a > 127), 'med', median(a), 'p10', prctile_(a, 10), ...
                        'small', mean(a <= 1), 'clamp', nc(im, is) / max(16 * n, 1), 'eqsh', mean(eqs), ...
                        'psh', mean(pshs), 'm', mean(ms)); %#ok<AGROW>
                end
            end
            fprintf('[lamstats %s lsb %d] SNR %d: %d khung, m %.1f, psh %.1f (%.0f s)\n', o.channels{ic}, lv, snr, n, ...
                    mean(ms), mean(pshs), toc(t0));
        end
    end
end
fid = fopen(fullfile(o.out, 'lamstats.csv'), 'w');
fprintf(fid, 'channel,lsb_rms,snr,mode,soft_sh,nfr,sat_frac,med_abs,p10_abs,frac_le1,clamp_frac,eq_sh,psh,m\n');
for i = 1:numel(T)
    fprintf(fid, '%s,%d,%d,%s,%d,%d,%.5f,%.1f,%.1f,%.4f,%.4f,%.2f,%.2f,%.2f\n', T(i).channel, T(i).level, T(i).snr, ...
            T(i).mode, T(i).ss, T(i).nfr, T(i).sat, T(i).med, T(i).p10, T(i).small, T(i).clamp, T(i).eqsh, T(i).psh, T(i).m);
end
fclose(fid);
end

function T = dumps(o, here)
% dump I/Q bang goc that (lenh 'd' cua app) -> ofdm_rx_ref -> giai cung / mem float / mem 8 bit (PL).
% Khong biet ban tin phat -> chi dem khung CRC dung theo tung cach giai (FEC 111 byte, REP2 55 byte).
d = struct('files', {{}}, 'soft_mode', 'nrm', 'soft_sh', 18, 'soft_sh_d', 16, 'soft_lim', 127, ...
           'out', fullfile(here, 'ben_results', 'soft'));
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(o, f{i}), o.(f{i}) = d.(f{i}); end, end
if isempty(o.files)
    fl = [dir(fullfile(here, 'data', 'gui_2026120*', '*_dump.txt')); dir(fullfile(here, 'data', 'ho_20261206', '*_dump.txt'))];
    o.files = fullfile({fl.folder}, {fl.name});
end
P = ofdm_params();  K = codec_tables('spread');
S = {'B0', 'S0', 'S0q', 'S0qf', 'S0qd', 'R2h', 'R2s', 'R2sq', 'R2sqf', 'R2sqd'};
T = struct('file', {}, 'nfr', {}, 'ok', {}, 'bbrms', {}, 'm', {});
crc = @(b) crc16_ccitt(double(b(1:end - 2))) == double(b(end - 1)) * 256 + double(b(end));
for i = 1:numel(o.files)
    y = read_dump_samples(o.files{i});
    res = ofdm_rx_ref(double(y), P, 'baseband');
    ok = zeros(1, numel(S));  mm = [];
    for k = 1:numel(res)
        rx = res(k);
        if rx.start + (P.N + P.CP) * 17 + P.N > numel(y), continue; end
        lam = soft_from_rx(rx, P);
        q = struct();
        for nm = {'S0q', 'S0qf', 'S0qd'}, q.(nm{1}) = soft_q(rx, y, P, o, nm{1}); end
        [~, ~, inf_] = ofdm_soft_q(fftq(y, rx, P), o.soft_sh, o.soft_mode);  mm(end + 1) = mean(inf_.m); %#ok<AGROW>
        b0 = ofdm_fec_unframe(ofdm_bits_to_payload(rx.bits, P));
        dec111 = @(l) bits2bytes(subsref(viterbi(reshape(l(K.il16), 2, []), K.o2), substruct('()', {1:888})));
        dec55 = @(l) bits2bytes(subsref(viterbi(reshape(l(K.rep1) + l(K.rep2), 2, []), K.o2), substruct('()', {1:440})));
        h = sign(lam(K.rep1)) + sign(lam(K.rep2));
        r2h = bits2bytes(subsref(viterbi(reshape(h / 2, 2, []), K.o2), substruct('()', {1:440})));
        v = [crc(b0), crc(dec111(lam)), crc(dec111(q.S0q)), crc(dec111(q.S0qf)), crc(dec111(q.S0qd)), ...
             crc(r2h), crc(dec55(lam)), crc(dec55(q.S0q)), crc(dec55(q.S0qf)), crc(dec55(q.S0qd))];
        ok = ok + v;
    end
    [~, nm] = fileparts(o.files{i});
    T(end + 1) = struct('file', nm, 'nfr', numel(res), 'ok', ok, 'bbrms', sqrt(mean(abs(y).^2)), 'm', mean(mm)); %#ok<AGROW>
    fprintf('%-45s %3d khung, |bb| rms %6.1f, m %.1f: %s\n', nm, numel(res), T(end).bbrms, T(end).m, ...
            strjoin(arrayfun(@(a, b) sprintf('%s %d', a{1}, b), S, ok, 'UniformOutput', false), ', '));
end
fid = fopen(fullfile(o.out, 'dumps_soft.csv'), 'w');
fprintf(fid, 'file,frames,bb_rms,m_mean,%s\n', strjoin(S, ','));
for i = 1:numel(T)
    fprintf(fid, '%s,%d,%.1f,%.2f,%s\n', T(i).file, T(i).nfr, T(i).bbrms, T(i).m, strjoin(arrayfun(@num2str, T(i).ok, 'UniformOutput', false), ','));
end
fclose(fid);
end

function p = prctile_(v, q), v = sort(v(:)); if isempty(v), p = NaN; return; end, p = v(max(1, round(q / 100 * numel(v)))); end

function T = soft_report(outd)
% bang SNR @ FER <= 1 % (va 10 %) cho moi file ben_*.mat trong outd
fl = dir(fullfile(outd, 'ben_*.mat'));
assert(~isempty(fl), 'Chua co ket qua trong %s', outd);
T = struct('file', {}, 'scheme', {}, 's10', {}, 's1', {});
L = {};
for i = 1:numel(fl)
    s = load(fullfile(outd, fl(i).name));  r = s.r;
    fer = r.nfe ./ max(r.nfr, 1);
    if isfield(r, 'skip_from'), fer(r.skip_from:end, :) = 0; end
    L{end + 1} = sprintf('\n### %s — %s\n\n| Phương án | SNR @ FER ≤ 10 %% | SNR @ FER ≤ 1 %% |\n|---|---|---|', ...
                         strrep(fl(i).name, '.mat', ''), r.desc); %#ok<AGROW>
    for j = 1:numel(r.schemes)
        a = thresh(r.snr, fer(:, j), 0.1);  b = thresh(r.snr, fer(:, j), 0.01);
        L{end + 1} = sprintf('| %s | %s | %s |', r.schemes{j}, fmt(a), fmt(b)); %#ok<AGROW>
        T(end + 1) = struct('file', fl(i).name, 'scheme', r.schemes{j}, 's10', a, 's1', b); %#ok<AGROW>
    end
end
fid = fopen(fullfile(outd, 'thresholds_soft.csv'), 'w');
fprintf(fid, 'file,scheme,snr_fer10,snr_fer1\n');
for i = 1:numel(T), fprintf(fid, '%s,%s,%.2f,%.2f\n', T(i).file, T(i).scheme, T(i).s10, T(i).s1); end
fclose(fid);
fid = fopen(fullfile(outd, 'results_soft.md'), 'w');
fprintf(fid, '# ben_sim — gia tri mem 8 bit (tu sinh boi ben_sim(''softreport''), %s)\n', datestr(now, 'yyyy-mm-dd HH:MM'));
fprintf(fid, '%s\n', L{:});
fclose(fid);
fprintf('%s\n', L{:});
end

%% ======================================================================
%%                          BANG + HINH (report)
%% ======================================================================
function T = report(outd)
fl = dir(fullfile(outd, 'ben_*_*.mat'));
assert(~isempty(fl), 'Chua co ket qua trong %s', outd);
T = struct('channel', {}, 'sync', {}, 'scheme', {}, 'rate', {}, 's10', {}, 's1', {}, 'g10', {}, 'g1', {});
rate = struct('B0', 1, 'B1', 1, 'S0', 1, 'E1', 1, 'E2', 18 / 19, 'R2h', 55 / 111, 'R2s', 55 / 111, 'C3', 73 / 111, 'S1', 1, 'R2e', 55 / 111, ...
              'B1w', 1, 'R2cw', 55 / 111, 'B0p', 1, 'B1p', 1, 'R2hp', 55 / 111, 'R2cp', 55 / 111);
order = {'awgn', '4tap', 'ho', 'ho_var', 'be', 'be_rand'};
names = {fl.name};
L = {};
for sy = {'real', 'genie'}
    for ic = 1:numel(order)
        k = find(strcmp(names, sprintf('ben_%s_%s.mat', order{ic}, sy{1})), 1);
        if isempty(k), continue; end
        s = load(fullfile(outd, names{k}));  r = s.r;
        S = r.schemes;  fer = r.nfe ./ max(r.nfr, 1);  ber = r.nbe ./ max(r.nbits, 1);
        if isfield(r, 'skip_from'), fer(r.skip_from:end, :) = 0;  ber(r.skip_from:end, :) = 0; end
        th = zeros(numel(S), 2);
        for j = 1:numel(S), th(j, :) = [thresh(r.snr, fer(:, j), 0.1), thresh(r.snr, fer(:, j), 0.01)]; end
        jb = find(strcmp(S, 'B0'));
        L{end + 1} = sprintf('\n### %s, đồng bộ %s — %s\n', order{ic}, ifs(strcmp(sy{1}, 'real'), 'thật (Schmidl-Cox)', 'lý tưởng'), r.desc); %#ok<AGROW>
        L{end + 1} = '| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |'; %#ok<AGROW>
        L{end + 1} = '|---|---|---|---|---|---|'; %#ok<AGROW>
        for j = 1:numel(S)
            jr = jb;                                 % nhom "cung bien do dinh" (..p) so voi B0p
            if S{j}(end) == 'p' && any(strcmp(S, 'B0p')), jr = find(strcmp(S, 'B0p')); end
            g = th(jr, :) - th(j, :);
            L{end + 1} = sprintf('| %s | %.2f | %s | %s | %s | %s |', S{j}, rate.(S{j}), fmt(th(j, 1)), fmt(th(j, 2)), ...
                                 fmtg(g(1), j == jr), fmtg(g(2), j == jr)); %#ok<AGROW>
            T(end + 1) = struct('channel', order{ic}, 'sync', sy{1}, 'scheme', S{j}, 'rate', rate.(S{j}), ...
                                's10', th(j, 1), 's1', th(j, 2), 'g10', g(1), 'g1', g(2)); %#ok<AGROW>
        end
        rb = r.raw_err ./ max(r.raw_bits, 1);
        L{end + 1} = sprintf('\nBER thô B0 (trước Viterbi): %s', strjoin(arrayfun(@(a, b) sprintf('%d dB %.2g', a, b), ...
                     r.snr(1:5:end), rb(1:5:end).', 'UniformOutput', false), ', ')); %#ok<AGROW>
        plot_channel(r, fer, ber, rate, outd, sy{1});
    end
end
fid = fopen(fullfile(outd, 'results.md'), 'w');
fprintf(fid, '# ben_sim — bảng ngưỡng (tự sinh bởi ben_sim(''report''), %s)\n\n', datestr(now, 'yyyy-mm-dd HH:MM'));
fprintf(fid, 'SNR = SNR trong băng 4 kHz của tín hiệu thu. "> 25" = chưa đạt trong dải mô phỏng. Lợi dương = cần ít SNR hơn B0.\n');
fprintf(fid, '%s\n', L{:});
fclose(fid);
fid = fopen(fullfile(outd, 'thresholds.csv'), 'w');
fprintf(fid, 'channel,sync,scheme,rate,snr_fer10,snr_fer1,gain10_db,gain1_db\n');
for i = 1:numel(T)
    fprintf(fid, '%s,%s,%s,%.3f,%.2f,%.2f,%.2f,%.2f\n', T(i).channel, T(i).sync, T(i).scheme, T(i).rate, T(i).s10, T(i).s1, T(i).g10, T(i).g1);
end
fclose(fid);
fprintf('%s\n', L{:});
end

function s = fmt(x), if isnan(x), s = '> 25'; else, s = sprintf('%.1f dB', x); end, end
function s = fmtg(g, isb)
if isb, s = '—'; elseif isnan(g), s = '?'; else, s = sprintf('%+.1f dB', g); end
end

function x = thresh(snr, fer, tgt)
% SNR nho nhat ma tu do tro len FER <= tgt (noi suy log FER giua hai diem)
fer = fer(:).';  ok = fer <= tgt;
k = find(~ok, 1, 'last');
if isempty(k), x = snr(1); return; end
if k == numel(fer), x = NaN; return; end
f1 = max(fer(k), 1e-6);  f2 = max(fer(k + 1), 1e-4);
x = snr(k) + (log10(f1) - log10(tgt)) / (log10(f1) - log10(f2)) * (snr(k + 1) - snr(k));
x = min(max(x, snr(k)), snr(k + 1));
end

function plot_channel(r, fer, ber, rate, outd, sy)
S = r.schemes;
col = [0 0 0; 0.85 0.33 0.1; 0.93 0.69 0.13; 0.49 0.18 0.56; 0.47 0.67 0.19; 0.3 0.75 0.93; 0.64 0.08 0.18; 0 0.45 0.74];  mk = {'o', 's', 'd', '^', 'v', '>', '<', 'p', 'h', 'x'};
col = [col; 0.5 0.5 0.5; 0 0.6 0.3];
fg = figure('Visible', 'off', 'Position', [50 50 1500 480]);
tl = tiledlayout(fg, 1, 3, 'TileSpacing', 'compact');
title(tl, sprintf('%s — đồng bộ %s', r.desc, ifs(strcmp(sy, 'real'), 'thật (Schmidl-Cox)', 'lý tưởng')), 'Interpreter', 'none');
ax = nexttile(tl);  hold(ax, 'on');
for j = 1:numel(S), semilogy(ax, r.snr, max(fer(:, j), 1e-3), ['-' mk{j}], 'Color', col(j, :), 'MarkerSize', 4); end
set(ax, 'YScale', 'log');  ylim(ax, [1e-3 1]);  grid(ax, 'on');  xlabel(ax, 'SNR trong băng (dB)');  ylabel(ax, 'FER');
yline(ax, [0.1 0.01], 'k:');  legend(ax, S, 'Location', 'southwest');
ax = nexttile(tl);  hold(ax, 'on');
for j = 1:numel(S), semilogy(ax, r.snr, max(ber(:, j), 1e-6), ['-' mk{j}], 'Color', col(j, :), 'MarkerSize', 4); end
set(ax, 'YScale', 'log');  ylim(ax, [1e-6 0.5]);  grid(ax, 'on');  xlabel(ax, 'SNR trong băng (dB)');  ylabel(ax, 'BER sau giải mã');
ax = nexttile(tl);  hold(ax, 'on');
for j = 1:numel(S), plot(ax, r.snr, rate.(S{j}) * (1 - fer(:, j)), ['-' mk{j}], 'Color', col(j, :), 'MarkerSize', 4); end
grid(ax, 'on');  xlabel(ax, 'SNR trong băng (dB)');  ylabel(ax, 'thông lượng tương đối (tốc độ tin x (1 - FER))');
ylim(ax, [0 1.05]);
exportgraphics(fg, fullfile(outd, sprintf('ben_%s_%s.png', r.channel, sy)), 'Resolution', 110);
close(fg);
end

%% ======================================================================
%  test_ho.m -- KICH BAN TAI MOI DIEM DO NGOAI HO (TEST_HO.md muc 5.2)
%    H0  nhieu      : khong phat; lenh n (muc nhieu), T.silence_s s lenh g (bat nham khi im lang),
%                     dump 4 goi im lang -> noise_dbfs (lake_channel)
%    H1  tone       : tone 33 kHz T.amp_tone trong T.tone_s + 10 s; lenh m -> muc, CFO, coh
%    H2  probe      : vong tham do 4 s (make_probe) phat lien tuc; T.ndump lan dump T.npkt goi
%                     (UART hoac XSCT) -> lake_channel: SNR, tre da duong, Bc, Doppler
%    H3  OFDM       : T.frames khung thu co FEC (T.amp_ofdm, cat dinh T.clip_db) -> % khung dung
%  Cuoi: bang tom tat, <T.dir>/<T.tag>_summary.txt, them 1 dong vao <T.dir>/ho_points.csv.
%  Moi buoc trong try/catch: loi o mot buoc duoc ghi vao tom tat, cac buoc sau van chay.
%
%  Truoc khi chay: DONG TERA TERM. Board: bitstream rev 3 + app rev 3.8 (lenh D neu T.use_xsct).
%  T.tx_local = false (hai noi): truoc moi buoc script in "BAO BEN PHAT: ..." va cho Enter.
%  Ham phu dung chung (tach tu test_vitri.m): board_status, board_ensure, set_fixed_level,
%  find_device, adc_peak, classify_frames.
%  ======================================================================
clear; clc;

%% ---------------- THIET LAP ----------------
T.port = 'COM6';  T.device = 'Scarlett';
T.tag = 'ho_P1_2m';  T.dist_m = 2;  T.depth_tx_m = NaN;  T.depth_rx_m = NaN;
T.water_m = NaN;  T.temp_c = NaN;  T.mount = 'coc';  T.note = '';
T.dir = fullfile('data', ['ho_' datestr(now, 'yyyymmdd')]);
T.tx_local = true;       % true: laptop này phát qua Focusrite; false: hiện lời nhắc cho bên phát, chờ Enter
T.steps = {'H0', 'H1', 'H2', 'H3'};
T.gain = 4;                      % AGC tắt, mức cố định
T.rmin = 'auto';                 % 'auto' (rmin_rule.m): sau lệnh n (H0) rmin = 8 x R_noise; sau tone H1
                                 % rmin = sqrt(R_noise x R_signal), R_signal = 128 x rms² OFDM ước từ |bb| tone − 8 dB
                                 % (x T.amp_ofdm / T.amp_tone); hoặc một số cố định, ví dụ 300000
T.rmin_fallback = 300000;        % rmin trước H0 / khi bỏ H0 hoặc không đọc được R_noise
T.amp_tone = 0.9;  T.amp_probe = 0.9;  T.amp_ofdm = 0.9;  T.clip_db = 7;
T.tone_s = 30;  T.npkt = 16;  T.ndump = 2;  T.use_xsct = false;
T.frames = 60;  T.silence_s = 10;
T.preroll_s = 2.0;       % im lang dau file phat H3 (nhu test_vitri)

%% ---------------- CHUAN BI ----------------
t_all = tic;
P   = ofdm_params();
PER = (P.N + P.CP) * P.frame_syms / P.fsb + 0.150;     % chu ky khung H3 (khoang nghi 150 ms)
CP_MS = 1000 * P.CP / P.fsb;                           % 4 ms
here = fileparts(mfilename('fullpath'));
if isempty(regexp(T.dir, '^([A-Za-z]:|[\\/])', 'once')), T.dir = fullfile(here, T.dir); end
guard_datadir(T.dir);                                  % board / audioplayer gia -> T.dir phai la thu muc tam
if ~exist(T.dir, 'dir'), mkdir(T.dir); end
LSB_FS = @(g) 4096 * 2.^g * 0.5;                       % |bb| (LSB) ung voi 0 dBFS ADC (FIR_GAIN 0,5)
note = strtrim(sprintf('%s mount=%s', T.note, T.mount));
rxo  = {'port', T.port, 'dir', T.dir, 'dist_m', T.dist_m, 'depth_m', T.depth_rx_m, 'note', note};
lko  = struct('dist_m', T.dist_m, 'depth_tx_m', T.depth_tx_m, 'depth_rx_m', T.depth_rx_m, ...
              'water_m', T.water_m, 'temp_c', T.temp_c);
if guard_datadir()                                     % kiem thu voi board gia: lake_summary vao T.dir (da kiem la tam)
    lko.summary_csv = fullfile(T.dir, 'lake_summary.csv');
end
E = {};  W = {};                                       % loi, canh bao
RMIN_AUTO = ischar(T.rmin) && strcmpi(T.rmin, 'auto');
if RMIN_AUTO, RMIN = T.rmin_fallback; else, RMIN = T.rmin; end   % rmin dang dung (so)
RMIN_SRC = ifs(RMIN_AUTO, 'auto: chua do', 'co dinh');
RN = NaN;                                              % R_noise tu lenh n (H0)
if RMIN_AUTO && ~want(T, 'H0')
    W{end + 1} = sprintf('T.rmin = auto nhung bo H0 (khong co lenh n) -> dung rmin %d.', RMIN);
end
H0 = struct('noise_lsb_n', NaN, 'noise_dbfs_n', NaN, 'noise_dbfs', NaN, 'noise_lsb', NaN, 'junk', NaN, 'file', '');
H1 = struct('n', 0, 'tone_dbfs', NaN, 'peak_dbfs', NaN, 'cfo_mean', NaN, 'cfo_std', NaN, 'coh', NaN, 'clip', false);
H2 = struct('R', {{}}, 'files', {{}}, 'snr_inband', NaN, 'snr_corr', NaN, 'tone_dbfs', NaN, 'n_chirp', NaN, ...
            'mode', '', 'tau_rms', NaN, 'excess20', NaN, 'bc50', NaN, 'rho_4s', NaN, 'cfo_std', NaN, ...
            'peak_dbfs', NaN, 'ofdm_found', NaN, 'ofdm_ok', NaN);
H3 = classify_frames([], PER * 1000);  H3.peak_dbfs = NaN;  H3.gain = NaN;  H3.cfo_std = NaN;
devid = [];  metaf = fullfile(here, 'probe_meta.mat');

try
    st = board_status(T.port, 'dir', T.dir);           % helper ghi session.log vao T.dir (khong vao matlab/data)
    if isnan(st.agc), error('App tren board chua co tu dong muc: nap app rev 3.8.'); end
    if ~isnan(st.ltf) && st.ltf ~= 0, rx_log('f', 'value', 0, 'port', T.port, 'dir', T.dir); end
    board_ensure(T.port, 'fec',  'e', 1, 'dir', T.dir);   % rev 3.9: e quay vong 0/1/2, board_ensure go den khi = 1
    board_ensure(T.port, 'test', 'k', 1, 'dir', T.dir);
    set_fixed_level(T.port, T.gain, RMIN, 'dir', T.dir);
catch err
    E{end + 1} = sprintf('Chuan bi board: %s', err.message);
    fprintf(2, '%s\n', E{end});
end
try
    % vong tham do: probe.wav + probe_meta.mat trong matlab/ (lake_channel doc meta nay).
    % clip_db Inf giong run_tx mac dinh (S.papr_clip_db = Inf) de khop voi ben phat o kieu B.
    [yp, pmeta] = make_probe(P, struct('amp', T.amp_probe, 'clip_db', Inf, 'verbose', false));
    pl = ofdm_fec_payloads('test', 50, P);
    if T.tx_local, devid = find_device(T.device); end
catch err
    E{end + 1} = sprintf('Chuan bi tin hieu / thiet bi phat: %s', err.message);
    fprintf(2, '%s\n', E{end});
end
input(sprintf('Diem %s (%g m): dau do da co dinh, nuoc yen. Enter de bat dau... ', T.tag, T.dist_m), 's');

%% ---------------- H0: nhieu ----------------
if want(T, 'H0')
    fprintf('\n===== H0: nhieu (khong phat gi) =====\n');
    try
        tell(T, 'KHÔNG phát gì (im lặng) cho đến khi được báo tiếp');
        on = rx_log('n', rxo{:});
        tk = regexp(strjoin(on.lines, ' '), 'rms ([\d.]+) LSB', 'tokens', 'once');
        if ~isempty(tk)
            H0.noise_lsb_n  = str2double(tk{1});
            H0.noise_dbfs_n = 20 * log10(max(H0.noise_lsb_n, 0.1) / LSB_FS(T.gain));
        end
        for j = 1:numel(on.lines)
            [kd, vv] = app_parse_line(on.lines{j});
            if strcmp(kd, 'noise'), RN = vv.Rn; end
        end
        if RMIN_AUTO                                  % chua co muc tin hieu: rmin = 8 x R_noise (rmin_rule)
            if ~isnan(RN) && RN > 0
                [RMIN, how] = rmin_rule(RN);  RMIN_SRC = ['auto H0: ' how];
            else
                RMIN_SRC = 'auto: khong doc duoc R_noise';
                W{end + 1} = sprintf('H0: khong doc duoc R_noise tu lenh n -> giu rmin %d.', RMIN);
            end
            fprintf('rmin = %d (%s)\n', RMIN, RMIN_SRC);
        end
        rx_log('r', 'value', RMIN, rxo{:});           % lenh n tu dat rmin = 8 x nhieu -> dat lai
        if T.silence_s > 0
            o0 = rx_log('g', 'N', 1000, 'secs', T.silence_s, 'idle', T.silence_s + 10, ...
                        'tag', [T.tag '_H0_imlang'], rxo{:});
            H0.junk = size(o0.rows, 1);
        end
        od = rx_log('d', 'npkt', 4, 'analyze', false, 'tag', [T.tag '_H0_nhieu'], rxo{:});
        H0.file = od.files{1};
        lo = lko;  lo.meta = metaf;  lo.gain = od.status.gain_shift;  lo.tag = [T.tag '_H0'];
        lo.note = [note ' H0_nhieu'];  lo.summary_csv = '';  lo.plot = false;   % khong vao lake_summary
        R0 = lake_channel(H0.file, lo);
        H0.noise_dbfs = R0.noise_dbfs;  H0.noise_lsb = R0.noise_lsb_rms;
        fprintf('-> nhieu (lenh n) %.1f LSB rms = %.1f dBFS; dump: trong bang %.1f dBFS (%.1f LSB rms); %d bat nham trong %d s\n', ...
                H0.noise_lsb_n, H0.noise_dbfs_n, H0.noise_dbfs, H0.noise_lsb, H0.junk, T.silence_s);
        if H0.junk > 0
            W{end + 1} = sprintf('H0: %d lan bat nham khi im lang -> tang T.rmin (H3 chi la thu).', H0.junk);
        end
    catch err
        E{end + 1} = sprintf('H0: %s', err.message);  fprintf(2, '%s\n', E{end});
    end
end
nlsb = H0.noise_lsb;  if isnan(nlsb), nlsb = H0.noise_lsb_n; end
ndb  = H0.noise_dbfs; if isnan(ndb), ndb = H0.noise_dbfs_n; end

%% ---------------- H1: tone ----------------
if want(T, 'H1')
    fprintf('\n===== H1: tone 33 kHz, amp %.2f, %d s =====\n', T.amp_tone, T.tone_s);
    po = [];
    try
        if T.tx_local
            yt = ofdm_tone(P, struct('mode', 'tone', 'tone_s', T.tone_s + 10, 'amp', T.amp_tone, 'fc', P.fc));
            po = audioplayer(yt, P.fs, 24, devid);  play(po);  pause(2.0);
        else
            tell(T, sprintf('bật run_tx S.mode=''tone'', S.amp=%g, S.tone_s=%d', T.amp_tone, T.tone_s + 30));
        end
        om = rx_log('m', 'secs', T.tone_s, 'analyze', false, 'tag', [T.tag '_H1_tone'], rxo{:});
        po = stop_po(po);  tell_stop(T);
        rows = om.rows;  g = om.status.gain_shift;  H1.n = size(rows, 1);
        if H1.n >= 3
            H1.tone_dbfs = median(rows(:, 3));
            H1.cfo_mean  = mean(rows(:, 2) - P.fc);  H1.cfo_std = std(rows(:, 2) - P.fc);
            H1.coh       = median(rows(:, 6));
            H1.peak_dbfs = 20 * log10(max(rows(:, 5)) / LSB_FS(g));
            H1.clip      = max(rows(:, 5)) >= 32000;
            fprintf('-> tone %.1f dBFS (dinh %.1f dBFS), CFO %+.2f Hz (do lech %.2f), coh %.2f, %d khoi\n', ...
                    H1.tone_dbfs, H1.peak_dbfs, H1.cfo_mean, H1.cfo_std, H1.coh, H1.n);
            if RMIN_AUTO && ~isnan(RN) && RN > 0
                % co muc tin hieu: rmin = sqrt(R_noise x R_signal); |bb| tone (cung gain voi n) -> rms OFDM - 8 dB,
                % quy theo bien do phat OFDM / tone
                bb = median(rows(:, 4)) * T.amp_ofdm / T.amp_tone;
                [RMIN, how] = rmin_rule(RN, 'tone', bb);
                RMIN_SRC = sprintf('auto H1: %s, tone |bb| %.0f LSB', how, median(rows(:, 4)));
                fprintf('rmin = %d (%s)\n', RMIN, RMIN_SRC);
                rx_log('r', 'value', RMIN, rxo{:});
            end
            if H1.peak_dbfs > -6 || H1.clip
                W{end + 1} = sprintf('H1: dinh ADC %.1f dBFS > -6 dBFS%s -> giam T.amp_* (0,3 -> 0,1) hoac T.gain.', ...
                                     H1.peak_dbfs, repmat(' (BAO HOA bang goc)', 1, H1.clip));
            end
            if ~isnan(nlsb) && nlsb < 4 && H1.peak_dbfs < -30
                k = max(1, min(floor((-12 - H1.peak_dbfs) / 6.02), ceil(log2(8 / max(nlsb, 0.5)))));
                W{end + 1} = sprintf(['H1: tone thap (dinh %.1f dBFS) ma nhieu chi %.1f LSB -> tang T.gain len %d ' ...
                                      '(khong tang SNR, chi tranh mat thong tin khi cat ve 16 bit).'], H1.peak_dbfs, nlsb, T.gain + k);
            end
            if H1.coh < 0.5
                W{end + 1} = sprintf('H1: coh %.2f thap -> tone yeu hoac kenh bien doi nhanh (xem H2).', H1.coh);
            end
        else
            W{end + 1} = 'H1: khong nhan duoc dong M nao (tone khong toi? dung cong / kenh L-R?).';
        end
    catch err
        stop_po(po);
        E{end + 1} = sprintf('H1: %s', err.message);  fprintf(2, '%s\n', E{end});
    end
end

%% ---------------- H2: probe ----------------
if want(T, 'H2')
    fprintf('\n===== H2: vong tham do, amp %.2f, %d x dump %d goi (%s) =====\n', T.amp_probe, T.ndump, T.npkt, ...
            ifs(T.use_xsct, 'XSCT', 'UART'));
    po = [];
    try
        if T.tx_local
            % noi nhieu vong thanh MOT buffer (khong ho giua cac vong), du dai cho ca T.ndump lan dump:
            % moi lan ~ chup 0,512*npkt s + truyen (UART ~4,5 s/goi, XSCT ~25 s) + 8 s du phong
            t_dump = 0.512 * T.npkt + ifs(T.use_xsct, 25, 4.5 * T.npkt) + 8;
            ncyc = ceil((T.ndump * t_dump + 10) / (numel(yp) / P.fs));
            po = audioplayer(repmat(yp(:), ncyc, 1), P.fs, 24, devid);  play(po);  pause(1.5);
            fprintf('Phat %d vong (%.0f s)\n', ncyc, ncyc * numel(yp) / P.fs);
        else
            tell(T, sprintf('bật run_tx S.mode=''probe'', S.amp=%g, S.loop=Inf', T.amp_probe));
        end
        gains = [];
        for k = 1:T.ndump
            try
                if ~isempty(po) && ~isplaying(po), play(po); pause(1.0); end    % buffer het som -> phat lai
                od = rx_log('d', 'npkt', T.npkt, 'xsct', T.use_xsct, 'analyze', false, ...
                            'tag', sprintf('%s_H2_%d', T.tag, k), rxo{:});
                H2.files{end + 1} = od.files{1};  gains(end + 1) = od.status.gain_shift; %#ok<SAGROW>
            catch err
                E{end + 1} = sprintf('H2 dump %d: %s', k, err.message);  fprintf(2, '%s\n', E{end});
            end
        end
        po = stop_po(po);  tell_stop(T);
        for k = 1:numel(H2.files)
            try
                lo = lko;  lo.meta = metaf;  lo.gain = gains(k);  lo.tag = T.tag;
                lo.note = sprintf('%s amp_probe=%g H2_%d', note, T.amp_probe, k);
                H2.R{end + 1} = lake_channel(H2.files{k}, lo);
            catch err
                E{end + 1} = sprintf('H2 lake_channel %d: %s', k, err.message);  fprintf(2, '%s\n', E{end});
            end
        end
        if ~isempty(H2.R)
            % gom bang cell (lake_collect), KHONG ghep [H2.R{:}]: dump co / khong co khung OFDM hay chirp
            % tung tra bo truong khac nhau -> "Number of fields in structure arrays being concatenated do not match"
            Rc = H2.R;  g = @(f) lake_collect(Rc, f);  nsum = @(x) sum(x(~isnan(x)));
            H2.snr_inband = nmean(g('snr_inband_db'));  H2.snr_corr = nmean(g('snr_corr_db'));
            H2.tone_dbfs  = nmean(g('tone_dbfs'));      H2.n_chirp  = nsum(g('n_chirp'));
            H2.mode       = strjoin(g('chirp_mode'), '/');
            H2.tau_rms    = nmedian(g('tau_rms_ms'));   H2.excess20 = nmax(g('excess20_ms'));
            H2.bc50       = nmedian(g('bc50_hz'));      H2.rho_4s   = nmean(g('rho_4s'));
            H2.cfo_std    = nmean(g('cfo_std_hz'));     H2.peak_dbfs = nmax(g('peak_dbfs'));
            H2.ofdm_found = nsum(g('ofdm_found'));      H2.ofdm_ok  = nsum(g('ofdm_crc_ok'));
            for k = 1:numel(Rc)
                if ~isfield(Rc{k}, 'warn') || ~iscell(Rc{k}.warn), continue; end
                for j = 1:numel(Rc{k}.warn), W{end + 1} = sprintf('H2 dump %d: %s', k, Rc{k}.warn{j}); end %#ok<SAGROW>
            end
        end
    catch err
        stop_po(po);
        E{end + 1} = sprintf('H2: %s', err.message);  fprintf(2, '%s\n', E{end});
    end
end

%% ---------------- H3: OFDM ----------------
if want(T, 'H3')
    fprintf('\n===== H3: %d khung thu FEC, amp %.2f, cat dinh %g dB =====\n', T.frames, T.amp_ofdm, T.clip_db);
    po = [];
    try
        nrep = ceil((T.frames + 10) / 50);
        secs = (T.frames + 8) * PER + T.preroll_s + 5;  idle = 12;
        if T.tx_local
            S3 = struct('fc', P.fc, 'amp', T.amp_ofdm, 'gap_ms', 150, 'preroll_ms', T.preroll_s * 1000, ...
                        'papr_clip_db', T.clip_db, 'repeat', nrep);
            y3 = ofdm_tx_signal(pl, P, S3);
            po = audioplayer(y3, P.fs, 24, devid);  play(po);  pause(0.3);
        else
            tell(T, sprintf(['bật run_tx S.mode=''test'', S.fec=true, S.test_frames=50, S.repeat=%d, ' ...
                             'S.amp=%g, S.papr_clip_db=%g, S.gap_ms=150, S.loop=1'], nrep, T.amp_ofdm, T.clip_db));
            secs = secs + 30;  idle = 30;
        end
        o3 = rx_log('g', 'N', T.frames, 'secs', secs, 'idle', idle, ...
                    'tag', sprintf('%s_H3_amp%03d', T.tag, round(T.amp_ofdm * 100)), rxo{:});
        po = stop_po(po);  tell_stop(T);
        H3 = classify_frames(o3.rows, PER * 1000);
        [H3.peak_dbfs, H3.gain] = adc_peak(o3.files{2});
        H3.cfo_std = NaN;
        if sum(o3.rows(:, 3) == 1) > 2, H3.cfo_std = std(o3.rows(o3.rows(:, 3) == 1, 4)); end
        fprintf('-> %d/%d khung dung (%.0f%%), mat %d, bat nham %d, bit sua TB %.1f max %g, ADC %.1f dBFS\n', ...
                H3.ok, H3.expected, H3.ok_pct, H3.missed, H3.junk, H3.raw_mean, H3.raw_max, H3.peak_dbfs);
        if H3.ok_pct < 90 && ~isnan(H1.tone_dbfs) && H1.tone_dbfs - ndb > 25
            W{end + 1} = 'H3: mat khung du tone con manh -> giam T.rmin ve ~4 lan muc nhieu n (chua >= 10 dB duoi tin hieu), xem tre da duong H2.';
        end
    catch err
        stop_po(po);
        E{end + 1} = sprintf('H3: %s', err.message);  fprintf(2, '%s\n', E{end});
    end
end

%% ---------------- TOM TAT ----------------
el = toc(t_all);
L = {};
L{end + 1} = sprintf('Diem %s  %s  cu ly %g m, sau TX %g m, RX %g m, nuoc %g m, %g C, gan %s', T.tag, ...
                     datestr(now, 'yyyy-mm-dd HH:MM'), T.dist_m, T.depth_tx_m, T.depth_rx_m, T.water_m, T.temp_c, T.mount);
L{end + 1} = sprintf('Muc thu co dinh gain_shift %d, rmin %d (%s); amp tone/probe/ofdm %.2f/%.2f/%.2f; %s', ...
                     T.gain, RMIN, RMIN_SRC, T.amp_tone, T.amp_probe, T.amp_ofdm, ifs(T.tx_local, 'phat tai cho', 'hai noi'));
L{end + 1} = sprintf('%-22s %s', 'Muc tone (H1)', sprintf('%.1f dBFS (dinh %.1f dBFS), coh %.2f', H1.tone_dbfs, H1.peak_dbfs, H1.coh));
L{end + 1} = sprintf('%-22s %s', 'Nhieu (H0)', sprintf('%.1f dBFS trong bang (%.1f LSB rms); lenh n %.1f LSB; bat nham %g', ...
                     ndb, nlsb, H0.noise_lsb_n, H0.junk));
L{end + 1} = sprintf('%-22s %s', 'SNR', sprintf('tone-nhieu %.1f dB (H1-H0); trong bang %.1f dB, tuong quan %.1f dB (H2)', ...
                     H1.tone_dbfs - ndb, H2.snr_inband, H2.snr_corr));
L{end + 1} = sprintf('%-22s %s', 'Chirp (H2)', sprintf('%g chirp dung, che do %s', H2.n_chirp, H2.mode));
L{end + 1} = sprintf('%-22s %s', 'Tre da duong (H2)', sprintf('tau_rms %.2f ms, excess20 %.2f ms (CP %.0f ms%s), Bc50 %.0f Hz', ...
                     H2.tau_rms, H2.excess20, CP_MS, repmat(' -> VUOT CP', 1, H2.excess20 > CP_MS), H2.bc50));
L{end + 1} = sprintf('%-22s %s', 'Bien doi theo t.gian', sprintf('CFO %+.2f Hz, do lech %.2f Hz (H1) / %.2f Hz (H2); rho 4 s %.3f', ...
                     H1.cfo_mean, H1.cfo_std, H2.cfo_std, H2.rho_4s));
L{end + 1} = sprintf('%-22s %s', 'OFDM (H3)', sprintf('%d/%d khung dung (%.0f%%), mat %d, bat nham %d, bit sua TB %.1f; trong probe %g/%g CRC dung', ...
                     H3.ok, H3.expected, H3.ok_pct, H3.missed, H3.junk, H3.raw_mean, H2.ofdm_ok, H2.ofdm_found));
L{end + 1} = sprintf('Thoi gian: %.1f phut', el / 60);

fprintf('\n================ TOM TAT %s ================\n', T.tag);
fprintf('%s\n', L{:});
if ~isempty(W), fprintf('\n---- CANH BAO ----\n');  fprintf('* %s\n', W{:}); end
if ~isempty(E), fprintf(2, '\n---- LOI ----\n');  fprintf(2, '* %s\n', E{:}); end

f = fullfile(T.dir, [T.tag '_summary.txt']);
fid = fopen(f, 'w');
if fid > 0
    fprintf(fid, '%s\n', L{:});
    fprintf(fid, '\nCANH BAO\n');  fprintf(fid, '* %s\n', W{:});
    fprintf(fid, '\nLOI\n');       fprintf(fid, '* %s\n', E{:});
    fprintf(fid, '\nFILE\n%s\n', H0.file);  fprintf(fid, '%s\n', H2.files{:});
    fclose(fid);
    fprintf('\nDa luu %s\n', f);
end

hdr = ['time,tag,dist_m,depth_tx_m,depth_rx_m,water_m,temp_c,mount,gain,rmin,amp_tone,amp_probe,amp_ofdm,' ...
       'noise_dbfs,noise_lsb,h0_junk,tone_dbfs,tone_peak_dbfs,cfo_mean_hz,cfo_std_hz,coh,snr_tone_db,' ...
       'snr_inband_db,snr_corr_db,n_chirp,chirp_mode,tau_rms_ms,excess20_ms,bc50_hz,rho_4s,' ...
       'ofdm_ok,ofdm_expected,ofdm_pct,ofdm_missed,ofdm_junk,ofdm_raw_mean,elapsed_min,n_err,note'];
val = {datestr(now, 'yyyy-mm-dd HH:MM:SS'), q(T.tag), T.dist_m, T.depth_tx_m, T.depth_rx_m, T.water_m, T.temp_c, ...
       q(T.mount), T.gain, RMIN, T.amp_tone, T.amp_probe, T.amp_ofdm, ndb, nlsb, H0.junk, H1.tone_dbfs, ...
       H1.peak_dbfs, H1.cfo_mean, H1.cfo_std, H1.coh, H1.tone_dbfs - ndb, H2.snr_inband, H2.snr_corr, ...
       H2.n_chirp, q(H2.mode), H2.tau_rms, H2.excess20, H2.bc50, H2.rho_4s, H3.ok, H3.expected, H3.ok_pct, ...
       H3.missed, H3.junk, H3.raw_mean, el / 60, numel(E), q(strjoin([{T.note}, E], ' | '))};
fcsv = fullfile(T.dir, 'ho_points.csv');
newf = ~exist(fcsv, 'file');
fid = fopen(fcsv, 'a');
if fid > 0
    if newf, fprintf(fid, '%s\n', hdr); end
    c = cellfun(@cellstr_num, val, 'UniformOutput', false);
    fprintf(fid, '%s\n', strjoin(c, ','));
    fclose(fid);
    fprintf('Da them 1 dong vao %s\n', fcsv);
end
fprintf('Tong thoi gian diem do: %.1f phut\n', el / 60);

%% ======================================================================
function y = want(T, step)
y = any(strcmpi(T.steps, step));
end

function tell(T, msg)
% kieu B (hai noi): nhac ben phat roi cho Enter
if T.tx_local, return; end
fprintf('\n>>> BÁO BÊN PHÁT: %s\n', msg);
input('    Enter khi ben phat da lam xong... ', 's');
end

function tell_stop(T)
if T.tx_local, return; end
fprintf('\n>>> BÁO BÊN PHÁT: dừng\n');
end

function po = stop_po(po)
if ~isempty(po)
    try, stop(po); catch, end
    pause(0.5);
end
po = [];
end

function s = ifs(c, a, b)
if c, s = a; else, s = b; end
end

function s = q(x)
s = ['"' strrep(char(x), '"', '''') '"'];
end

function s = cellstr_num(v)
if ischar(v), s = v; elseif isempty(v) || isnan(v), s = 'NaN'; else, s = sprintf('%.4g', v); end
end

function m = nmean(x)
x = x(~isnan(x));  if isempty(x), m = NaN; else, m = mean(x); end
end

function m = nmedian(x)
x = x(~isnan(x));  if isempty(x), m = NaN; else, m = median(x); end
end

function m = nmax(x)
x = x(~isnan(x));  if isempty(x), m = NaN; else, m = max(x); end
end

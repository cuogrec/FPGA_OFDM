%% ======================================================================
%  test_ho.m -- KICH BAN DO NGOAI HO, NHIEU DIEM MOT LAN CHAY (TEST_HO.md muc 5.2; hồ lần 2: docs/CLAUDE_TASK_0912.md)
%  Moi diem do:
%    metadata   : hoi qua input() (Enter = giu gia tri diem truoc): tag, khoang cach, do sau TX/RX, nhiet do,
%                 co/khong ampli, A phat, gain_shift, rmin ('auto' hoac so), ghi chu
%    chuan bi   : AGC tat, test bat, ltf 0, gain_shift; moi lan +/- deu dat lai rmin ngay sau
%    H0  nhieu  : khong phat; lenh n (muc nhieu -- n TU DAT rmin = 8 x nhieu nen sau do dat lai rmin),
%                 kiem g im lang (rmin auto: 800 -> x1,5 den khi 0 dong F, toi da 4 lan tang), dump 4 goi im lang
%    H1  tone   : tone 33 kHz trong T.tone_s + 10 s; lenh m -> muc, CFO, coh
%    H2  probe  : vong tham do 4 s (make_probe) phat lien tuc; T.ndump lan dump T.npkt goi -> lake_channel
%    H3  OFDM   : moi che do trong T.h3_modes (mac dinh {'rep2','fec'}): dat loai khung tren board (gui e, doc lai s
%                 den khi fec 2 / fec 1), phat T.frames khung thu, dem phat hien / dung / BER kenh / bit xoa (REP2)
%  Cuoi moi diem: <T.dir>/<tag>_summary.txt, them 1 dong / che do vao <T.dir>/ho_points.csv (cot mode).
%  Cuoi buoi: bang tom tat moi diem x che do (in man hinh + <T.dir>/h3_summary.csv; bang kenh cua lake_channel van
%  vao data/lake_summary.csv nhu cu).
%  Moi buoc trong try/catch: loi o mot buoc duoc ghi vao tom tat, cac buoc sau van chay.
%
%  Truoc khi chay: DONG TERA TERM. Board: bitstream rev 3 + app rev 3.9 (REP2; lenh D can rev >= 3.8).
%  Che do mem (T.soft, nhanh soft): bitstream rev 5 + app rev 4.0; script dat soft tren board bang lenh S (doc lai s).
%  App cu / bitstream rev 4 -> canh bao, chay cung. Che do ghi vao tom tat, ho_points.csv (cot soft) va h3_summary.csv
%  (cot soft, dec_avg_ms, dec_max_ms = thoi gian giai ma tren A53 tu dong dung g).
%  T.tx_local = false (hai noi): truoc moi buoc script in "BAO BEN PHAT: ..." va cho Enter.
%  T.dry_run = true: KHONG can board / am thanh -- in trinh tu lenh UART + tham so phat (board gia lap trong file nay),
%  tra loi metadata lay tu T.dry_points, ket qua ghi vao thu muc tam.
%  Ham phu dung chung: board_status, find_device, adc_peak, classify_frames, lake_channel, lake_collect.
%  ======================================================================
clear; clc;

%% ---------------- THIET LAP ----------------
T.port = 'COM6';  T.device = 'Scarlett';
T.dir = fullfile('data', ['ho_' datestr(now, 'yyyymmdd')]);
T.tx_local = true;       % true: laptop này phát qua Focusrite; false: hiện lời nhắc cho bên phát, chờ Enter
T.steps = {'H0', 'H1', 'H2', 'H3'};
T.h3_modes = {'rep2', 'fec'};    % H3 chạy lần lượt: 'rep2' (S.fec = 'rep2', board fec 2), 'fec' (S.fec = true, fec 1)
T.soft = true;                   % app rev 4.0 + bitstream rev 5: true = quyết định mềm, false = cứng, [] = không đổi
T.npoints = Inf;                 % số điểm đo; Inf = hỏi "điểm tiếp?" sau mỗi điểm
% giá trị mặc định cho điểm đầu (các điểm sau mặc định = điểm trước)
T.tag = 'ho_P1';  T.dist_m = 2;  T.depth_tx_m = NaN;  T.depth_rx_m = NaN;  T.temp_c = NaN;
T.water_m = NaN;  T.mount = 'coc';  T.note = '';
T.gain = 4;                      % gain_shift, AGC tắt
T.rmin = 'auto';                 % 'auto': kiểm g im lặng tại chỗ (bắt buộc) | số cố định, ví dụ 1000
T.rmin_start = 800;  T.rmin_step = 1.5;  T.rmin_tries = 4;   % auto: 800, 1200, 1800, ... (tối đa 4 lần tăng)
T.silent_s = 30;                 % thời gian mỗi lần g im lặng (s)
T.amp_used = false;              % có ampli phát?
T.amp_noamp = 0.9;  T.clip_db = 7;   % không ampli: A 0,9, cắt đỉnh 7 dB (S.papr_clip_db / S.rep2_clip_db)
T.amp_withamp = 0.3;                 % có ampli: A 0,3, KHÔNG cắt đỉnh (đo 09/12: ampli + A 0,7-0,9 + cắt -> méo, BER 21 %)
T.tone_s = 30;  T.npkt = 16;  T.ndump = 2;  T.use_xsct = false;
T.frames = 150;                  % khung thử mỗi chế độ H3
T.preroll_s = 2.0;               % im lặng đầu file phát H3
T.dry_run = false;               % true: chạy khô (không board / âm thanh)
T.dry_points = struct('tag', {'dry_P1', 'dry_P2'}, 'dist_m', {2, 10}, 'amp_used', {false, false}, 'gain', {4, 5});
T.dry_junk = [3 1 0, 2 2 2 2 2]; % chạy khô: số dòng F các lần g im lặng (điểm 1: x1,5 hai lần; điểm 2: hết 5 mức -> hỏi)

%% ---------------- CHUAN BI CHUNG ----------------
P   = ofdm_params();
T.fs = P.fs;
PER = (P.N + P.CP) * P.frame_syms / P.fsb + 0.150;     % chu ky khung H3 (khoang nghi 150 ms)
CP_MS = 1000 * P.CP / P.fsb;                           % 4 ms
NBITS = 1792;                                          % bit kenh / khung
here = fileparts(mfilename('fullpath'));
if T.dry_run
    T.dir = fullfile(tempdir, 'test_ho_dry');  T.npoints = numel(T.dry_points);  T.tx_local = true;
    if exist(T.dir, 'dir'), rmdir(T.dir, 's'); end
end
if isempty(regexp(T.dir, '^([A-Za-z]:|[\\/])', 'once')), T.dir = fullfile(here, T.dir); end
guard_datadir(T.dir);                                  % board / audioplayer gia -> T.dir phai la thu muc tam
if ~exist(T.dir, 'dir'), mkdir(T.dir); end
LSB_FS = @(g) 4096 * 2.^g * 0.5;                       % |bb| (LSB) ung voi 0 dBFS ADC (FIR_GAIN 0,5)
B = board_init(T);                                     % board that hoac gia lap (T.dry_run)
devid = [];  metaf = fullfile(here, 'probe_meta.mat');  yp = [];  PL = struct();
try
    % vong tham do: probe.wav + probe_meta.mat trong matlab/ (lake_channel doc meta nay); clip Inf nhu run_tx 'probe'
    [yp, pmeta] = make_probe(P, struct('amp', 0.9, 'clip_db', Inf, 'verbose', false, 'save', ~T.dry_run));
    PL.rep2 = ofdm_rep2_payloads('test', 50, P);
    PL.fec  = ofdm_fec_payloads('test', 50, P);
    if T.tx_local && ~T.dry_run, devid = find_device(T.device); end
catch err
    fprintf(2, 'Chuan bi tin hieu / thiet bi phat: %s\n', err.message);
end
M = struct('tag', T.tag, 'dist_m', T.dist_m, 'depth_tx_m', T.depth_tx_m, 'depth_rx_m', T.depth_rx_m, ...
           'temp_c', T.temp_c, 'water_m', T.water_m, 'mount', T.mount, 'amp_used', T.amp_used, ...
           'amp', ifs(T.amp_used, T.amp_withamp, T.amp_noamp), 'gain', T.gain, 'rmin', T.rmin, 'note', T.note);
SUM = struct('tag', {}, 'dist_m', {}, 'mode', {}, 'detected', {}, 'ok', {}, 'chber', {}, 'erased', {}, ...
             'rmin', {}, 'silent_F', {}, 'amp', {}, 'amp_used', {}, 'gain', {}, 'soft', {}, 'dec_avg', {}, 'dec_max', {});
t_sess = tic;

%% ================= VONG CAC DIEM DO =================
ip = 0;
while ip < T.npoints
ip = ip + 1;
M = ask_meta(T, M, ip);
if isempty(M), break; end
t_all = tic;
note = strtrim(sprintf('%s mount=%s amp=%g%s', M.note, M.mount, M.amp, repmat(' ampli', 1, M.amp_used)));
B.rxo = {'dist_m', M.dist_m, 'depth_m', M.depth_rx_m, 'note', note};
lko  = struct('dist_m', M.dist_m, 'depth_tx_m', M.depth_tx_m, 'depth_rx_m', M.depth_rx_m, ...
              'water_m', M.water_m, 'temp_c', M.temp_c);
% lake_channel: board gia / chay kho -> bang kenh vao T.dir (khong vao data/lake_summary.csv)
if guard_datadir() || T.dry_run, lko.summary_csv = fullfile(T.dir, 'lake_summary.csv'); end
CLIP = ifs(M.amp_used, Inf, T.clip_db);                % cat dinh ca hai che do (Inf = tat)
E = {};  W = {};
RMIN_AUTO = ischar(M.rmin) && strcmpi(M.rmin, 'auto');
if RMIN_AUTO, RMIN = T.rmin_start; else, RMIN = M.rmin; end
RMIN_SRC = ifs(RMIN_AUTO, 'auto: chua kiem', 'co dinh');
SIL = struct('F', NaN, 'hist', zeros(0, 2), 'choice', '');   % kiem g im lang: so dong F cuoi, lich su [rmin nF], lua chon
SKIP = false;                                          % 's' khi hoi rmin -> bo cac buoc con lai cua diem
H0 = struct('noise_lsb_n', NaN, 'noise_dbfs_n', NaN, 'noise_dbfs', NaN, 'noise_lsb', NaN, 'file', '');
H1 = struct('n', 0, 'tone_dbfs', NaN, 'peak_dbfs', NaN, 'cfo_mean', NaN, 'cfo_std', NaN, 'coh', NaN, 'clip', false);
H2 = struct('R', {{}}, 'files', {{}}, 'snr_inband', NaN, 'snr_corr', NaN, 'tone_dbfs', NaN, 'n_chirp', NaN, ...
            'mode', '', 'tau_rms', NaN, 'excess20', NaN, 'bc50', NaN, 'rho_4s', NaN, 'cfo_std', NaN, ...
            'peak_dbfs', NaN, 'ofdm_found', NaN, 'ofdm_ok', NaN);
H3 = struct();

try
    [B, st] = bstatus(B);
    if isnan(st.agc), error('App tren board chua co tu dong muc: nap app rev 3.9.'); end
    if ~isnan(st.ltf) && st.ltf ~= 0, B = bcmd(B, 'f', 'value', 0); end
    B = bensure(B, 'test', 'k', 1);
    [B, W] = bsoft(B, T.soft, W);                      % rev 4.0: che do mem (lenh S)
    B = blevel(B, M.gain, RMIN);                       % AGC tat, gain bang +/-, rmin dat lai SAU +/-
catch err
    E{end + 1} = sprintf('Chuan bi board: %s', err.message);  fprintf(2, '%s\n', E{end});
end
if ~T.dry_run
    input(sprintf('Diem %s (%g m): dau do da co dinh, nuoc yen. Enter de bat dau... ', M.tag, M.dist_m), 's');
end

%% ---------------- H0: nhieu + kiem g im lang ----------------
if want(T, 'H0')
    fprintf('\n===== H0: nhieu (khong phat gi) =====\n');
    try
        tell(T, 'KHÔNG phát gì (im lặng) cho đến khi được báo tiếp');
        [B, on] = bcmd(B, 'n');                       % n TU DAT rmin = 8 x nhieu -> dat lai rmin ngay sau (kiem im lang)
        tk = regexp(strjoin(on.lines, ' '), 'rms ([\d.]+) LSB', 'tokens', 'once');
        if ~isempty(tk)
            H0.noise_lsb_n  = str2double(tk{1});
            H0.noise_dbfs_n = 20 * log10(max(H0.noise_lsb_n, 0.1) / LSB_FS(M.gain));
        end
    catch err
        E{end + 1} = sprintf('H0 lenh n: %s', err.message);  fprintf(2, '%s\n', E{end});
    end
end
% kiem g im lang: BAT BUOC khi rmin auto (moi diem, sau khi dat gain); rmin co dinh: mot lan g im lang de dem
try
    if ~want(T, 'H0'), tell(T, 'KHÔNG phát gì (im lặng) cho đến khi được báo tiếp'); end
    [B, RMIN, SIL] = silent_check(T, B, M.tag, RMIN, RMIN_AUTO);
    RMIN_SRC = ifs(RMIN_AUTO, sprintf('auto: g im lang %s', hist_str(SIL.hist)), ...
                   sprintf('co dinh, g im lang %d dong F', SIL.F));
    if RMIN_AUTO && SIL.F > 0                         % het 5 muc van con dong F -> hoi
        [B, RMIN, SIL] = silent_ask(T, B, RMIN, SIL);
        RMIN_SRC = sprintf('%s; %s', RMIN_SRC, SIL.choice);
        if strcmp(SIL.choice, 'bo qua diem'), SKIP = true; end
    end
    fprintf('rmin = %d (%s)\n', RMIN, RMIN_SRC);
    if SIL.F > 0
        W{end + 1} = sprintf('g im lang van bat nham %d dong F o rmin %d (%s) -> kiem nguon nhieu.', SIL.F, RMIN, SIL.choice);
    end
catch err
    E{end + 1} = sprintf('Kiem g im lang: %s', err.message);  fprintf(2, '%s\n', E{end});
end
TP = T;  if SKIP, TP.steps = {};  W{end + 1} = 'Bo qua diem (g im lang van bat nham) -> khong chay H0 dump / H1 / H2 / H3.'; end
if want(TP, 'H0')
    try
        [B, od] = bcmd(B, 'd', 'npkt', 4, 'analyze', false, 'tag', [M.tag '_H0_nhieu']);
        if ~T.dry_run
            H0.file = od.files{1};
            lo = lko;  lo.meta = metaf;  lo.gain = od.status.gain_shift;  lo.tag = [M.tag '_H0'];
            lo.note = [note ' H0_nhieu'];  lo.summary_csv = '';  lo.plot = false;   % khong vao lake_summary
            R0 = lake_channel(H0.file, lo);
            H0.noise_dbfs = R0.noise_dbfs;  H0.noise_lsb = R0.noise_lsb_rms;
        end
        fprintf('-> nhieu (lenh n) %.1f LSB rms = %.1f dBFS; dump: trong bang %.1f dBFS (%.1f LSB rms)\n', ...
                H0.noise_lsb_n, H0.noise_dbfs_n, H0.noise_dbfs, H0.noise_lsb);
    catch err
        E{end + 1} = sprintf('H0 dump: %s', err.message);  fprintf(2, '%s\n', E{end});
    end
end
nlsb = H0.noise_lsb;  if isnan(nlsb), nlsb = H0.noise_lsb_n; end
ndb  = H0.noise_dbfs; if isnan(ndb), ndb = H0.noise_dbfs_n; end

%% ---------------- H1: tone ----------------
if want(TP, 'H1')
    fprintf('\n===== H1: tone 33 kHz, A %.2f, %d s =====\n', M.amp, T.tone_s);
    po = [];
    try
        yt = [];
        if T.tx_local && ~T.dry_run
            yt = ofdm_tone(P, struct('mode', 'tone', 'tone_s', T.tone_s + 10, 'amp', M.amp, 'fc', P.fc));
        end
        po = tx_start(T, devid, yt, sprintf('tone 33 kHz, A %.2f, %d s', M.amp, T.tone_s + 10), ...
                      sprintf('bật run_tx S.mode=''tone'', S.amp=%g, S.tone_s=%d', M.amp, T.tone_s + 30));
        if ~isempty(po), pause(2.0); end
        [B, om] = bcmd(B, 'm', 'secs', T.tone_s, 'analyze', false, 'tag', [M.tag '_H1_tone']);
        po = stop_po(po);  tell_stop(T);
        rows = om.rows;  H1.n = size(rows, 1);
        if H1.n >= 3
            g = om.status.gain_shift;
            H1.tone_dbfs = median(rows(:, 3));
            H1.cfo_mean  = mean(rows(:, 2) - P.fc);  H1.cfo_std = std(rows(:, 2) - P.fc);
            H1.coh       = median(rows(:, 6));
            H1.peak_dbfs = 20 * log10(max(rows(:, 5)) / LSB_FS(g));
            H1.clip      = max(rows(:, 5)) >= 32000;
            fprintf('-> tone %.1f dBFS (dinh %.1f dBFS), CFO %+.2f Hz (do lech %.2f), coh %.2f, %d khoi\n', ...
                    H1.tone_dbfs, H1.peak_dbfs, H1.cfo_mean, H1.cfo_std, H1.coh, H1.n);
            if H1.peak_dbfs > -6 || H1.clip
                W{end + 1} = sprintf('H1: dinh ADC %.1f dBFS > -6 dBFS%s -> giam A hoac gain_shift (nho dat lai rmin).', ...
                                     H1.peak_dbfs, repmat(' (BAO HOA bang goc)', 1, H1.clip));
            end
            if H1.coh < 0.5
                W{end + 1} = sprintf('H1: coh %.2f thap -> tone yeu hoac kenh bien doi nhanh (xem H2).', H1.coh);
            end
        elseif ~T.dry_run
            W{end + 1} = 'H1: khong nhan duoc dong M nao (tone khong toi? dung cong / kenh L-R?).';
        end
    catch err
        stop_po(po);
        E{end + 1} = sprintf('H1: %s', err.message);  fprintf(2, '%s\n', E{end});
    end
end

%% ---------------- H2: probe ----------------
if want(TP, 'H2')
    fprintf('\n===== H2: vong tham do, A %.2f, %d x dump %d goi (%s) =====\n', M.amp, T.ndump, T.npkt, ...
            ifs(T.use_xsct, 'XSCT', 'UART'));
    po = [];
    try
        % noi nhieu vong thanh MOT buffer (khong ho), du dai cho ca T.ndump lan dump:
        % moi lan ~ chup 0,512*npkt s + truyen (UART ~4,5 s/goi, XSCT ~25 s) + 8 s du phong
        t_dump = 0.512 * T.npkt + ifs(T.use_xsct, 25, 4.5 * T.npkt) + 8;
        ncyc = ceil((T.ndump * t_dump + 10) / (max(numel(yp), 1) / P.fs));
        y2 = [];  if T.tx_local && ~T.dry_run, y2 = repmat(yp(:) * M.amp / 0.9, ncyc, 1); end
        po = tx_start(T, devid, y2, sprintf('vong tham do x%d, A %.2f, khong cat dinh', ncyc, M.amp), ...
                      sprintf('bật run_tx S.mode=''probe'', S.amp=%g, S.loop=Inf', M.amp));
        if ~isempty(po), pause(1.5); end
        gains = [];
        for k = 1:T.ndump
            try
                if ~isempty(po) && ~isplaying(po), play(po); pause(1.0); end    % buffer het som -> phat lai
                [B, od] = bcmd(B, 'd', 'npkt', T.npkt, 'xsct', T.use_xsct, 'analyze', false, ...
                               'tag', sprintf('%s_H2_%d', M.tag, k));
                if ~T.dry_run, H2.files{end + 1} = od.files{1};  gains(end + 1) = od.status.gain_shift; end %#ok<SAGROW>
            catch err
                E{end + 1} = sprintf('H2 dump %d: %s', k, err.message);  fprintf(2, '%s\n', E{end});
            end
        end
        po = stop_po(po);  tell_stop(T);
        for k = 1:numel(H2.files)
            try
                lo = lko;  lo.meta = metaf;  lo.gain = gains(k);  lo.tag = M.tag;
                lo.note = sprintf('%s H2_%d', note, k);
                H2.R{end + 1} = lake_channel(H2.files{k}, lo);
            catch err
                E{end + 1} = sprintf('H2 lake_channel %d: %s', k, err.message);  fprintf(2, '%s\n', E{end});
            end
        end
        if ~isempty(H2.R)
            % gom bang cell (lake_collect), KHONG ghep [H2.R{:}] (dump co / khong co khung OFDM tra bo truong khac nhau)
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

%% ---------------- H3: OFDM, moi che do ----------------
if want(TP, 'H3')
    for im = 1:numel(T.h3_modes)
        md = lower(T.h3_modes{im});
        assert(any(strcmp(md, {'rep2', 'fec'})), 'T.h3_modes: ''rep2'' | ''fec''');
        fecv = ifs(strcmp(md, 'rep2'), 2, 1);
        r3 = h3_empty(T, PER);
        fprintf('\n===== H3 %s: %d khung thu, A %.2f, cat dinh %s =====\n', upper(md), T.frames, M.amp, clip_str(CLIP));
        po = [];
        try
            B = bensure(B, 'fec', 'e', fecv);           % gui e, doc lai s den khi fec 2 (REP2) / fec 1 (FEC)
            nrep = ceil((T.frames + 10) / 50);
            secs = (T.frames + 8) * PER + T.preroll_s + 5;  idle = 12;
            % run_tx: rep2 -> S.fec = 'rep2' + S.rep2_clip_db; fec -> S.fec = true + S.papr_clip_db
            S3 = struct('fc', P.fc, 'amp', M.amp, 'gap_ms', 150, 'preroll_ms', T.preroll_s * 1000, ...
                        'papr_clip_db', CLIP, 'repeat', nrep);
            if strcmp(md, 'rep2')
                txs = sprintf('S.fec=''rep2'', S.rep2_clip_db=%s', clip_arg(CLIP));
            else
                txs = sprintf('S.fec=true, S.papr_clip_db=%s', clip_arg(CLIP));
            end
            y3 = [];  if T.tx_local && ~T.dry_run, y3 = ofdm_tx_signal(PL.(md), P, S3); end
            po = tx_start(T, devid, y3, sprintf('%s: %s, S.amp=%.2f, 50 khung x %d, gap 150 ms', upper(md), txs, M.amp, nrep), ...
                          sprintf('bật run_tx S.mode=''test'', %s, S.test_frames=50, S.repeat=%d, S.amp=%g, S.gap_ms=150, S.loop=1', ...
                                  txs, nrep, M.amp));
            if ~T.tx_local, secs = secs + 30;  idle = 30; end
            if ~isempty(po), pause(0.3); end
            B.sim_mode = md;
            [B, o3] = bcmd(B, 'g', 'N', T.frames, 'secs', secs, 'idle', idle, ...
                           'tag', sprintf('%s_H3_%s_amp%03d', M.tag, md, round(M.amp * 100)));
            po = stop_po(po);  tell_stop(T);
            r3 = h3_result(o3, T, PER, NBITS, md);
            if ~T.dry_run, [r3.peak_dbfs, r3.gain] = adc_peak(o3.files{2}); end
            fprintf('-> %s %s: phat hien %d/%d, dung %d/%d, BER kenh %.2e%s, bat nham %d, ADC %.1f dBFS%s\n', upper(md), ...
                    soft_str(r3.soft), r3.detected, T.frames, r3.ok, T.frames, r3.chber, ...
                    ifs(strcmp(md, 'rep2'), sprintf(', %s TB %.0f/896', ifs(r3.soft == 1, 'xoa mem', 'xoa'), r3.erased), ''), ...
                    r3.junk, r3.peak_dbfs, ifs(isnan(r3.dec_max), '', sprintf(', giai ma TB %.1f / max %.1f ms', r3.dec_avg, r3.dec_max)));
        catch err
            stop_po(po);
            E{end + 1} = sprintf('H3 %s: %s', md, err.message);  fprintf(2, '%s\n', E{end});
        end
        H3.(md) = r3;
        SUM(end + 1) = struct('tag', M.tag, 'dist_m', M.dist_m, 'mode', md, 'detected', r3.detected, 'ok', r3.ok, ...
                              'chber', r3.chber, 'erased', r3.erased, 'rmin', RMIN, 'silent_F', SIL.F, ...
                              'amp', M.amp, 'amp_used', M.amp_used, 'gain', M.gain, 'soft', r3.soft, ...
                              'dec_avg', r3.dec_avg, 'dec_max', r3.dec_max); %#ok<SAGROW>
    end
end

%% ---------------- TOM TAT DIEM ----------------
el = toc(t_all);
L = {};
L{end + 1} = sprintf('Diem %s  %s  cu ly %g m, sau TX %g m, RX %g m, nuoc %g m, %g C, gan %s', M.tag, ...
                     datestr(now, 'yyyy-mm-dd HH:MM'), M.dist_m, M.depth_tx_m, M.depth_rx_m, M.water_m, M.temp_c, M.mount);
L{end + 1} = sprintf('Phat: A %.2f, %s, cat dinh %s; %s', M.amp, ifs(M.amp_used, 'CO ampli', 'khong ampli'), ...
                     clip_str(CLIP), ifs(T.tx_local, 'phat tai cho', 'hai noi'));
L{end + 1} = sprintf('Muc thu co dinh gain_shift %d, rmin %d (%s); g im lang %g dong F%s', M.gain, RMIN, RMIN_SRC, SIL.F, ...
                     repmat(' -- DIEM BO QUA', 1, SKIP));
L{end + 1} = sprintf('%-22s %s', 'Muc tone (H1)', sprintf('%.1f dBFS (dinh %.1f dBFS), coh %.2f', H1.tone_dbfs, H1.peak_dbfs, H1.coh));
L{end + 1} = sprintf('%-22s %s', 'Nhieu (H0)', sprintf('%.1f dBFS trong bang (%.1f LSB rms); lenh n %.1f LSB', ...
                     ndb, nlsb, H0.noise_lsb_n));
L{end + 1} = sprintf('%-22s %s', 'SNR', sprintf('tone-nhieu %.1f dB (H1-H0); trong bang %.1f dB, tuong quan %.1f dB (H2)', ...
                     H1.tone_dbfs - ndb, H2.snr_inband, H2.snr_corr));
L{end + 1} = sprintf('%-22s %s', 'Chirp (H2)', sprintf('%g chirp dung, che do %s', H2.n_chirp, H2.mode));
L{end + 1} = sprintf('%-22s %s', 'Tre da duong (H2)', sprintf('tau_rms %.2f ms, excess20 %.2f ms (CP %.0f ms%s), Bc50 %.0f Hz', ...
                     H2.tau_rms, H2.excess20, CP_MS, repmat(' -> VUOT CP', 1, H2.excess20 > CP_MS), H2.bc50));
L{end + 1} = sprintf('%-22s %s', 'Bien doi theo t.gian', sprintf('CFO %+.2f Hz, do lech %.2f Hz (H1) / %.2f Hz (H2); rho 4 s %.3f', ...
                     H1.cfo_mean, H1.cfo_std, H2.cfo_std, H2.rho_4s));
fm = fieldnames(H3);
for k = 1:numel(fm)
    r3 = H3.(fm{k});
    L{end + 1} = sprintf('%-22s %s', sprintf('OFDM H3 %s %s', upper(fm{k}), soft_str(r3.soft)), sprintf(['phat hien %d/%d, dung %d/%d, BER kenh %.2e%s, ' ...
                         'bat nham %d%s'], r3.detected, T.frames, r3.ok, T.frames, r3.chber, ...
                         ifs(strcmp(fm{k}, 'rep2'), sprintf(', %s TB %.0f/896', ifs(r3.soft == 1, 'xoa mem', 'xoa'), r3.erased), ''), r3.junk, ...
                         ifs(isnan(r3.dec_max), '', sprintf(', giai ma max %.1f ms', r3.dec_max)))); %#ok<SAGROW>
end
L{end + 1} = sprintf('Thoi gian: %.1f phut', el / 60);

fprintf('\n================ TOM TAT %s ================\n', M.tag);
fprintf('%s\n', L{:});
if ~isempty(W), fprintf('\n---- CANH BAO ----\n');  fprintf('* %s\n', W{:}); end
if ~isempty(E), fprintf(2, '\n---- LOI ----\n');  fprintf(2, '* %s\n', E{:}); end

f = fullfile(T.dir, [M.tag '_summary.txt']);
fid = fopen(f, 'w');
if fid > 0
    fprintf(fid, '%s\n', L{:});
    fprintf(fid, '\nCANH BAO\n');  fprintf(fid, '* %s\n', W{:});
    fprintf(fid, '\nLOI\n');       fprintf(fid, '* %s\n', E{:});
    fprintf(fid, '\nFILE\n%s\n', H0.file);  fprintf(fid, '%s\n', H2.files{:});
    fclose(fid);
    fprintf('\nDa luu %s\n', f);
end

% ho_points.csv: 1 dong / che do H3 (cot mode); khong chay H3 -> 1 dong mode ''
hdr = ['time,tag,mode,soft,dist_m,depth_tx_m,depth_rx_m,water_m,temp_c,mount,amp,amp_used,clip_db,gain,rmin,rmin_src,silent_F,' ...
       'noise_dbfs,noise_lsb,tone_dbfs,tone_peak_dbfs,cfo_mean_hz,cfo_std_hz,coh,snr_tone_db,' ...
       'snr_inband_db,snr_corr_db,n_chirp,chirp_mode,tau_rms_ms,excess20_ms,bc50_hz,rho_4s,' ...
       'ofdm_frames,ofdm_detected,ofdm_ok,ofdm_chber,ofdm_erased_mean,ofdm_missed,ofdm_junk,ofdm_peak_dbfs,elapsed_min,n_err,note'];
if isempty(fm), modes = {''}; else, modes = fm.'; end
fcsv = fullfile(T.dir, 'ho_points.csv');
if exist(fcsv, 'file')
    fid = fopen(fcsv, 'r');  h0 = fgetl(fid);  fclose(fid);
    if ~strcmp(h0, hdr)                                % file cu (truoc 09/12) khac cot -> khong ghi lan
        fcsv = fullfile(T.dir, 'ho_points_v2.csv');
        W{end + 1} = 'ho_points.csv co cot cu -> ghi vao ho_points_v2.csv';
    end
end
newf = ~exist(fcsv, 'file');
fid = fopen(fcsv, 'a');
if fid > 0
    if newf, fprintf(fid, '%s\n', hdr); end
    for k = 1:numel(modes)
        if isempty(modes{k}), r3 = h3_empty(T, PER); else, r3 = H3.(modes{k}); end
        val = {datestr(now, 'yyyy-mm-dd HH:MM:SS'), q(M.tag), q(modes{k}), r3.soft, M.dist_m, M.depth_tx_m, M.depth_rx_m, ...
               M.water_m, M.temp_c, q(M.mount), M.amp, double(M.amp_used), CLIP, M.gain, RMIN, q(RMIN_SRC), SIL.F, ...
               ndb, nlsb, H1.tone_dbfs, H1.peak_dbfs, H1.cfo_mean, H1.cfo_std, H1.coh, H1.tone_dbfs - ndb, ...
               H2.snr_inband, H2.snr_corr, H2.n_chirp, q(H2.mode), H2.tau_rms, H2.excess20, H2.bc50, H2.rho_4s, ...
               T.frames, r3.detected, r3.ok, r3.chber, r3.erased, r3.missed, r3.junk, r3.peak_dbfs, el / 60, numel(E), ...
               q(strjoin([{M.note}, E], ' | '))};
        c = cellfun(@cellstr_num, val, 'UniformOutput', false);
        fprintf(fid, '%s\n', strjoin(c, ','));
    end
    fclose(fid);
    fprintf('Da them %d dong vao %s\n', numel(modes), fcsv);
end
fprintf('Thoi gian diem do: %.1f phut\n', el / 60);
if isinf(T.npoints) && ~T.dry_run
    a = input('Diem tiep? (Enter = co, q = dung) ', 's');
    if strncmpi(strtrim(a), 'q', 1), break; end
end
end   % while diem do

%% ================= TOM TAT BUOI DO =================
if ~isempty(SUM)
    fprintf('\n================ H3: DIEM x CHE DO (%d khung / luot) ================\n', T.frames);
    fprintf('%-14s %7s %-5s %-4s %9s %9s %10s %8s %6s %6s %5s %6s %8s\n', 'diem', 'cu ly', 'mode', 'soft', 'phat hien', 'dung', ...
            'BER kenh', 'xoa TB', 'rmin', 'F im', 'A', 'ampli', 'giai max');
    for k = 1:numel(SUM)
        s = SUM(k);
        fprintf('%-14s %6gm %-5s %-4s %5d/%-3d %5d/%-3d %10.2e %8s %6d %6g %5.2f %6s %8s\n', s.tag, s.dist_m, upper(s.mode), ...
                cellstr_num(s.soft), s.detected, T.frames, s.ok, T.frames, s.chber, ...
                ifs(strcmp(s.mode, 'rep2'), sprintf('%.0f', s.erased), '-'), s.rmin, s.silent_F, s.amp, ifs(s.amp_used, 'co', 'khong'), ...
                ifs(isnan(s.dec_max), '-', sprintf('%.1f ms', s.dec_max)));
    end
    hs = 'time,tag,dist_m,mode,frames,detected,ok,chber,erased_mean,rmin,silent_F,amp,amp_used,gain,soft,dec_avg_ms,dec_max_ms';
    fs = fullfile(T.dir, 'h3_summary.csv');
    if exist(fs, 'file')                               % file cu (truoc rev 4.0) khac cot -> khong ghi lan
        fid = fopen(fs, 'r');  h0 = fgetl(fid);  fclose(fid);
        if ~strcmp(h0, hs), fs = fullfile(T.dir, 'h3_summary_v2.csv'); end
    end
    newf = ~exist(fs, 'file');
    fid = fopen(fs, 'a');
    if fid > 0
        if newf, fprintf(fid, '%s\n', hs); end
        for k = 1:numel(SUM)
            s = SUM(k);
            fprintf(fid, '%s,"%s",%g,%s,%d,%d,%d,%.4g,%s,%d,%g,%g,%d,%d,%s,%s,%s\n', datestr(now, 'yyyy-mm-dd HH:MM:SS'), s.tag, ...
                    s.dist_m, s.mode, T.frames, s.detected, s.ok, s.chber, cellstr_num(s.erased), s.rmin, s.silent_F, ...
                    s.amp, s.amp_used, s.gain, cellstr_num(s.soft), cellstr_num(s.dec_avg), cellstr_num(s.dec_max));
        end
        fclose(fid);
        fprintf('Da them %d dong vao %s\n', numel(SUM), fs);
    end
end
if T.dry_run
    fprintf('\nCHAY KHO: trinh tu lenh UART\n%s\n', strjoin(B.log, ' '));
end
fprintf('Tong thoi gian buoi do: %.1f phut\n', toc(t_sess) / 60);

%% ======================================================================
function y = want(T, step)
y = any(strcmpi(T.steps, step));
end

function M = ask_meta(T, M, ip)
% metadata diem ip; Enter = giu gia tri diem truoc; '-' = de trong (NaN); 'q' o tag = dung
if ip > 1
    t = regexp(M.tag, '^(.*?)(\d+)$', 'tokens', 'once');      % ho_P1 -> ho_P2
    if ~isempty(t), M.tag = sprintf('%s%d', t{1}, str2double(t{2}) + 1); end
end
if T.dry_run
    D = T.dry_points(ip);  f = fieldnames(D);
    for k = 1:numel(f), if ~isempty(D.(f{k})), M.(f{k}) = D.(f{k}); end, end
    if isfield(D, 'amp_used') && ~(isfield(D, 'amp') && ~isempty(D.amp))
        M.amp = ifs(M.amp_used, T.amp_withamp, T.amp_noamp);
    end
    fprintf('\n######## DIEM %d: %s, %g m, A %.2f, %s, gain %d, rmin %s ########\n', ip, M.tag, M.dist_m, M.amp, ...
            ifs(M.amp_used, 'co ampli', 'khong ampli'), M.gain, num_or(M.rmin));
    return;
end
fprintf('\n######## DIEM %d (Enter = giu [gia tri], - = de trong, q = dung) ########\n', ip);
a = input(sprintf('tag [%s]: ', M.tag), 's');
if strcmpi(strtrim(a), 'q'), M = []; return; end
if ~isempty(strtrim(a)), M.tag = strtrim(a); end
M.dist_m     = ask_num('khoang cach (m)', M.dist_m);
M.depth_tx_m = ask_num('do sau TX (m)', M.depth_tx_m);
M.depth_rx_m = ask_num('do sau RX (m)', M.depth_rx_m);
M.temp_c     = ask_num('nhiet do nuoc (C)', M.temp_c);
au = M.amp_used;
a = input(sprintf('co ampli? (y/n) [%s]: ', ifs(M.amp_used, 'y', 'n')), 's');
if ~isempty(strtrim(a)), M.amp_used = strncmpi(strtrim(a), 'y', 1); end
if M.amp_used ~= au, M.amp = ifs(M.amp_used, T.amp_withamp, T.amp_noamp); end   % doi ampli -> A mac dinh moi
M.amp  = ask_num(sprintf('A phat (%s)', ifs(M.amp_used, 'co ampli: <= 0,3, khong cat dinh', 'khong ampli: 0,9, cat 7 dB')), M.amp);
if M.amp_used && M.amp > 0.3, fprintf(2, 'Canh bao: co ampli ma A %.2f > 0,3 -> meo (do 09/12).\n', M.amp); end
M.gain = ask_num('gain_shift', M.gain);
a = input(sprintf('rmin (auto hoac so) [%s]: ', num_or(M.rmin)), 's');
if ~isempty(strtrim(a))
    if strcmpi(strtrim(a), 'auto'), M.rmin = 'auto'; else, M.rmin = str2double(a); end
end
a = input(sprintf('ghi chu [%s]: ', M.note), 's');
if ~isempty(strtrim(a)), M.note = strtrim(a); end
end

function v = ask_num(name, v)
a = strtrim(input(sprintf('%s [%s]: ', name, num_or(v)), 's'));
if isempty(a), return; end
if strcmp(a, '-'), v = NaN; else, v = str2double(strrep(a, ',', '.')); end
end

function s = num_or(v)
if ischar(v), s = v; elseif isnan(v), s = ''; else, s = sprintf('%g', v); end
end

function B = board_init(T)
B = struct('dry', T.dry_run, 'port', T.port, 'dir', T.dir, 'rxo', {{}}, 'log', {{}}, 'sim_mode', '', 'sim_silent', false, ...
           'sim', struct('gain', 4, 'rmin', 50000, 'agc', 1, 'test', 0, 'fec', 2, 'ltf', 0, 'soft', 1, 'clamp', 1, 'pl', 5), ...
           'sim_junk', T.dry_junk);
end

function [B, o] = bcmd(B, cmd, varargin)
% mot lenh app: board that -> rx_log; chay kho -> in lenh, gia lap trang thai board
if ~B.dry
    o = rx_log(cmd, 'port', B.port, 'dir', B.dir, varargin{:}, B.rxo{:});
    return;
end
a = struct(varargin{:});
o = struct('rows', zeros(0, 8), 'lines', {{}}, 'files', {{'', ''}}, 'status', struct('gain_shift', B.sim.gain));
s = B.sim;  tx = cmd;
switch cmd
    case 'e', s.fec = mod(s.fec + 1, 3);
    case 'k', s.test = 1 - s.test;
    case 'S', if s.pl == 5, s.soft = 1 - s.soft; end
    case 'a', s.agc = 1 - s.agc;
    case '+', s.gain = s.gain + 1;  s.rmin = s.rmin * 4;
    case '-', s.gain = s.gain - 1;  s.rmin = round(s.rmin / 4);
    case {'r', 'f'}
        tx = sprintf('%s %d', cmd, a.value);
        if cmd == 'r', s.rmin = a.value; else, s.ltf = a.value; end
    case 'n'
        s.rmin = 7036;  s.agc = 0;
        o.lines = {'Noise: rms 2.6 LSB, peak 13, R_noise 880 -> rmin = 7036 (8x)'};
        tx = 'n (-> app tu dat rmin 7036)';
    case 'g'
        if B.sim_silent
            nF = 0;  if ~isempty(B.sim_junk), nF = B.sim_junk(1);  B.sim_junk(1) = []; end
            o.rows = repmat([0 0 0 0 200 224 600 NaN], nF, 1);
            tx = sprintf('g im lang %g s (rmin %d, fec %d) -> %d dong F', a.secs, s.rmin, s.fec, nF);
        else
            n = a.N;  er = ifs(s.fec == 2, 20, NaN);
            o.rows = [600 + 410 * (0:n - 1).', mod(0:n - 1, 50).', ones(n, 1), 0.15 * ones(n, 1), zeros(n, 1), ...
                      ifs(s.soft == 1, 1792, 224) * ones(n, 1), ifs(s.fec == 2, 42, 4) * ones(n, 1), er * ones(n, 1)];
            if s.soft == 1, o.summary = struct('dec_avg', 3.2, 'dec_max', 7.9); end
            tx = sprintf('g N %d (rmin %d, fec %d, test %d)', n, s.rmin, s.fec, s.test);
        end
    case {'m', 'd'}
        tx = sprintf('%s (%s)', cmd, a.tag);
end
B.sim = s;
if ~strcmp(cmd, 's'), B.log{end + 1} = strtok(tx); fprintf('  UART> %s\n', tx); end
end

function [B, st] = bstatus(B)
if ~B.dry
    st = board_status(B.port, 'dir', B.dir);
    return;
end
s = B.sim;
st = struct('gain', s.gain, 'rmin', s.rmin, 'test', s.test, 'fec', s.fec, 'agc', s.agc, 'ltf', s.ltf, ...
            'soft', s.soft, 'clamp', s.clamp, 'pl', s.pl);
B.log{end + 1} = 's';
fprintf('  UART> s   (gain %d rmin %d test %d fec %d agc %d soft %d)\n', s.gain, s.rmin, s.test, s.fec, s.agc, s.soft);
end

function B = bensure(B, field, key, want)
% gui phim den khi dong s bao field = want (doc lai s sau MOI lan, khong dem so lan nhan mu); toi da 3 lan
for k = 1:4
    [B, st] = bstatus(B);
    if isnan(st.(field)), error('Khong doc duoc "%s" tu lenh s.', field); end
    if st.(field) == want, return; end
    if k == 4, break; end
    B = bcmd(B, key);
end
error('Khong dat duoc %s = %g bang lenh %s (board: %g).', field, want, key, st.(field));
end

function B = blevel(B, gain, rmin)
% AGC tat, gain_shift bang +/-; '+'/'-' doi rmin x4 / :4 -> dat lai rmin NGAY SAU (lenh r cuoi)
B = bensure(B, 'agc', 'a', 0);
for k = 1:10
    [B, st] = bstatus(B);
    if st.gain == gain, break; end
    if st.gain < gain, B = bcmd(B, '+'); else, B = bcmd(B, '-'); end
end
B = bcmd(B, 'r', 'value', rmin);
[B, st] = bstatus(B);
fprintf('Muc thu CO DINH: gain_shift %d, rmin %d, agc %d\n', st.gain, st.rmin, st.agc);
if st.gain ~= gain || st.agc ~= 0, error('Khong dat duoc gain_shift %d / tat AGC.', gain); end
end

function [B, rmin, SIL] = silent_check(T, B, tag, rmin, auto)
% g im lang T.silent_s s, dem dong F. auto: bat dau rmin (800), co dong F -> rmin x1,5, toi da T.rmin_tries lan tang.
% Co dinh: mot lan g de dem (khong doi rmin). Luon dat r truoc (lenh n / +/- da doi rmin).
SIL = struct('F', NaN, 'hist', zeros(0, 2), 'choice', '');
ntry = ifs(auto, T.rmin_tries, 0);
for k = 0:ntry
    B = bcmd(B, 'r', 'value', rmin);
    B.sim_silent = true;
    [B, o] = bcmd(B, 'g', 'N', 1000, 'secs', T.silent_s, 'idle', T.silent_s + 10, ...
                  'tag', sprintf('%s_H0_imlang_r%d', tag, rmin));
    B.sim_silent = false;
    nF = size(o.rows, 1);
    SIL.hist(end + 1, :) = [rmin nF];  SIL.F = nF;
    if nF == 0 || k == ntry, return; end
    rmin = round(rmin * T.rmin_step);
end
end

function [B, rmin, SIL] = silent_ask(T, B, rmin, SIL)
% het T.rmin_tries + 1 muc ma g im lang van co dong F: [Enter] dung muc cao nhat / so = rmin do / 's' bo qua diem.
% Chay kho: mac dinh muc cao nhat.
fprintf(2, '\ng im lang: %s -> van bat nham o muc cao nhat %d.\n', hist_str(SIL.hist), rmin);
if T.dry_run
    a = '';  fprintf('  [chay kho] -> dung muc cao nhat\n');
else
    a = strtrim(input(sprintf('[Enter] dung rmin %d / nhap so rmin / s = bo qua diem nay: ', rmin), 's'));
end
v = str2double(strrep(a, ',', '.'));
if isempty(a)
    SIL.choice = sprintf('chon muc cao nhat %d', rmin);
elseif strcmpi(a, 's')
    SIL.choice = 'bo qua diem';
elseif ~isnan(v) && v > 0
    rmin = round(v);  B = bcmd(B, 'r', 'value', rmin);
    SIL.choice = sprintf('nhap tay rmin %d (chua kiem im lang)', rmin);
else
    SIL.choice = sprintf('nhap "%s" khong hop le -> muc cao nhat %d', a, rmin);
end
end

function s = hist_str(h)
s = strjoin(arrayfun(@(k) sprintf('%d->%dF', h(k, 1), h(k, 2)), 1:size(h, 1), 'UniformOutput', false), ', ');
end

function r = h3_empty(T, PER)
r = classify_frames([], PER * 1000);
r.detected = 0;  r.chber = NaN;  r.erased = NaN;  r.peak_dbfs = NaN;  r.gain = NaN;  r.frames = T.frames;
r.soft = NaN;  r.dec_avg = NaN;  r.dec_max = NaN;                   % rev 4.0
end

function [B, W] = bsoft(B, want, W)
% rev 4.0: dat che do mem bang lenh S (doc lai s). App cu / bitstream rev 4 -> canh bao, giu cung.
if isempty(want), return; end
[B, st] = bstatus(B);
if ~isfield(st, 'soft') || isnan(st.soft)
    if want, W{end + 1} = 'T.soft = true nhung app tren board chua phai rev 4.0 -> quyet dinh cung'; fprintf(2, '%s\n', W{end}); end
    return;
end
if want && st.pl ~= 5
    W{end + 1} = 'T.soft = true nhung bitstream khong co ngo ra mem (pl 4) -> quyet dinh cung';  fprintf(2, '%s\n', W{end});
    return;
end
B = bensure(B, 'soft', 'S', double(want));
end

function s = soft_str(v)
if isnan(v), s = ''; elseif v == 1, s = '(mem)'; else, s = '(cung)'; end
end

function r = h3_result(o3, T, PER, NBITS, md)
r = h3_empty(T, PER);
rows = o3.rows;
c = classify_frames(rows, PER * 1000);
f = fieldnames(c);
for k = 1:numel(f), r.(f{k}) = c.(f{k}); end
r.detected = size(rows, 1);
r.ok = sum(rows(:, 3) == 1);
if ~isempty(rows), r.soft = double(mean(rows(:, 6) == 1792) >= 0.5); end      % rev 4.0: khung mem = 1792 byte
if isfield(o3, 'summary') && isfield(o3.summary, 'dec_max'), r.dec_avg = o3.summary.dec_avg;  r.dec_max = o3.summary.dec_max; end
if ~isempty(rows)
    x = rows(:, 7);  x = x(~isnan(x));                  % raw_err = bit kenh sai (REP2 cung: erased + 2 x fixed; mem: fixed)
    if ~isempty(x), r.chber = sum(x) / (NBITS * numel(x)); end
    if strcmp(md, 'rep2') && size(rows, 2) >= 8
        e = rows(:, 8);  e = e(~isnan(e));  if ~isempty(e), r.erased = mean(e); end
    end
end
end

function po = tx_start(T, devid, y, desc, msg_remote)
% phat: tai cho -> audioplayer; hai noi -> nhac ben phat; chay kho -> chi in
po = [];
if T.dry_run, fprintf('  TX>   %s\n', desc); return; end
if T.tx_local
    po = audioplayer(y, T.fs, 24, devid);  play(po);
else
    tell(T, msg_remote);
end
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

function s = clip_str(c)
if isinf(c), s = 'tat'; else, s = sprintf('%g dB', c); end
end

function s = clip_arg(c)
if isinf(c), s = '[]'; else, s = sprintf('%g', c); end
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

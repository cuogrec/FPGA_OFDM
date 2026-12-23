%% ======================================================================
%  test_rx2.m -- BO THU THU HAI (RX2) O BE (bitstream rev 5 + app rev 4.2), docs/TEST_RX2.md
%  Muc dich: so PL mem (duong cu: bo do + giai dieu che tren FPGA, soft 1) voi RX2 (giai tu baseband tho tren A53).
%  Ca hai giai CUNG cac khung cua CUNG mot luot g -> so theo cap, moi bien do chi mot luot.
%  Cau hinh: khong ampli, Focusrite max, cat dinh 7 dB, gain_shift 7 (AGC tat), thr 180, nb bat, ltf 0, soft 1, kep bat,
%    che do test (lenh k), T.frames khung / luot, khoang nghi 150 ms. rmin 6000 chi anh huong PL (RX2 khong dung rmin).
%  g dung theo THOI GIAN (het tin hieu + T.tail_s), khong theo so dong F: o tin hieu yeu PL gan nhu khong ra khung nao.
%  Dem khung (rx2_slot_count.m): o nhip dung tu dong X, o k o t0 + k T, dong X thuoc o neu lech <= 15 ms;
%    phat = tu o dau toi o cuoi co dong X (cac khung sau dong X cuoi KHONG tinh: RX2 ra cham hon PL toi khoang 1 s);
%    dong F thuoc o neu t_F - t_o trong -60 ... +250 ms, ngoai moi o = bat nham;
%    "PL>RX2" = so khung PL dung ma RX2 sai hoac khong thay (mong doi 0).
%  Phan toc do (sau bang bien do): REP2 o T.speed_rep2, FEC o T.speed_fec, moi toc do T.speeds (m/s, > 0 = lai gan) mot
%    luot g. Hai dau do VAN DUNG YEN: chuyen dong gia lap bang cach co gian tin hieu phat, y = resample(y, 1500, 1500 + v)
%    -> lech tan 22 Hz moi m/s va chu ky khung PER * 1500 / (1500 + v). Can app rev 4.2 (app 4.1 chi do +-12 Hz).
%  Tieu chi (docs/TEST_RX2.md): RX2 khong kem PL o moi bien do; loi >= T.gain_db o muc 90 % khung dung cho ca REP2 va
%    FEC (A90 PL / A90 RX2, noi suy theo dB nhu test_soft.m); RX2 dung >= T.speed_pct % o moi toc do;
%    thoi gian RX2 lon nhat moi goi < T.ms_max; I2S drops 0.
%  Luu: T.dir = matlab/data/rx2_<yyyymmdd>/ (CSV / log / _x.csv tung luot g, runs.csv, RX2_results_*.txt / .csv).
%  T.rec = true: ghi them 3 file tho 32,8 s (lenh D + XSCT, can cap JTAG): im lang, REP2 o T.rec_rep2, FEC o T.rec_fec;
%    giai lai tren PC bang rx2_offline(file, type) (script tu goi thu mot lan).
%  T.dry_run = true: KHONG can board / am thanh: moi luot chay nguyen app 4.2 tren bo gia lap (app_sim_build.m,
%    app_sim -run), UART cua no di qua cung parser va cach dem. T.rec khong co tac dung.
%  T.rep2_amps hoac T.fec_amps = [] -> bo loai do;  T.speeds = [] -> bo phan toc do (T.speed_rep2 / T.speed_fec = [] -> bo
%    loai do trong phan toc do).
%  Truoc khi chay: DONG TERA TERM va ofdm33_gui; nap bitstream rev 5 + app rev 4.2 (docs/TEST_RX2.md muc 1). ~35 phut.
%  ======================================================================
clear; clc;

T.port     = 'COM6';
T.device   = 'Scarlett';
T.note     = 'be rx2';
T.gain     = 7;
T.thr      = 180;
T.rmin     = 6000;               % chi anh huong PL
T.clip_db  = 7;
T.gap_ms   = 150;
T.frames   = 150;                % boi cua 50 (50 khung thu seq 0..49 lap lai)
T.rep2_amps = [0.029 0.025 0.022 0.016 0.0125 0.011 0.01 0.009];
T.fec_amps  = [0.04 0.034 0.029 0.022 0.018 0.016 0.014];
T.speeds   = [1 2 -2];           % phan toc do (m/s, > 0 = lai gan nhau); [] = bo
T.speed_rep2 = 0.0125;  T.speed_fec = 0.022;                     % bien do o phan toc do
T.speed_pct = 95;                % tieu chi: RX2 dung (%) o moi toc do
T.gain_db  = 4;                  % tieu chi: loi cua RX2 so voi PL o muc 90 % (dB)
T.ms_max   = 300;                % tieu chi: thoi gian RX2 lon nhat moi goi (ms)
T.preroll_s = 3.0;               % im lang truoc khung dau (du cho g bat dau)
T.tail_s   = 4.0;                % g chay them sau khi het tin hieu (RX2 ra cham ~1 s)
T.rec      = false;              % ghi them 3 file tho (D + XSCT)
T.rec_rep2 = 0.0125;  T.rec_fec = 0.018;  T.rec_npkt = 64;       % 64 goi = 32,8 s
T.dry_run  = false;
T.dry_seed = 1;
T.dir      = fullfile(fileparts(mfilename('fullpath')), 'data', ['rx2_' datestr(now, 'yyyymmdd')]);

P   = ofdm_params();
PER = (P.N + P.CP) * P.frame_syms / P.fsb + T.gap_ms / 1000;          % chu ky khung (s)
rep = ceil(T.frames / 50);  T.frames = 50 * rep;
if T.dry_run, T.dir = fullfile(tempdir, 'test_rx2_dry'); end
guard_datadir(T.dir);
if ~exist(T.dir, 'dir'), mkdir(T.dir); end
stamp = datestr(now, 'yyyymmdd_HHMMSS');

%% ---------------- thiet lap board ----------------
devid = [];  exe = '';  B = struct('pre', '');
if T.dry_run
    fprintf('CHAY KHO: dich app 4.2 voi bo gia lap ...\n');
    [exe, B] = app_sim_build();
else
    st = board_status(T.port, 'dir', T.dir);
    if isnan(st.rx2), error('App tren board khong co RX2 (dong s khong co "rx2"): nap app rev 4.2 tu C:\\vitis_ws5.'); end
    if st.pl ~= 5, error('Bitstream tren board khong co ngo ra mem (pl %g): nap build_soft/ofdm33_rx_rev5.bit.', st.pl); end
    board_ensure(T.port, 'agc', 'a', 0, 'dir', T.dir);
    for k = 1:12
        st = board_status(T.port, 'dir', T.dir);
        if st.gain == T.gain, break; end
        rx_log(ifs(st.gain < T.gain, '+', '-'), 'port', T.port, 'dir', T.dir);
    end
    if st.gain ~= T.gain, error('Khong dat duoc gain_shift %d (board: %g).', T.gain, st.gain); end
    rx_log('t', 'value', T.thr, 'port', T.port, 'dir', T.dir);
    rx_log('f', 'value', 0, 'port', T.port, 'dir', T.dir);             % RX2 can ltf 0
    rx_log('r', 'value', T.rmin, 'port', T.port, 'dir', T.dir);        % sau +/- (gain doi rmin x4 / :4)
    want = {'test', 'k', 1; 'soft', 'S', 1; 'clamp', 'K', 1; 'rx2', 'R', 1; 'comb', 'C', 1};
    for k = 1:size(want, 1), board_ensure(T.port, want{k, :}, 'dir', T.dir); end
    st = board_status(T.port, 'dir', T.dir);
    if st.agc ~= 0 || st.rmin ~= T.rmin || st.ltf ~= 0
        error('Thiet lap board khong dung: agc %g, rmin %g (can %d), ltf %g.', st.agc, st.rmin, T.rmin, st.ltf);
    end
    devid = find_device(T.device);
end
R = {sprintf(['Thiet lap: bitstream rev 5 + app 4.2%s, AGC tat, gain_shift %d, thr %d, rmin %d, nb bat, ltf 0, soft 1, rx2 1, ' ...
              'cat dinh %g dB, %d khung/luot, chu ky %.0f ms'], ifs(T.dry_run, ' (BO GIA LAP, khong phai so do)', ''), T.gain, ...
              T.thr, T.rmin, T.clip_db, T.frames, 1000 * PER)};
fprintf('-> %s\n', R{1});

%% ---------------- cac luot do ----------------
Q = cell(0, 3);                                        % {loai, A, v}: bang bien do (v = 0), roi phan toc do
for A = T.rep2_amps(:).', Q(end + 1, :) = {'rep2', A, 0}; end %#ok<SAGROW>
for A = T.fec_amps(:).',  Q(end + 1, :) = {'fec', A, 0}; end %#ok<SAGROW>
nA = size(Q, 1);
for v = T.speeds(:).', for A = T.speed_rep2(:).', Q(end + 1, :) = {'rep2', A, v}; end, end %#ok<SAGROW>
for v = T.speeds(:).', for A = T.speed_fec(:).',  Q(end + 1, :) = {'fec', A, v}; end, end %#ok<SAGROW>
RES = struct([]);  W = {};  md0 = '';                  % W: canh bao, in ngay, in lai cuoi bang
for iq = 1:size(Q, 1)
    [md, A, v] = Q{iq, :};
    if ~T.dry_run && ~strcmp(md, md0)
        board_ensure(T.port, 'fec', 'e', ifs(strcmp(md, 'rep2'), 2, 1), 'dir', T.dir);           % loai thu truoc = loai dang phat
        pl = payloads(md, P);
    end
    md0 = md;
    tag = sprintf('RX2_%s_A%04d', md, round(A * 10000));  nm = sprintf('%s A %.4f', upper(md), A);
    if iq > nA                                         % vd RX2_rep2_A0125_vm2 = -2 m/s
        tag = [tag '_v' strrep(strrep(strrep(sprintf('%+g', v), '+', 'p'), '-', 'm'), '.', '_')]; %#ok<AGROW>
        nm = sprintf('%s, %+g m/s', nm, v);
    end
    fprintf('\n===== %s =====\n', nm);
    if T.dry_run
        o = dry_g(exe, B.pre, md, A, v, T, tag);
    else
        y = move(ofdm_tx_signal(pl, P, tx_set(P, T, A, rep)), v);
        po = audioplayer(y, P.fs, 24, devid);  play(po);
        secs = numel(y) / P.fs + T.tail_s;                             % g bat dau sau play ~1 s -> dung sau het tin hieu
        o = rx_log('g', 'port', T.port, 'dir', T.dir, 'note', T.note, 'tag', tag, 'N', 1e6, 'secs', secs, 'idle', secs + 10);
        stop(po);  pause(0.5);
    end
    [x, wn] = result(o, md, A, v, T, PER * 1500 / (1500 + v));
    RES = [RES, x]; %#ok<AGROW>
    fprintf('-> %s\n', row_str(x));
    for k = 1:numel(wn), W = warn_big(W, sprintf('%s: %s', nm, wn{k})); end
end
SPD = RES(nA + 1:end);  AMP = RES(1:nA);

%% ---------------- file tho ----------------
if T.rec && T.dry_run, fprintf('\nT.rec: bo qua khi chay kho (can board + JTAG).\n'); end
if T.rec && ~T.dry_run
    R{end + 1} = '';
    recs = {'im lang', 'imlang', 'rep2', 0; 'REP2', 'rep2', 'rep2', T.rec_rep2; 'FEC', 'fec', 'fec', T.rec_fec};
    for k = 1:size(recs, 1)
        A = recs{k, 4};  po = [];
        fprintf('\n===== file tho: %s A %.4f =====\n', recs{k, 1}, A);
        if A > 0                                       % phat du lau hon doan chup
            y = ofdm_tx_signal(payloads(recs{k, 3}, P), P, tx_set(P, T, A, ceil((0.512 * T.rec_npkt + 10) / (50 * PER))));
            po = audioplayer(y, P.fs, 24, devid);  play(po);  pause(T.preroll_s);
        end
        try
            od = rx_log('d', 'port', T.port, 'dir', T.dir, 'note', T.note, 'tag', sprintf('RX2_tho_%s_A%04d', recs{k, 2}, round(A * 10000)), ...
                        'npkt', T.rec_npkt, 'xsct', true, 'analyze', false);
            if ~isempty(po), stop(po); end
            f = od.files{1};
            R{end + 1} = sprintf('File tho %s: %s', recs{k, 1}, f); %#ok<SAGROW>
            Z = rx2_offline(f, ifs(strcmp(recs{k, 3}, 'rep2'), 2, 1));
            R{end + 1} = sprintf('  rx2_offline: %d khung tim duoc, %d dung', height(Z), sum(Z.ok)); %#ok<SAGROW>
        catch err
            if ~isempty(po), stop(po); end
            W = warn_big(W, sprintf('file tho %s: %s', recs{k, 1}, strtok(err.message, newline)));
        end
    end
end

%% ---------------- bang + danh gia ----------------
R{end + 1} = '';
R{end + 1} = sprintf('%-5s %6s %5s | %11s %11s %7s | %11s %11s | %6s %6s | %9s %6s | %8s %5s %6s', 'loai', 'A', 'phat', ...
                     'PL thay', 'PL dung', 'batnham', 'RX2 thay', 'RX2 dung', 'PL>RX2', 'RX2>PL', 'BER kenh', 'SNR', 'ms max', ...
                     'tran', 'I2Smat');
for k = 1:numel(AMP), R{end + 1} = row_str(AMP(k)); end %#ok<SAGROW>
R = [R, { ...
    '  phat: so o nhip tu dong X dau toi dong X cuoi cua luot; dung % = so o co khung dung / phat', ...
    '  bat nham: dong F nam ngoai moi o nhip (-60 ... +250 ms); PL>RX2: khung PL dung ma RX2 sai; RX2>PL: nguoc lai', ...
    '  BER kenh: tren khung RX2 dung (truoc giai ma); SNR: trung vi theo RX2 (dB, moi song mang, moi khung RX2 thay)', ...
    '  ms max: thoi gian RX2 lon nhat cho mot goi 512 ms; tran: goi baseband bi bo vi RX2 khong kip; I2Smat: I2S drops'}];
if ~isempty(SPD)
    R = [R, {'', 'TOC DO (gia lap bang co gian tin hieu phat, hai dau do dung yen; 22 Hz moi m/s; PL o hai bien do nay gan 0 la binh thuong):', ...
         sprintf('%-5s %6s %5s %5s | %11s %11s | %11s %11s | %8s %6s | %6s %5s %6s', 'loai', 'A', 'm/s', 'phat', 'PL thay', 'PL dung', ...
                 'RX2 thay', 'RX2 dung', 'lech Hz', 'SNR', 'ms max', 'tran', 'I2Smat')}];
    for k = 1:numel(SPD), R{end + 1} = speed_str(SPD(k)); end %#ok<SAGROW>
end
R = [R, verdict(AMP, SPD, T)];
if ~isempty(W)
    R = [R, {'', '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!! CANH BAO !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!'}, strcat({'!!! '}, W), ...
         {'!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!'}];
end
fprintf('\n================ TOM TAT BO THU THU HAI RX2 (rev 5 + app 4.2) ================\n');
f = fullfile(T.dir, sprintf('RX2_results_%s.txt', stamp));
fid = fopen(f, 'w');
for k = 1:numel(R), fprintf('%s\n', R{k}); if fid > 0, fprintf(fid, '%s\n', R{k}); end, end
if fid > 0, fclose(fid); fprintf('Da luu %s\n', f); end
fc = fullfile(T.dir, sprintf('RX2_results_%s.csv', stamp));
fid = fopen(fc, 'w');
if fid > 0
    c = {'mode', 'amp', 'speed_mps', 'sent', 'pl_seen', 'pl_ok', 'pl_pct', 'junk', 'rx_seen', 'rx_ok', 'rx_pct', 'pl_only', 'rx_only', 'chber', ...
         'snr_db', 'cfo_hz', 'ms_avg', 'ms_max', 'overrun', 'i2s_drops', 'f_before', 'f_after', 'x_junk', 'file'};
    fprintf(fid, '%s\n', strjoin(c, ','));
    for k = 1:numel(RES)
        v = cellfun(@(n) RES(k).(n), c, 'UniformOutput', false);
        for j = 2:numel(c) - 1, v{j} = sprintf('%.5g', v{j}); end
        fprintf(fid, '%s\n', strjoin(v, ','));
    end
    fclose(fid);  fprintf('Da luu %s\n', fc);
end

%% ======================================================================
function pl = payloads(md, P)
if strcmp(md, 'rep2'), pl = ofdm_rep2_payloads('test', 50, P); else, pl = ofdm_fec_payloads('test', 50, P); end
end

function S = tx_set(P, T, A, rep)
S = struct('fc', P.fc, 'amp', A, 'gap_ms', T.gap_ms, 'preroll_ms', T.preroll_s * 1000, 'papr_clip_db', T.clip_db, 'repeat', rep);
end

function y = move(y, v)
% tin hieu nhan duoc khi hai dau do lai gan nhau v m/s (c = 1500 m/s): thoi gian co lai 1500 / (1500 + v), tan so tang theo
if v == 0, return; end
[p, q] = rat(1500 / (1500 + v), 1e-12);               % = resample(y, 1500, 1500 + v), v khong nguyen cung duoc
y = resample(y, p, q);
end

function o = dry_g(exe, pre, md, A, v, T, tag)
% mot luot g cua app 4.2 tren bo gia lap; phim nhu khi do that (gain mac dinh cua app la 7)
keys = ['a' repmat(ifs(T.gain > 7, '+', '-'), 1, abs(T.gain - 7)) sprintf('t%d~r%d~k', T.thr, T.rmin) ifs(strcmp(md, 'rep2'), 'e', '') 'g'];
[st, txt] = system(sprintf('%s"%s" -run %s test %s %g %d %g %d %g', pre, exe, keys, md, A, T.frames, T.gap_ms, T.dry_seed, v));
assert(st == 0, 'app_sim loi (%d): %s', st, txt(1:min(end, 300)));
G = parse_g_uart(txt);
f = fullfile(T.dir, [tag '.log']);
fid = fopen(f, 'w');  fwrite(fid, txt, 'char');  fclose(fid);
o = struct('rows', G.rows, 'xrows', G.xrows, 'summary', G.summary, 'raw', txt, 'files', {{f}});
end

function [x, wn] = result(o, md, A, v, T, PER)
r = rx2_slot_count(o.rows, o.xrows, 1000 * PER, struct('frames', T.frames));
sm = o.summary;  wn = r.warn;
G = parse_g_uart(o.raw);
dr = sm.drops;  if isempty(dr), dr = NaN; end
[~, nm] = fileparts(o.files{1});
cfo = NaN;  if ~isempty(o.xrows), cfo = median(o.xrows(o.xrows(:, 3) == 1, 4)); end           % khung RX2 dung
x = struct('mode', md, 'amp', A, 'speed_mps', v, 'sent', r.sent, 'pl_seen', r.pl_seen, 'pl_ok', r.pl_ok, 'pl_pct', r.pl_pct, 'junk', r.junk, ...
           'rx_seen', r.rx_seen, 'rx_ok', r.rx_ok, 'rx_pct', r.rx_pct, 'pl_only', r.pl_only, 'rx_only', r.rx_only, ...
           'chber', r.chber, 'snr_db', r.snr, 'cfo_hz', cfo, 'ms_avg', sm.rx2_avg, 'ms_max', sm.rx2_max, 'overrun', sm.rx2_overrun, ...
           'i2s_drops', dr, 'f_before', r.f_before, 'f_after', r.f_after, 'x_junk', r.x_junk, 'file', nm);
if isnan(sm.rx2_n), wn{end + 1} = 'khong co dong "rx2: ..." khi dung g (mat dong UART? RX2 tat?)'; end
if ~isempty(G.rx2_note), wn = [wn, G.rx2_note]; end
if x.overrun > 0, wn{end + 1} = sprintf('RX2 khong kip: bo %d goi baseband', x.overrun); end
if dr > 0, wn{end + 1} = sprintf('I2S drops %d', dr); end
end

function s = row_str(x)
s = sprintf('%-5s %6.4f %5s | %11s %11s %7s | %11s %11s | %6d %6d | %9s %6s | %8s %5s %6s', upper(x.mode), x.amp, n2s(x.sent), ...
            cnt(x.pl_seen, x.sent), cnt(x.pl_ok, x.sent), n2s(x.junk), cnt(x.rx_seen, x.sent), cnt(x.rx_ok, x.sent), x.pl_only, ...
            x.rx_only, ifs(isnan(x.chber), '-', sprintf('%.1f %%', 100 * x.chber)), ...
            ifs(isnan(x.snr_db), '-', sprintf('%.1f', x.snr_db)), n2s(x.ms_max), n2s(x.overrun), n2s(x.i2s_drops));
end
function s = speed_str(x)
s = sprintf('%-5s %6.4f %+5g %5s | %11s %11s | %11s %11s | %8s %6s | %6s %5s %6s', upper(x.mode), x.amp, x.speed_mps, n2s(x.sent), ...
            cnt(x.pl_seen, x.sent), cnt(x.pl_ok, x.sent), cnt(x.rx_seen, x.sent), cnt(x.rx_ok, x.sent), ...
            ifs(isnan(x.cfo_hz), '-', sprintf('%+.1f', x.cfo_hz)), ifs(isnan(x.snr_db), '-', sprintf('%.1f', x.snr_db)), ...
            n2s(x.ms_max), n2s(x.overrun), n2s(x.i2s_drops));
end
function s = cnt(k, n), s = sprintf('%d (%.0f %%)', k, 100 * k / max(n, 1)); end

function L = verdict(AMP, SPD, T)
L = {'', sprintf('DANH GIA (docs/TEST_RX2.md: RX2 khong kem PL; loi >= %g dB o muc 90 %%; toc do >= %g %%; < %g ms moi goi; I2S drops 0):', ...
                 T.gain_db, T.speed_pct, T.ms_max)};
RES = [AMP, SPD];
if isempty(RES), L{end + 1} = '  khong co luot nao'; return; end
for md = {'rep2', 'fec'}
    if isempty(AMP), break; end
    X = AMP(strcmp({AMP.mode}, md{1}));
    if isempty(X), continue; end
    [~, i] = sort([X.amp]);  X = X(i);
    [ap, fp] = a_at([X.amp], [X.pl_pct], 90);  [ar, fr] = a_at([X.amp], [X.rx_pct], 90);
    [gs, gv, gk] = gain_str(ap, fp, ar, fr);
    switch gk
        case 0,  v = ifs(gv >= T.gain_db, 'DAT', 'CHUA DAT');
        case 1,  v = ifs(gv >= T.gain_db, 'DAT', 'chua ket luan (mo rong dai bien do)');            % chi biet loi >= gv
        case -1, v = ifs(gv < T.gain_db, 'CHUA DAT', 'chua ket luan (mo rong dai bien do)');        % chi biet loi <= gv
        otherwise, v = 'chua ket luan (mo rong dai bien do)';
    end
    L{end + 1} = sprintf('  %-4s: A90 PL %s, RX2 %s -> loi %s : %s', upper(md{1}), a_str(ap, fp), a_str(ar, fr), gs, v); %#ok<AGROW>
end
if ~isempty(AMP)
    bad = AMP([AMP.rx_ok] < [AMP.pl_ok]);
    if isempty(bad), L{end + 1} = '  RX2 khong kem PL o moi bien do: DAT';
    else
        L{end + 1} = ['  RX2 KEM PL o: ' strjoin(arrayfun(@(x) sprintf('%s A %.4f (%d < %d)', upper(x.mode), x.amp, x.rx_ok, x.pl_ok), ...
                      bad, 'UniformOutput', false), ', ') ' : CHUA DAT'];
    end
end
if ~isempty(SPD)
    bad = SPD(~([SPD.rx_pct] >= T.speed_pct));
    if isempty(bad), L{end + 1} = sprintf('  RX2 dung >= %g %% o moi toc do: DAT', T.speed_pct);
    else
        L{end + 1} = ['  RX2 dung < ' sprintf('%g %% o: ', T.speed_pct) strjoin(arrayfun(@(x) sprintf('%s %+g m/s (%.0f %%)', ...
                      upper(x.mode), x.speed_mps, x.rx_pct), bad, 'UniformOutput', false), ', ') ' : CHUA DAT'];
        if all([bad.rx_seen] == 0), L{end + 1} = '    (RX2 khong thay khung nao: xem lai banner, app 4.1 khong thay khung tu khoang 1,5 m/s)'; end
    end
end
L{end + 1} = sprintf('  Khung PL dung ma RX2 sai: %d (ca bang)', sum([RES.pl_only]));
m = max([RES.ms_max]);
L{end + 1} = sprintf('  Thoi gian RX2 lon nhat moi goi: %s ms : %s', n2s(m), ifs(isnan(m), 'khong doc duoc', ifs(m < T.ms_max, 'DAT', 'CHUA DAT')));
d = [RES.i2s_drops];  ov = [RES.overrun];
L{end + 1} = sprintf('  I2S drops: %s : %s;  goi bi bo (overrun): %s', n2s(sum(d)), ifs(any(isnan(d)), 'khong doc duoc', ...
                     ifs(all(d == 0), 'DAT', 'CHUA DAT')), n2s(sum(ov)));
end

function [a, f] = a_at(A, p, pct)
% bien do dat pct % khung dung, A tang (nhu test_soft.m). Cat tu duoi: tren bien do cuoi cung con < pct.
% f = 0 noi suy (theo dB); -1: moi bien do da >= pct -> A90 <= A(1); +1: bien do lon nhat van < pct -> A90 > A(end)
j = find(~(p >= pct), 1, 'last');
if isempty(j), a = A(1);  f = -1;  return; end
if j == numel(A), a = A(end);  f = 1;  return; end
t = (pct - p(j)) / (p(j + 1) - p(j));
if isnan(t), t = 1; end
a = 10^(log10(A(j)) * (1 - t) + log10(A(j + 1)) * t);  f = 0;
end

function s = a_str(a, f)
switch f
    case 0,  s = sprintf('%.4f', a);
    case -1, s = sprintf('<= %.4f', a);
    otherwise, s = sprintf('> %.4f', a);
end
end

function [s, g, k] = gain_str(ap, fp, ar, fr)
% loi = 20 log10(A90 PL / A90 RX2); k = 0 chinh xac, 1 can duoi (>=), -1 can tren (<=), NaN khong xac dinh
g = 20 * log10(ap / ar);
if fp == 0 && fr == 0, k = 0;  s = sprintf('%.1f dB', g);
elseif fp >= 0 && fr <= 0, k = 1;  s = sprintf('>= %.1f dB', g);
elseif fp <= 0 && fr >= 0, k = -1; s = sprintf('<= %.1f dB', g);
else, k = NaN;  s = 'chua xac dinh';
end
end

function W = warn_big(W, msg)
W{end + 1} = msg;
fprintf(2, '\n!!!!!!!!!!!!!!!!!!!!!!!!!!!!!! CANH BAO !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n!!! %s\n', msg);
fprintf(2, '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n\n');
end

function s = n2s(v), if isempty(v) || isnan(v), s = '-'; else, s = sprintf('%d', round(v)); end, end
function y = ifs(c, a, b), if c, y = a; else, y = b; end, end

function id = find_device(name)
info = audiodevinfo;
names = {info.output.Name};
k = find(~cellfun(@isempty, regexpi(names, name)), 1);
if isempty(k), error('Khong thay thiet bi "%s". Co: %s', name, strjoin(names, ' | ')); end
id = info.output(k).ID;
fprintf('Phat qua: %s\n', names{k});
end

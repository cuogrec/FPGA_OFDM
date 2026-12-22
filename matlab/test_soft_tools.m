function T = test_soft_tools(opt)
% TEST_SOFT_TOOLS  Kiem thu cong cu MATLAB voi dong UART cua app rev 4.0 (docs/CLAUDE_TASK_SOFT.md pha D).
%   T = test_soft_tools()            chay tat ca, in bang PASS/FAIL (khong can board)
%   opt.gui (true)      phat lai log rev 4.0 gia lap va mot log rev 3.9 that qua ofdm33_gui('replay')
%   opt.log39 ('')      log rev 3.9 de phat lai ('' = uart.log moi nhat trong data/gui_*)
%   1. app_parse_line: dong rev 4.0 (s, SOFT ON, F mem REP2 / FEC, [OK ] ... soft / hard, dung g, S / K, PL rev 4)
%   2. app_rev_detect: '4.0' tu banner va khi khong co banner (dau hieu mem); log rev 3.9 khong bi nhan nham
%   3. ofdm_decode_dma: dump 1792 byte/khung va 224 byte/khung nhu cu; ofdm_rx_ref opt.soft = 8 (thong dai, kenh
%      2 tia co ho nhu test_rep2, SNR 9 dB): khung giai bang duong mem, so khung dung mem >= cung
%   4. soft_frame_count (dem khung cua test_soft.m) tren log be 09/12 (data/gui_20261209_163859, app 3.9, chu ky
%      410 ms): REP2 A 0,2 -> phat hien 150, dung 23; FEC A 0,3 -> 150, 12, khong bat nham; + ca tong hop (khung
%      giai hong den tre, bat nham lech nhip, khong co khung dung -> NaN, BER kenh mem chi tren khung dung)
%      + mat dau luot theo seq (17/12: = 0), luot thieu dong F bi loai
%   5. ofdm33_gui replay: log rev 4.0 -> soft bat, loai khung 'REP2 mem', thoi gian giai ma; log rev 3.9 khong doi
%   File tam: tempdir/test_soft_tools.
if nargin < 1, opt = struct(); end
if ~isfield(opt, 'gui'), opt.gui = true; end
if ~isfield(opt, 'log39'), opt.log39 = ''; end
here = fileparts(mfilename('fullpath'));
tmp = fullfile(tempdir, 'test_soft_tools');
if exist(tmp, 'dir') ~= 7, mkdir(tmp); end
T = struct('name', {}, 'ok', {}, 'detail', {});
add = @(n, c, s) struct('name', n, 'ok', logical(c), 'detail', s);
L = log40();

%% 1. parser
[k, v] = app_parse_line(L{find(strncmp(L, 'gain_shift', 10), 1)});
c = strcmp(k, 'status') && v.soft == 1 && v.clamp == 1 && v.pl == 5 && v.fec == 2 && v.verbose == 0;
T(end + 1) = add('s: soft 1  clamp 1  pl 5', c, sprintf('soft %g clamp %g pl %g', v.soft, v.clamp, v.pl));
[k, v] = app_parse_line(L{find(strncmp(L, 'SOFT ON', 7), 1)});
T(end + 1) = add('SOFT ON (...) dau g', strcmp(k, 'soft_on') && v.clamp == 1, k);
F = L(strncmp(L, 'F,', 2) & ~strncmp(L, 'F,t_ms', 6));
r = zeros(numel(F), 8);  sf = false(numel(F), 1);
for i = 1:numel(F), [~, v] = app_parse_line(F{i});  r(i, :) = [v.row, v.erased];  sf(i) = v.soft; end
c = all(sf) && isequal(r(:, 7).', [150 201 400 57]) && isequaln(r(:, 8).', [12 30 90 NaN]);
T(end + 1) = add('F mem: raw_err = fixed (khong cong erased), erased = |l|<=2, soft', c, mat2str(r(:, 7).'));
[~, v] = app_parse_line('F,512,0,1,+0.12,0,224,10,12');
T(end + 1) = add('F cung REP2 (224 byte): raw_err = erased + 2 x fixed nhu rev 3.9', v.row(7) == 32 && ~v.soft, ...
                 sprintf('%g', v.row(7)));
B = L(strncmp(L, '[', 1));
p = cell(1, numel(B));  ft = p;  fx = zeros(1, numel(B));
for i = 1:numel(B), [~, v] = app_parse_line(B{i});  p{i} = v.path;  ft{i} = v.ftype;  fx(i) = v.fixed; end
c = isequal(p, {'soft', 'hard', 'soft', ''}) && isequal(ft, {'REP2', 'FEC', 'REP2', ''}) && isequaln(fx, [150 210 400 NaN]);
T(end + 1) = add('[OK ]/[BAD] ... soft | hard: tag, loai khung, fixed', c, strjoin(p, '/'));
[k, v] = app_parse_line(L{find(strncmp(L, 'stopped', 7), 1)});
c = strcmp(k, 'stopped') && v.ok == 3 && v.soft == 3 && v.hard == 0 && v.dec_avg == 4.21 && v.dec_max == 9.87;
T(end + 1) = add('stopped: ... | soft n, hard n | decode avg / max', c, sprintf('%g %g %g %g', v.soft, v.hard, v.dec_avg, v.dec_max));
[k, v] = app_parse_line('stopped: 5 OK, 0 CRC errors | detected 5, demapped 5, I2S drops 0');
T(end + 1) = add('stopped rev 3.9: truong moi = NaN', strcmp(k, 'stopped') && v.ok == 5 && isnan(v.dec_max), '');
k1 = cell(1, 4);  v1 = zeros(1, 4);  f1 = k1;
s4 = {'soft mode off (hard bits, as rev 3.9)', 'soft mode ON (8-bit lambda, soft Viterbi, hard fallback)', ...
      'soft clamp off', 'soft mode: PL khong ho tro (bitstream rev 4 or older, needs rev 5)'};
for i = 1:4, [k1{i}, v] = app_parse_line(s4{i});  f1{i} = v.field;  v1(i) = v.value; end
c = all(strcmp(k1, 'set')) && isequal(f1, {'soft', 'soft', 'clamp', 'pl'}) && isequal(v1, [0 1 0 4]);
T(end + 1) = add('lenh S / K / PL khong ho tro -> set soft / clamp / pl', c, strjoin(f1, ','));
[k, ~] = app_parse_line('# PL without soft output (bitstream rev 4 or older): hard decision only, ''S'' is not available');
T(end + 1) = add('# PL without soft output -> pl_nosoft', strcmp(k, 'pl_nosoft'), k);
[k, v] = app_parse_line(' S soft decision on/off (8-bit lambda + soft Viterbi; needs bitstream rev 5)');
T(end + 1) = add('help: phim S, K', strcmp(k, 'help') && v.key == 'S', k);

%% 2. rev
st = app_rev_detect([], L);
nb = L(~contains(L, 'OFDM33 RX app rev'));
s2 = app_rev_detect([], nb);
lg = opt.log39;
if isempty(lg)
    fl = dir(fullfile(here, 'data', 'gui_*', 'uart.log'));
    [~, j] = max([fl.datenum]);  lg = fullfile(fl(j).folder, fl(j).name);
end
L39 = regexp(fileread(lg), '\r?\n', 'split');
s3 = app_rev_detect([], L39);
c = strcmp(st.rev, '4.0') && st.exact && strcmp(s2.rev, '4.0') && strcmp(s2.src, 'soft') && ~s3.soft && ~strcmp(s3.rev, '4.0');
T(end + 1) = add('app_rev_detect: 4.0 (banner / dau hieu mem); log 3.9 khong nhan nham', c, ...
                 sprintf('banner %s, khong banner %s (%s), log 3.9 -> %s', st.rev, s2.rev, s2.src, s3.rev));

%% 3. ofdm_decode_dma 1792 / 224
[c, d] = dma_check(here);
T(end + 1) = add('ofdm_decode_dma: dump 1792 byte/khung (mem) + 224 byte/khung', c, d);

[c, d] = rxref_check();
T(end + 1) = add('ofdm_rx_ref opt.soft = 8: lambda 8 bit + giai nhu app 4.0', c, d);

%% 4. dem khung test_soft (soft_frame_count) tren log 09/12 + ca tong hop
f09 = fullfile(here, 'data', 'gui_20261209_163859', 'uart.log');
[rows, sm] = g_run(f09, 'stopped: 23 OK, 127 CRC errors');            % REP2 A 0,2, rmin 800 (MEAS_20261209_REP2.md)
r = soft_frame_count(rows, sm, 410);
c0 = classify_frames(rows, 410);
T(end + 1) = add('09/12 REP2 A 0,2: phat hien 150 (bo dem board), dung 23', r.detected == 150 && r.ok == 23 && ...
                 r.phat == 147 && r.mat == 3 && r.junk == 6, cnt_str(r, c0));
T(end + 1) = add('09/12 REP2 A 0,2: det_pct = (phat - mat) / phat = 98,0 % (khong phai 102 %)', ...
                 abs(r.det_pct - 100 * 144 / 147) < 1e-9, sprintf('det_pct %.1f %%, detected / phat %.1f %%', r.det_pct, ...
                 100 * r.detected / r.phat));
[rows, sm] = g_run(f09, 'stopped: 12 OK, 138 CRC errors');            % FEC A 0,3, rmin 1200
r = soft_frame_count(rows, sm, 410);
c0 = classify_frames(rows, 410);
T(end + 1) = add('09/12 FEC A 0,3: phat hien 150, dung 12, khong bat nham (CRC sai dung nhip)', r.detected == 150 && ...
                 r.ok == 12 && r.phat == 150 && r.mat == 0 && r.junk == 0, cnt_str(r, c0));
r5 = soft_frame_count(rows, sm, 410, struct('late_ms', 0));
T(end + 1) = add('09/12 FEC A 0,3, cua so doi xung +/-5 ms: khung giai hong tre 9-12 ms -> bat nham (vi sao can tre)', ...
                 r5.junk == 138, sprintf('late_ms 0: bat nham %d, phat %d', r5.junk, r5.phat));
% tong hop: 20 o nhip 510 ms; o 3 khung giai hong tre 30 ms (dec_max 40), o 7 bi bat nham som 60 ms thay the,
% o 12 mat; khung mem 1792 byte: raw_err khung hong = 900 (khong phai BER kenh)
per = 510;  t = 1000 + per * (0:19).';  okv = ones(20, 1);  raw = 20 * ones(20, 1);
okv([3 9]) = 0;  t(3) = t(3) + 30;  t(9) = t(9) + 4;  raw([3 9]) = 900;  t(7) = t(7) - 60;  okv(7) = 0;  raw(7) = 900;
keep = true(20, 1);  keep(12) = false;
rows = [t, (0:19).', okv, zeros(20, 1), zeros(20, 1), 1792 * ones(20, 1), raw, 5 * ones(20, 1)];  rows = rows(keep, :);
r = soft_frame_count(rows, struct('detected', 19, 'dec_max', 40), per);
c = r.ok == 16 && r.junk == 1 && r.phat == 20 && r.mat == 2 && r.late_ms == 40 && strcmp(r.chber_on, 'ok') && ...
    abs(r.chber - 20 / 1792) < 1e-12 && r.chber_n == 16 && abs(r.ok_pct - 80) < 1e-9 && abs(r.det_pct - 90) < 1e-9;
T(end + 1) = add('tong hop: tre <= dec_max khong bat nham; som 60 ms = bat nham + mat; BER mem chi khung dung', c, cnt_str(r));
rows(:, 3) = 0;
r = soft_frame_count(rows, struct('detected', 19), per);
T(end + 1) = add('tong hop: khong co khung CRC dung -> bat nham NaN, dung 0 %', isnan(r.junk) && r.ok_pct == 0 && ...
                 r.phat >= 19, cnt_str(r));
rows(:, 6) = 224;  rows(:, 3) = 1;
r = soft_frame_count(rows, [], per);
T(end + 1) = add('tong hop: luot cung -> BER kenh tren moi dong F; thieu dong dung g -> phat hien NaN, det_pct van co', ...
                 strcmp(r.chber_on, 'all') && r.chber_n == 19 && isnan(r.detected) && abs(r.det_pct - 95) < 1e-9, cnt_str(r));
% 150 o nhip, 20 khung that mat, 20 bat nham lech nhip (som 200 ms): detected 150 / phat 150 = 100 % che khung mat
t = 1000 + per * (0:149).';  im = (5:7:138).';  okv = ones(150, 1);  okv(im) = 0;  t(im) = t(im) - 200;
rows = [t, mod((0:149).', 50), okv, zeros(150, 2), 224 * ones(150, 1), 20 * ones(150, 1), NaN(150, 1)];
r = soft_frame_count(rows, struct('detected', 150), per);
T(end + 1) = add('tong hop: mat 20 + bat nham 20 / 150 -> det_pct 86,7 % < 95 % (bi canh bao)', r.mat == 20 && ...
                 r.junk == 20 && r.phat == 150 && r.det_pct < 95 && abs(r.det_pct - 100 * 130 / 150) < 1e-9, ...
                 sprintf('%s, det_pct %.1f %%', cnt_str(r), r.det_pct));

% ---- mat dau / cuoi luot (opt nhu test_soft: seq_len 50, frames 150, det_min 95) ----
o9 = struct('frames', 150, 'det_min', 95);  os = o9;  os.seq_len = 50;      % 09/12 phat bang run_tx: khong co seq_len
[rows, sm] = g_run(f09, 'stopped: 0 OK, 1 CRC errors');               % FEC, rmin 2000: 1 dong F
r = soft_frame_count(rows, sm, 410, o9);
T(end + 1) = add('09/12 FEC rmin 2000 (1 dong F): luot thieu -> bi loai du det_pct 100 %', r.rows == 1 && r.short && ~r.use && ...
                 r.det_pct == 100, use_str(r));
[rows, sm] = g_run(f09, 'stopped: 23 OK, 127 CRC errors');
r = soft_frame_count(rows, sm, 410, o9);
T(end + 1) = add('09/12 REP2 A 0,2: det_pct 98,0 %, khong bi loai', ~r.short && r.use && isnan(r.mat_dau) && ...
                 abs(r.det_pct - 100 * 144 / 147) < 1e-9, use_str(r));
sl = (0:149).';  t = 2000 + per * sl;                                 % khung that: o nhip sl, seq = mod(sl, 50)
fr = @(t, sl, okv) [t, mod(sl, 50), okv, zeros(numel(t), 2), 224 * ones(numel(t), 1), 20 * ones(numel(t), 1), NaN(numel(t), 1)];
rows = fr(t(1:140), sl(1:140), ones(140, 1));
rows = sortrows([rows; fr(t(10:14:136) + 200, 77 * ones(10, 1), zeros(10, 1))]);   % 10 bat nham giua hai khung
r = soft_frame_count(rows, struct('detected', 150), per, os);
T(end + 1) = add('tong hop: 150 dong F co 10 bat nham, khong mat khung -> KHONG bi loai', r.rows == 150 && r.junk == 10 && ...
                 r.mat == 0 && r.phat == 140 && r.mat_dau == 0 && r.use, use_str(r));
rows = fr(t + 15 * per, sl + 15, ones(150, 1));  rows(1:3, 3) = 0;  rows(1:3, 2) = [200; 9; 77];     % 3 khung dau giai hong
r = soft_frame_count(rows, struct('detected', 150), per, os);
T(end + 1) = add('tong hop: mat 15 khung dau, sau do du 150 dong -> mat 15, phat 165, det_pct 90,9 %, bi loai', r.mat == 15 && ...
                 r.mat_dau == 15 && r.phat == 165 && abs(r.det_pct - 100 * 150 / 165) < 1e-9 && ~r.short && ~r.use, use_str(r));
r = soft_frame_count(rows, struct('detected', 150), per, o9);
T(end + 1) = add('tong hop: cung luot do, khong truyen seq_len -> khong cong mat dau', r.mat == 0 && r.phat == 150 && ...
                 isnan(r.mat_dau) && r.use, use_str(r));
rows(:, 3) = 0;
r = soft_frame_count(rows, struct('detected', 150), per, os);
T(end + 1) = add('tong hop: khong co khung CRC dung -> mat dau NaN, khong cong', isnan(r.mat_dau) && r.mat == 0 && r.phat == 150, use_str(r));
% be 17/12: test_ltf / test_nb phat tu seq 0 voi cung trinh tu play -> g nhu test_soft -> mat_dau phai = 0
d17 = fullfile(here, 'data', 'rev4_20261217');
fl = [dir(fullfile(d17, '*_g_LTF_3a_*.csv')); dir(fullfile(d17, '*_g_LTF_3b_*.csv')); dir(fullfile(d17, '*_g_LTF_3c_*.csv')); ...
      dir(fullfile(d17, '*_g_NB*_khongtone.csv'))];
md = NaN(1, numel(fl));  ds = '';
for i = 1:numel(fl)
    m = regexp(fl(i).name, '_tx(\d)_', 'tokens', 'once');  if isempty(m), M = 0; else, M = str2double(m{1}); end
    Pm = ofdm_params(M);
    r = soft_frame_count(readmatrix(fullfile(d17, fl(i).name)), [], 1000 * (Pm.N + Pm.CP) * Pm.frame_syms / Pm.fsb + 150, ...
                         struct('seq_len', 50));
    md(i) = r.mat_dau;  ds = sprintf('%s%d+%d/%d ', ds, r.mat_dau, r.mat - r.mat_dau, r.phat);
    if ~isempty(r.warn), ds = [ds '(' r.warn ') ']; end %#ok<AGROW>
end
T(end + 1) = add('17/12 LTF_3a/3b/3c, NB*_khongtone: mat_dau = 0', numel(fl) == 8 && all(md == 0), ...
                 sprintf('%d file, dau+giua/phat: %s', numel(fl), ds));

%% 5. GUI replay
if opt.gui
    f40 = fullfile(tmp, 'uart_rev40.log');
    fid = fopen(f40, 'w');  fprintf(fid, '%s\n', L{:});  fclose(fid);
    g = gui_replay(f40, tmp);
    c = g.S.soft == 0 && g.S.clamp == 0 && strcmp(g.S.rev, '4.0') && contains(g.cnt, 'giải mã TB 3.1 / max 8.0 ms') && ...
        any(contains(g.fr.ftype, 'REP2 mềm')) && any(contains(g.fr.ftype, 'FEC cứng'));
    T(end + 1) = add('GUI replay rev 4.0: rev, soft/clamp theo lenh S/K, loai "REP2 mềm", thoi gian giai', c, ...
                     sprintf('rev %s soft %g clamp %g | %s', g.S.rev, g.S.soft, g.S.clamp, g.cnt));
    g = gui_replay(lg, tmp);
    c = isnan(g.S.soft) && ~any(contains(g.fr.ftype, {'mềm', 'cứng'})) && ~contains(g.cnt, 'giải mã');
    T(end + 1) = add('GUI replay log rev 3.9: khong co truong mem', c, sprintf('rev %s, %d dong khung | %s', g.S.rev, ...
                     numel(g.fr.ftype), g.cnt));
end

fprintf('\n================ test_soft_tools: PASS/FAIL ================\n');
for i = 1:numel(T), fprintf('%-74s %-5s %s\n', T(i).name, ifs(T(i).ok, 'PASS', 'FAIL'), T(i).detail); end
fprintf('==> %s\n', ifs(all([T.ok]), 'TAT CA PASS', 'CO MUC FAIL'));
end

%% ----------------------------------------------------------------------
function [rows, sm] = g_run(f, stopline)
% dong F + dong dung cua luot g ket thuc bang stopline trong uart.log (nhu rx_log: rows [x.row, x.erased])
L = splitlines(fileread(f));
e = find(strncmp(L, stopline, numel(stopline)), 1);
s = find(strcmp(strtrim(L(1:e)), '> g'), 1, 'last');
rows = zeros(0, 8);  sm = struct();
for i = s:e
    [k, x] = app_parse_line(L{i});
    if strcmp(k, 'frame'), rows(end + 1, :) = [x.row, x.erased]; end %#ok<AGROW>
    if strcmp(k, 'stopped'), sm = x; end
end
end

function s = use_str(r)
s = sprintf('%d dong F, phat %g, mat %g (dau %g), bat nham %g, det_pct %.1f %%, thieu %d, dung duoc %d', r.rows, r.phat, r.mat, ...
            r.mat_dau, r.junk, r.det_pct, r.short, r.use);
end

function s = cnt_str(r, c0)
s = sprintf('phat hien %g, dung %d, phat %g, mat %g, bat nham %g, dung %.1f %%, BER %.3g (%s)', r.detected, r.ok, ...
            r.phat, r.mat, r.junk, r.ok_pct, r.chber, r.chber_on);
if nargin > 1, s = sprintf('%s | classify_frames: real %d, junk %d', s, c0.real, c0.junk); end
end

function L = log40()
% dong UART dung dinh dang printf cua sw/ofdm33_app.c rev 4.0 (gia lap mot phien ngan)
L = {'OFDM33 RX app rev 4.0 (Dec 19 2026 13:46:00)  (I2S 0xa0000000, DMA bits 0xa0010000 raw 0xa0040000, GPIO 0xa0020000/0xa0030000)', ...
     '--- OFDM 33 kHz RX (ZCU104) ---', ...
     ' h help   s status   n noise->rmin   l level (33 kHz tone)   d raw dump', ...
     ' S soft decision on/off (8-bit lambda + soft Viterbi; needs bitstream rev 5)', ...
     ' K clamp of the soft values at 4 x median |lambda| on/off (default on)', ...
     'sync frames 0, demap frames 0, I2S drops 0, last CFO +0.00 Hz', ...
     'gain_shift 4  ch L  sync_en 0  thr 180 (0.70)  toffs 0  bb_shift 2  rmin 1000  test 1  fec 2  agc 0  nb 1  ltf 0  verbose 0  soft 1  clamp 1  pl 5', ...
     '> g', ...
     'Receiving... (any key = stop)  rmin 1000  gain_shift 4  TEST MODE', ...
     'FEC REP2 (rate 1/2 + x2 frequency repetition, erasure Viterbi)', ...
     'SOFT ON (8-bit lambda, soft Viterbi, clamp 4 x median, hard fallback)', ...
     'F,t_ms,seq,crc_ok,cfo_hz,bit_err,bytes,raw_err', ...
     'F,512,0,1,+0.12,0,1792,150,12', ...
     'F,922,1,1,+0.11,0,1792,201,30', ...
     'F,1332,2,0,+0.10,40,1792,400,90', ...
     'F,1742,3,1,+0.10,0,1792,57', ...
     'stopped: 3 OK, 1 CRC errors | detected 4, demapped 4, I2S drops 0 | soft 3, hard 0 | decode avg 4.21 ms, max 9.87 ms', ...
     'test: 40 bit errors / 2112 bits, BER 1.89e-02, frames with errors 1 of 4', ...
     'fec: 808 channel bit errors corrected / 7168 coded bits, channel BER 1.13e-01', ...
     'level: last peak 600, max 700 of 2048, crest 2.7 | gain_shift 4, rmin 1000, auto off, 0 gain change(s)', ...
     '> k', 'test mode off (MATLAB run_tx.m: S.mode = ''test'')', ...
     '> g', ...
     'Receiving... (any key = stop)  rmin 1000  gain_shift 4', ...
     'FEC REP2 (rate 1/2 + x2 frequency repetition, erasure Viterbi)', ...
     'SOFT ON (8-bit lambda, soft Viterbi, clamp 4 x median, hard fallback)', ...
     '(compact display: ''v'' in the menu shows text per frame and AGC info)', ...
     '[OK ] t 512 ms seq 0/3 len 50 CFO +0.12 Hz bytes 1792  fixed 150  erased 12  soft', ...
     '[OK ] t 922 ms seq 1/3 len 50 CFO +0.11 Hz bytes 1792  fixed 210  (FEC frame)  hard', ...
     '[BAD] t 1332 ms seq 0/0 len 0 CFO +0.10 Hz bytes 1792  fixed 400  erased 90  soft', ...
     '[OK ] t 1742 ms seq 2/3 len 50 CFO +0.10 Hz bytes 224', ...
     'stopped: 3 OK, 1 CRC errors | detected 4, demapped 4, I2S drops 0 | soft 1, hard 1 | decode avg 3.10 ms, max 8.02 ms', ...
     'level: last peak 600, max 700 of 2048, crest 2.7 | gain_shift 4, rmin 1000, auto off, 0 gain change(s)', ...
     '> S', 'soft mode off (hard bits, as rev 3.9)', ...
     '> K', 'soft clamp off', '> '};
end

function g = gui_replay(f, tmp)
h = ofdm33_gui('replay', f, 'speed', Inf, 'datadir', tmp);
t = tic;
while ~h.isDone() && toc(t) < 120, pause(0.2); end
pause(0.5);
g = h.state();
fr = fullfile(g.sessdir, 'frames.csv');
g.fr = struct('ftype', {{}});
if exist(fr, 'file')
    x = readtable(fr, 'TextType', 'string', 'Delimiter', ',');
    if any(strcmp(x.Properties.VariableNames, 'ftype')), g.fr.ftype = cellstr(x.ftype); end
end
close(h.fig);
end

function [ok, d] = dma_check(~)
% 2 khung REP2 + 1 khung FEC qua ofdm_soft_q gia (lambda = +-60 theo bit kenh, nhieu nho) va ban cung 224 byte
P = ofdm_params();  M = ofdm_rep2_map(); %#ok<NASGU>
rng(3);
inf2 = @() rinfo(55);  inf1 = @() rinfo(111);
cw = {ofdm_rep2_frame(inf2()), ofdm_rep2_frame(inf2()), ofdm_fec_frame(inf1())};
raw = zeros(0, 1, 'uint8');  rawh = zeros(0, 1, 'uint8');
for i = 1:3
    x = reshape(mod(floor(double(cw{i}(:)) * 2.^(-(0:7))), 2).', [], 1);
    b = double(xor(x, P.whiten));                                   % bit kenh (da lam trang) nhu PL
    lam = round(60 * (1 - 2 * b) + 25 * randn(1792, 1));  lam = min(max(lam, -127), 127);
    raw = [raw; typecast(int8(lam), 'uint8')]; %#ok<AGROW>
    hb = double(lam < 0);
    rawh = [rawh; uint8(reshape(hb, 8, []).' * (2.^(0:7)).')]; %#ok<AGROW>
end
s = evalc('r = ofdm_decode_dma(raw, 2, struct(''soft'', true));');
h = evalc('q = ofdm_decode_dma(rawh, 2);');
ok = numel(r) == 3 && all([r.crc_ok]) && isequal([r.ftype], [2 2 1]) && all(strcmp({r.path}, 'soft')) && ...
     numel(q) == 3 && isequal([q.ftype], [2 2 1]);
d = sprintf('mem: %d khung, CRC %s, loai %s | cung: %d khung, CRC %s', numel(r), mat2str([r.crc_ok]), mat2str([r.ftype]), ...
            numel(q), mat2str([q.crc_ok]));
if isempty(s) || isempty(h), d = [d ' (khong in)']; end
end

function [ok, d] = rxref_check()
P = ofdm_params();  rng(7);
S = struct('amp', 0.9, 'gap_ms', 50, 'preroll_ms', 100, 'repeat', 1, 'papr_clip_db', 7, 'fc', P.fc);
pl = [ofdm_rep2_payloads('test', 12, P); ofdm_fec_payloads('test', 12, P)];
y = ofdm_tx_signal(pl, P, S);
f0 = 33190;  tau = 7.5 / f0;  n = numel(y);  nf = 2^nextpow2(n);          % kenh 2 tia co ho (test_rep2)
fr = (0:nf - 1).' / nf * P.fs;  fr(fr > P.fs / 2) = fr(fr > P.fs / 2) - P.fs;
yc = real(ifft(fft(y, nf) .* (1 + 0.75 * exp(-2j * pi * fr * tau))));  yc = yc(1:n);
pw = mean(yc(abs(y) > 0).^2);
ok = true;  d = '';
for snr = [9 14]
    x = yc + sqrt(pw / 10^(snr / 10) * (P.fs / 2) / 4000) * randn(n, 1);
    rs = ofdm_rx_ref(x, P, 'passband', struct('fec', 2, 'soft', 8));
    rh = ofdm_rx_ref(x, P, 'passband', struct('fec', 2));
    ns = sum([rs.crc_ok]);  nh = sum([rh.crc_ok]);
    ok = ok && numel(rs) == numel(rh) && ns >= nh && all(isfield(rs, {'lam', 'path'})) && ...
         sum(strcmp({rs([rs.crc_ok]).path}, 'soft')) >= ns - 2;
    if snr == 14, ok = ok && ns == 24; end
    d = sprintf('%sSNR %d dB: mem %d / cung %d khung dung (24); ', d, snr, ns, nh);
end
end

function info = rinfo(n)
u = floor(256 * rand(1, n - 2));  c = crc16_ccitt(u);  info = uint8([u, floor(c / 256), mod(c, 256)]);
end

function s = ifs(c, a, b), if c, s = a; else, s = b; end, end

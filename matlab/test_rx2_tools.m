function T = test_rx2_tools(opt)
% TEST_RX2_TOOLS  Kiem thu cong cu MATLAB voi UART cua app rev 4.1 ... 4.3 (RX2), khong can board (docs/CLAUDE_TASK_RX2.md pha C).
%   T = test_rx2_tools()        chay tat ca, in bang PASS/FAIL (~1 phut)
%   opt.gui (true)              phat lai log 4.3 qua ofdm33_gui('replay')
%   Log 4.3 lay tu bo gia lap (app_sim_build.m, app_sim -run): dung cac dong app that in ra.
%   1. app_parse_line: dong s, X, tag rx2 [x<n>], "rx2: ..." khi dung g, "RX2 ...", "# RX2 ...", bang help
%   2. app_rev_detect: 4.3 tu banner, 4.1 khi khong co banner (4.1 ... 4.3 in y het nhau); gui_preset_for theo rev
%   3. parse_g_uart: che do test (rows / xrows / summary khop dong dung g), van ban (khung RX2 khong vao khung PL),
%      doc tung dong = doc mot lan
%   4. rx2_slot_count: ca tong hop (khung sau dong X cuoi, bat nham, khung PL truoc dong X dau, lech dong ho, khong co X), +-2 m/s
%   5. ofdm33_gui: loai '... rx2', o RX2 / gop theo lenh R / C, runs.csv chi dem khung PL, preset theo rev
%   File tam: tempdir/test_rx2_tools.
if nargin < 1, opt = struct(); end
if ~isfield(opt, 'gui'), opt.gui = true; end
tmp = fullfile(tempdir, 'test_rx2_tools');
if exist(tmp, 'dir') ~= 7, mkdir(tmp); end
T = struct('name', {}, 'ok', {}, 'detail', {});
add = @(n, c, s) struct('name', n, 'ok', logical(c), 'detail', s);

[exe, B] = app_sim_build();
sim = @(a) simrun(B.pre, exe, a);
Lt = sim('-run akr6000~eg test rep2 0.022 60');             % test: PL thay mot phan, RX2 thay het
Lx = sim('-run r6000~eg text rep2 0.01 3');                 % van ban, A yeu: chi RX2, co cong cac lan phat
Lm = sim('-run r6000~g text rep2 0.022 2');                 % van ban, PL va RX2 xen ke; loai dang chon FEC -> co tag loai
Lk = sim('-run hsRsCsRCsRkg test fec 0.05 3');              % lenh R / C, roi g voi RX2 tat
Lv = cell(1, 2);  vel = [2 -2];                             % chuyen dong +-2 m/s (tu app 4.2: RX2 do +-48 Hz)
for i = 1:2, Lv{i} = sim(sprintf('-run akr6000~eg test rep2 0.0125 40 150 1 %g', vel(i))); end

%% 1. parser
P = cellfun(@parse, [Lt, Lx, Lm, Lk]);
st = P(strcmp({P.k}, 'status'));
r2 = arrayfun(@(p) p.v.rx2, st);  cb = arrayfun(@(p) p.v.comb, st);
T(end + 1) = add('dong s: rx2, comb, pl, soft (R, C, R+C)', isequal(r2, [1 1 1 1 1 0 0 1]) && isequal(cb, [1 1 1 1 1 1 0 1]) && ...
                 all(arrayfun(@(p) p.v.pl == 5 && p.v.soft == 1, st)), sprintf('rx2 %s comb %s', mat2str(r2), mat2str(cb)));
se = P(strcmp({P.k}, 'set'));  f = arrayfun(@(p) {sprintf('%s=%g', p.v.field, dbl(p.v.value))}, se);
f = f(startsWith(f, {'rx2', 'comb'}));
T(end + 1) = add('RX2 ON / off, RX2 combining ON / off -> set rx2 / comb', isequal(f, {'rx2=1', 'rx2=1', 'rx2=1', 'rx2=0', ...
                 'comb=0', 'rx2=1', 'comb=1', 'rx2=0'}), strjoin(f, ' '));
[k, v] = app_parse_line('X,13196,10,1,+2.72,0,0.66,113,7.0,2,0,1,28');
T(end + 1) = add('dong X -> xrow 12 cot', strcmp(k, 'xrow') && isequal(v.row, [13196 10 1 2.72 0 0.66 113 7 2 0 1 28]), k);
[k, v] = app_parse_line('X,13196,-1,0,+2.72,-1,0.66,-1,-1.5,2,-1,1,128');
k2 = app_parse_line('X,t_ms,seq,ok,cfo_hz,bit_err,M,chan_err,snr_db,type,how,ncomb,ms');  k3 = app_parse_line('X,1319');
T(end + 1) = add('dong X hong, dong tieu de X, dong X bi cat', strcmp(k, 'xrow') && v.row(3) == 0 && strcmp(k2, 'xhdr') && ...
                 strcmp(k3, 'other'), [k ' ' k2 ' ' k3]);
s4 = {'[OK ] t 14223 ms seq 0/12 len 50 CFO +0.74 Hz bytes 0  fixed 364  rx2 x2', ...
      '[OK ] t 9635 ms seq 3/12 len 50 CFO +2.45 Hz bytes 0  fixed 351  (REP2 frame)  rx2', ...
      '[OK ] t    9635 ms seq   3/12 len  50 CFO  +2.45 Hz  bytes 1792  "abc  rx2"  fixed 351', ...    % verbose, khung PL
      '[OK ] t 512 ms seq 0/3 len 50 CFO +0.12 Hz bytes 1792  fixed 150  erased 12  soft'};
w = cell(1, 4);  for i = 1:4, [~, w{i}] = app_parse_line(s4{i}); end
c = isequal(cellfun(@(x) x.rx2, w), [true true false false]) && isequaln(cellfun(@(x) x.ncomb, w), [2 1 NaN NaN]) && ...
    isequal(cellfun(@(x) x.fixed, w), [364 351 351 150]) && strcmp(w{2}.ftype, 'REP2') && strcmp(w{3}.text, 'abc  rx2') && ...
    strcmp(w{4}.path, 'soft');
T(end + 1) = add('tag rx2 [x<n>]: fixed, loai, van ban; khung PL khong co rx2', c, '');
i = find(strcmp({P.k}, 'rx2_stop'));  z = P(i(1)).v;
T(end + 1) = add('rx2: ... khi dung g', numel(i) == 3 && z.n == 60 && z.overrun == 0 && z.max >= z.avg && z.max > 0, ...
                 sprintf('%d khung, %d dung, %d PL khong co, max %g ms', z.n, z.ok, z.only, z.max));
n4 = {'# rx2: init 37 ms', '# RX2 is off in this run: it needs ltf 0 (now 4)', '# RX2 stopped: no raw samples', ...
      '# rx2 bad frame t 9120 ms CFO +1.0 Hz M 0.61 snr -1.0 dB'};
wh = cell(1, 4);  vv = zeros(1, 4);  for i = 1:4, [~, x] = app_parse_line(n4{i}); wh{i} = x.what; vv(i) = x.val; end
T(end + 1) = add('# rx2 / # RX2 ... -> rx2_note', isequal(wh, {'init', 'off', 'stopped', 'bad'}) && isequaln(vv, [37 4 NaN 9120]), strjoin(wh, ','));
un = [Lt, Lx, Lm, Lk];  un = unique(un(strcmp({P.k}, 'other') & contains(un, {'rx2', 'RX2', 'X,'})));
T(end + 1) = add('khong con dong rx2 nao thanh "other"', isempty(un), strjoin(un, ' | '));

%% 2. rev
s1 = app_rev_detect([], Lt);  no = @(L) L(~contains(L, 'OFDM33 RX app rev'));
s2 = app_rev_detect([], no(Lt));  s3 = app_rev_detect([], Lx(find(startsWith(Lx, 'Receiving')) + 2:end));
s4 = app_rev_detect([], {' R second receiver RX2 on/off (raw baseband on the A53, FEC / REP2 frames, ltf 0; default on)'});
T(end + 1) = add('app_rev_detect: 4.3 (banner), 4.1 (khong banner / chi phan g / chi help)', strcmp(s1.rev, '4.3') && ...
                 all(strcmp({s2.rev, s3.rev, s4.rev}, '4.1')) && s1.exact && ~s2.exact && strcmp(s2.src, 'rx2'), strjoin({s1.src, s2.src, s3.src, s4.src}, ' '));

rv = {'4.3', '4.1', '4.10', '5.0', '4.0', '3.9', '3.6-3.7', '<3.2', ''};
pr = cellfun(@(x) gui_preset_for(x), rv);
K = gui_preset_keys(struct('gain', 7, 'agc', 1, 'test', 0, 'ltf', 0, 'ch', 'L'), pr(1));       % board vua bat, app 4.3
T(end + 1) = add('gui_preset_for: tu 4.1 gain 7 rmin 10500, cu hon gain 4 rmin 1000', isequal([pr.gain], [7 7 7 7 4 4 4 4 4]) && ...
                 isequal([pr.rmin], [10500 * ones(1, 4), 1000 * ones(1, 5)]) && isequal(K, {'a', []; 'k', []; 'r', 10500; 's', []}), strjoin(K(:, 1).', ' '));

%% 3. parse_g_uart
G = parse_g_uart(strjoin(Lt, newline));  sm = G.summary;
c = size(G.xrows, 1) == sm.rx2_n && sum(G.xrows(:, 3)) == sm.rx2_ok && sum(G.rows(:, 3)) == sm.ok && ...
    size(G.rows, 1) == sm.ok + sm.bad && all(G.rows(:, 6) == 1792) && sm.drops == 0 && ~isnan(sm.ber) && ~isnan(sm.chber);
T(end + 1) = add('che do test: so dong F / X khop dong dung g', c, sprintf('PL %d/%d, RX2 %d/%d', sum(G.rows(:, 3)), size(G.rows, 1), ...
                 sum(G.xrows(:, 3)), size(G.xrows, 1)));
G1 = parse_g_uart({});  for i = 1:numel(Lt), G1 = parse_g_uart(Lt(i), G1); end
T(end + 1) = add('doc tung dong = doc mot lan', isequaln(G, G1), '');
G = parse_g_uart(Lx);  sm = G.summary;
c = isempty(G.rows) && size(G.xrows, 1) == sm.rx2_only && all(G.xrows(:, 3) == 1) && all(G.xrows(:, 9) == 2) && ...
    sum(G.xrows(:, 11) > 1) == sm.rx2_comb && all(isnan(G.xrows(:, 8)));
T(end + 1) = add('van ban A 0,01: khung RX2 vao xrows, khung PL = 0', c, sprintf('%d khung RX2, %d nho cong', size(G.xrows, 1), sm.rx2_comb));
G = parse_g_uart(Lm);  sm = G.summary;
c = size(G.rows, 1) == sm.ok + sm.bad && ~isempty(G.rows) && size(G.xrows, 1) == sm.rx2_only && sm.rx2_only > 0 && all(G.xrows(:, 9) == 2);
T(end + 1) = add('van ban A 0,022: PL va RX2 dem rieng', c, sprintf('PL %d, chi RX2 %d', size(G.rows, 1), size(G.xrows, 1)));
G = parse_g_uart(Lk);
T(end + 1) = add('RX2 tat: khong co dong X, summary.rx2_n = NaN', isempty(G.xrows) && isnan(G.summary.rx2_n) && size(G.rows, 1) == 3, '');

%% 4. rx2_slot_count
per = 510;  kk = (0:19).';  t0 = 5003;
X = [t0 + per * kk, kk, ones(20, 1), zeros(20, 2), 0.6 * ones(20, 1), 100 * ones(20, 1), 3 * ones(20, 1), 2 * ones(20, 1), zeros(20, 1), ones(20, 1), 30 * ones(20, 1)];
F = [t0 + per * kk + 5, kk, ones(20, 1), zeros(20, 2), 1792 * ones(20, 1), 100 * ones(20, 1), NaN(20, 1)];
r = rx2_slot_count(F, X, per, struct('frames', 20));
T(end + 1) = add('o nhip: 20 khung ca hai dung', r.sent == 20 && r.pl_ok == 20 && r.rx_ok == 20 && r.junk == 0 && isempty(r.warn), cs(r));
X2 = X(1:18, :);  X2(5, 3) = 0;  X2(5, 7) = -1;  X2(9, :) = [];          % mat dong X hai khung cuoi, X o 4 hong, o 8 khong co X
F2 = F;  F2(3, :) = [];  F2(6, 3) = 0;  F2(6, 1) = F2(6, 1) + 200;        % PL mat o 2; o 6 CRC sai den tre 205 ms
F2 = [F2; t0 + per * 10 + 300, 9, 0, 0, 40, 1792, 900, NaN; t0 - 2000 + 100, 9, 0, 0, 40, 1792, 900, NaN];   % hai lan bat nham
r = rx2_slot_count(F2, X2, per, struct('frames', 20));
c = r.sent == 18 && r.f_after == 2 && r.pl_seen == 17 && r.pl_ok == 16 && r.rx_seen == 17 && r.rx_ok == 16 && r.junk == 2 && ...
    r.pl_only == 2 && r.rx_only == 2 && abs(r.chber - 100 / 1792) < 1e-12;
T(end + 1) = add('o nhip: bo khung sau dong X cuoi, bat nham, PL dung ma RX2 sai', c, cs(r));
r = rx2_slot_count(F, X(3:end, :), per, struct('frames', 20));
T(end + 1) = add('o nhip: 2 khung PL truoc dong X dau -> canh bao, khong phai bat nham', r.f_before == 2 && r.junk == 0 && r.sent == 18 && ...
                 ~isempty(r.warn), cs(r));
kk = (0:199).';  X3 = repmat(X(1, :), 200, 1);  X3(:, 1) = round(t0 + per * (1 + 200e-6) * kk);  X3 = [X3; X3(end, :) + [200, zeros(1, 11)]];
r = rx2_slot_count(zeros(0, 8), X3, per, struct('frames', 200));
T(end + 1) = add('o nhip: dong ho lech 200 ppm / 200 khung, 1 dong X lech nhip', r.sent == 200 && r.rx_ok == 200 && r.x_junk == 1 && ...
                 r.pl_ok == 0, sprintf('%s, T %.3f ms', cs(r), r.T));
r = rx2_slot_count(F, zeros(0, 12), per, struct('frames', 20));
T(end + 1) = add('o nhip: khong co dong X', r.sent == 20 && r.pl_ok == 20 && r.rx_ok == 0 && isnan(r.junk) && ~isempty(r.warn), cs(r));

for i = 1:2                                                  % chu ky khung nhan duoc = 510 * 1500 / (1500 + v)
    G = parse_g_uart(Lv{i});  r = rx2_slot_count(G.rows, G.xrows, per * 1500 / (1500 + vel(i)), struct('frames', 40));
    f0 = median(G.xrows(G.xrows(:, 3) == 1, 4));
    T(end + 1) = add(sprintf('o nhip o %+g m/s: RX2 thay va giai duoc, lech tan 22 Hz moi m/s', vel(i)), r.sent == 40 && r.rx_ok >= 38 && ...
                     r.x_junk == 0 && isempty(r.warn) && abs(f0 - 22 * vel(i)) < 3, sprintf('%s, %+.1f Hz', cs(r), f0)); %#ok<AGROW>
end

%% 5. GUI
if opt.gui
    g = replay(Lt, tmp, 'test');  z = parse_g_uart(Lt);  sm = z.summary;
    nx = sum(contains(g.ftype, 'REP2 rx2'));
    c = strcmp(g.S.rev, '4.3') && g.S.rx2 == 1 && g.S.comb == 1 && nx == sm.rx2_n && numel(g.ftype) == nx + size(z.rows, 1) && ...
        contains(g.cnt, sprintf('RX2 %d/%d đúng', sm.rx2_ok, sm.rx2_n)) && startsWith(g.frames_tile, sprintf('%d/', sm.ok)) && ...
        g.nrun(1) == size(z.rows, 1) && g.nrun(2) == sm.ok;
    T(end + 1) = add('GUI che do test: dong X trong bang, o + runs.csv chi dem PL', c, sprintf('%s | %s', g.frames_tile, g.cnt));
    g = replay(Lx, tmp, 'vanban');  sm = parse_g_uart(Lx).summary;
    c = sum(strcmp(g.ftype, 'REP2 rx2 x2')) + sum(strcmp(g.ftype, 'REP2 rx2 x3')) == sm.rx2_comb && numel(g.ftype) == sm.rx2_only && ...
        startsWith(g.frames_tile, sprintf('%d/', sm.rx2_only)) && g.nrun(1) == 0 && any(contains(g.uart, '>>> message complete'));
    T(end + 1) = add('GUI van ban: khung "REP2 rx2 [x<n>]", runs.csv khung PL = 0', c, sprintf('%s | %s', g.frames_tile, g.cnt));
    g = replay(Lk, tmp, 'phim');
    T(end + 1) = add('GUI lenh R / C: o RX2 tat, gop bat; g khong co khung rx2', g.S.rx2 == 0 && g.S.comb == 1 && ...
                     ~any(contains(g.ftype, 'rx2')) && ~contains(g.cnt, 'RX2'), g.cnt);
    g4 = replay(strrep(Lk, 'app rev 4.3', 'app rev 4.0'), tmp, 'rev40');
    T(end + 1) = add('GUI Preset be theo rev app: 4.3 gain 7 rmin 10500, 4.0 gain 4 rmin 1000', isequal([g.preset.gain g.preset.rmin], [7 10500]) && ...
                     isequal([g4.preset.gain g4.preset.rmin], [4 1000]), sprintf('rev %s | rev %s', g.S.rev, g4.S.rev));
end

fprintf('\n================ test_rx2_tools: PASS/FAIL ================\n');
for i = 1:numel(T), fprintf('%-74s %-5s %s\n', T(i).name, ifs(T(i).ok, 'PASS', 'FAIL'), T(i).detail); end
fprintf('==> %s\n', ifs(all([T.ok]), 'TAT CA PASS', 'CO MUC FAIL'));
end

%% ----------------------------------------------------------------------
function L = simrun(pre, exe, a)
[st, out] = system(sprintf('%s"%s" %s', pre, exe, a));
assert(st == 0, 'app_sim loi: %s', out(1:min(end, 300)));
L = regexp(out, '\r?\n', 'split');
end

function p = parse(ln)
[k, v] = app_parse_line(ln);  p = struct('k', k, 'v', v);
end

function x = dbl(x), if ischar(x), x = NaN; end, end

function s = cs(r)
s = sprintf('phat %g, PL %d/%d, RX2 %d/%d, bat nham %g, PL>RX2 %d, RX2>PL %d, sau %d, truoc %d', r.sent, r.pl_ok, r.pl_seen, r.rx_ok, ...
            r.rx_seen, r.junk, r.pl_only, r.rx_only, r.f_after, r.f_before);
end

function g = replay(L, tmp, name)
f = fullfile(tmp, ['uart_rev43_' name '.log']);
fid = fopen(f, 'w');  fprintf(fid, '%s\n', L{:});  fclose(fid);
h = ofdm33_gui('replay', f, 'speed', Inf, 'datadir', tmp);
t = tic;
while ~h.isDone() && toc(t) < 120, pause(0.2); end
pause(0.5);
try, h.export(fullfile(tmp, ['gui_' name '.png'])); catch, end
g = h.state();  close(h.fig);
g.ftype = {};  g.nrun = [NaN NaN];
x = readtable(fullfile(g.sessdir, 'frames.csv'), 'TextType', 'string', 'Delimiter', ',');
if ~isempty(x), g.ftype = cellstr(x.ftype).'; end
r = dir(fullfile(g.sessdir, 'runs.csv'));                               % phat lai: runs.csv trong thu muc phien
if ~isempty(r), y = readtable(fullfile(r.folder, r.name), 'Delimiter', ',');  g.nrun = [y.n_frames(end), y.crc_ok(end)]; end
end

function s = ifs(c, a, b), if c, s = a; else, s = b; end, end

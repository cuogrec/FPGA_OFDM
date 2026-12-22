function T = test_app_sim(opt)
% TEST_APP_SIM  Chay nguyen sw/ofdm33_app.c tren bo gia lap sw/tools/app_sim (docs/CLAUDE_TASK_RX2.md muc B8).
%   T = test_app_sim()      dich, chay moi bai thu, in bang PASS/FAIL (khoang 10-20 giay). App 4.1: 19/19, app 4.0: 3/19
%   opt.tests ({})          chi chay cac bai nay, vd {'weak', 'agc'} ({} = tat ca)
%   opt.verbose (false)     in ca UART cua app (app_sim -v)
%   opt.cc ('')             trinh dich C ('' = tu tim, xem rx2_host_build)
%   opt.app ('')            file app khac ('' = sw/ofdm33_app.c)
%
%   app_patched.c = app voi ba phep thay ghi o dau app_sim.c (dong ho cntpct_el0 / cntfrq_el0, them app_sim_cost.h);
%   phep nao khong gap dung 1 cho thi bao loi. File tam: tempdir/app_sim. Bai thu nam trong app_sim_tests.h.
if nargin < 1, opt = struct(); end
d = struct('tests', {{}}, 'verbose', false, 'cc', '', 'app', '');
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
root = fileparts(fileparts(mfilename('fullpath')));
sim = fullfile(root, 'sw', 'tools', 'app_sim');
if isempty(opt.app), opt.app = fullfile(root, 'sw', 'ofdm33_app.c'); end
tmp = fullfile(tempdir, 'app_sim');
if exist(tmp, 'dir') ~= 7, mkdir(tmp); end
T = struct('name', {}, 'ok', {}, 'detail', {});

%% app_patched.c
a = strrep(fileread(opt.app), sprintf('\r\n'), newline);
a = put(a, '__asm__ volatile ("mrs %0, cntpct_el0" : "=r" (cnt));', 'cnt = sim_cnt();');
a = put(a, '__asm__ volatile ("mrs %0, cntfrq_el0" : "=r" (frq));', 'frq = 100000000ULL;');
inc = '#include "app_sim_cost.h"';
has_rx2 = contains(a, 'RX2_END');
if has_rx2
    L = strsplit(a, newline);
    k = find(contains(L, 'RX2_END'));
    assert(isscalar(k), 'RX2_END co %d cho trong app, can dung 1', numel(k));
    a = strjoin([L(1:k), {inc}, L(k + 1:end)], newline);
else                                                       % app 4.0: chua co khoi RX2, bo phat gia lap can no
    c = ['static void cmd_run(void)' newline];
    a = put(a, c, [inc newline c]);
    copyfile(fullfile(root, 'docs', 'rx2', 'rx2_block.c'), fullfile(tmp, 'rx2_block.inc'));
end
fid = fopen(fullfile(tmp, 'app_patched.c'), 'w');  fwrite(fid, a, 'char');  fclose(fid);

%% dich
B = rx2_host_build(struct('cc', opt.cc, 'cc_only', true));
exe = fullfile(tmp, 'app_sim.exe');
if exist(exe, 'file') == 2, delete(exe); end
[st, out] = system(sprintf('%s"%s" -O2 -std=gnu99 -Wall -Wno-unused-function -I"%s" -I"%s" -I"%s" -o "%s" "%s" -lm', B.pre, B.cc, ...
                           tmp, fullfile(sim, 'stub'), sim, exe, fullfile(sim, 'app_sim.c')));
assert(st == 0, 'Bien dich app_sim loi:\n%s', strtrim(out));
if ~isempty(strtrim(out)), fprintf('Canh bao khi dich:\n%s\n', strtrim(out)); end
T(end + 1) = struct('name', 'dich app tren PC, -Wall', 'ok', isempty(strtrim(out)), 'detail', '');

%% chay
v = '';  if opt.verbose, v = ' -v'; end
if isempty(opt.tests)
    [st, out] = system(sprintf('%s"%s"%s', B.pre, exe, v));
    fprintf('%s\n', strtrim(out));
    r = regexp(out, '==> app_sim: (\d+) of (\d+) tests passed', 'tokens', 'once');
    if isempty(r), r = {'0', '?'}; end
    T(end + 1) = struct('name', 'bo gia lap', 'ok', st == 0 && strcmp(r{1}, r{2}), 'detail', sprintf('%s/%s bai dat', r{1}, r{2}));
else
    for t = cellstr(opt.tests(:)).'
        [st, out] = system(sprintf('%s"%s"%s %s', B.pre, exe, v, t{1}));
        fprintf('%s\n', strtrim(out));
        T(end + 1) = struct('name', t{1}, 'ok', st == 0, 'detail', sprintf('ma thoat %d', st)); %#ok<AGROW>
    end
end
fprintf('\n================ test_app_sim: PASS/FAIL ================\n');
for i = 1:numel(T)
    r = 'FAIL';  if T(i).ok, r = 'PASS'; end
    fprintf('%-40s %-5s %s\n', T(i).name, r, T(i).detail);
end
if all([T.ok]), fprintf('==> TAT CA PASS\n'); else, fprintf('==> CO MUC FAIL\n'); end
end

%% ----------------------------------------------------------------------
function a = put(a, old, new)
n = numel(strfind(a, old));
assert(n == 1, 'Phep thay cua app_sim gap %d cho, can dung 1: %s', n, strtrim(old));
a = strrep(a, old, new);
end

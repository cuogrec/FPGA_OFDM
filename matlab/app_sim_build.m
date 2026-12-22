function [exe, B, out] = app_sim_build(opt)
% APP_SIM_BUILD  Dich nguyen sw/ofdm33_app.c voi bo gia lap sw/tools/app_sim (test_app_sim.m, chay kho test_rx2.m).
%   [exe, B, out] = app_sim_build()    exe: tempdir/app_sim/app_sim.exe;  out: canh bao cua trinh dich ('' = khong co)
%                                      chay: system([B.pre '"' exe '" -run akr6000~eg test rep2 0.0125 150'])
%   opt.cc ('')     trinh dich C ('' = tu tim, xem rx2_host_build)
%   opt.app ('')    file app khac ('' = sw/ofdm33_app.c)
%   opt.dir ('')    thu muc dich ('' = tempdir/app_sim)
%
%   app_patched.c = app voi ba phep thay ghi o dau app_sim.c (dong ho cntpct_el0 / cntfrq_el0, them app_sim_cost.h);
%   phep nao khong gap dung 1 cho thi bao loi.
if nargin < 1, opt = struct(); end
d = struct('cc', '', 'app', '', 'dir', '');
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
root = fileparts(fileparts(mfilename('fullpath')));
sim = fullfile(root, 'sw', 'tools', 'app_sim');
if isempty(opt.app), opt.app = fullfile(root, 'sw', 'ofdm33_app.c'); end
tmp = opt.dir;  if isempty(tmp), tmp = fullfile(tempdir, 'app_sim'); end
if exist(tmp, 'dir') ~= 7, mkdir(tmp); end

%% app_patched.c
a = strrep(fileread(opt.app), sprintf('\r\n'), newline);
a = put(a, '__asm__ volatile ("mrs %0, cntpct_el0" : "=r" (cnt));', 'cnt = sim_cnt();');
a = put(a, '__asm__ volatile ("mrs %0, cntfrq_el0" : "=r" (frq));', 'frq = 100000000ULL;');
inc = '#include "app_sim_cost.h"';
if contains(a, 'RX2_END')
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
end

%% ----------------------------------------------------------------------
function a = put(a, old, new)
n = numel(strfind(a, old));
assert(n == 1, 'Phep thay cua app_sim gap %d cho, can dung 1: %s', n, strtrim(old));
a = strrep(a, old, new);
end

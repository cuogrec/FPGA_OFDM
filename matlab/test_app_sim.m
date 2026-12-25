function T = test_app_sim(opt)
% TEST_APP_SIM  Chay nguyen sw/ofdm33_app.c tren bo gia lap sw/tools/app_sim (docs/CLAUDE_TASK_RX2.md muc B8).
%   T = test_app_sim()      dich, chay moi bai thu, in bang PASS/FAIL (khoang 10-20 giay). App 4.3: 22/22, app 4.2: 21/22
%   opt.tests ({})          chi chay cac bai nay, vd {'weak', 'agc'} ({} = tat ca)
%   opt.verbose (false)     in ca UART cua app (app_sim -v)
%   opt.cc ('')             trinh dich C ('' = tu tim, xem rx2_host_build)
%   opt.app ('')            file app khac ('' = sw/ofdm33_app.c)
%
%   Dich bang app_sim_build.m (dung chung voi chay kho cua test_rx2.m). File tam: tempdir/app_sim.
%   Bai thu nam trong sw/tools/app_sim/app_sim_tests.h.
if nargin < 1, opt = struct(); end
d = struct('tests', {{}}, 'verbose', false, 'cc', '', 'app', '');
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
root = fileparts(fileparts(mfilename('fullpath')));
if isempty(opt.app), opt.app = fullfile(root, 'sw', 'ofdm33_app.c'); end
T = struct('name', {}, 'ok', {}, 'detail', {});
[exe, B, out] = app_sim_build(struct('cc', opt.cc, 'app', opt.app));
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

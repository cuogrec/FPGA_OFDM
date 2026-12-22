function B = rx2_host_build(opt)
% RX2_HOST_BUILD  Dich sw/tools/rx2_host.c (bo thu thu hai RX2) tren PC. Dung chung: test_rx2_host, rx2_offline.
%   B = rx2_host_build()         dich neu nguon da doi, khong thi dung lai file chay cu
%   opt.cc ('')                  trinh dich C ('' = tu tim nhu test_soft_dec: CC, gcc tren PATH, MinGW trong Vitis)
%   opt.force (false)            luon dich lai
%   opt.block ('auto')           khoi RX2 lay tu dau: 'auto' = app neu da co, chua co thi docs/rx2/rx2_block.c;
%                                'app' | 'docs' = bat buoc nguon do
%   opt.cc_only (false)          chi tim trinh dich, khong trich / dich gi: B co .cc va .pre (test_app_sim dung)
%   B: .exe .pre (lenh dat PATH cho DLL cua MinGW) .cc .block_src ('app' | 'docs') .same_as_docs (khoi = ban mau)
%      .warn (canh bao cua trinh dich, '' neu khong co hoac khong dich lai) .built
%
%   -Wno-unused-function: khoi FEC co ham ma rx2_host khong goi (frame_decode, fec_test_biterr, ...).
%   Khong chep ma nguon: fec_block.inc = crc16() + FEC_BEGIN..FEC_END cua sw/ofdm33_app.c, rx2_block.inc = RX2_BEGIN..
%   RX2_END. File tam: tempdir/rx2_host.
if nargin < 1, opt = struct(); end
d = struct('cc', '', 'force', false, 'block', 'auto', 'cc_only', false);
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
[B.cc, why] = find_cc(opt.cc);
assert(~isempty(B.cc), 'Khong co trinh dich C: %s', why);
B.pre = '';
if ~isempty(fileparts(B.cc)), B.pre = sprintf('set "PATH=%s;%%PATH%%" && ', fileparts(B.cc)); end
if opt.cc_only, return; end
root = fileparts(fileparts(mfilename('fullpath')));
tmp = fullfile(tempdir, 'rx2_host');
if exist(tmp, 'dir') ~= 7, mkdir(tmp); end

%% trich nguon
L = lines_of(fullfile(root, 'sw', 'ofdm33_app.c'));
i1 = find(contains(L, 'FEC_BEGIN'), 1);  i2 = find(contains(L, 'FEC_END'), 1);
j1 = find(startsWith(L, 'static u16 crc16('), 1);  j2 = j1 + find(strcmp(L(j1 + 1:end), '}'), 1);
assert(~isempty(i1) && ~isempty(i2) && ~isempty(j1) && ~isempty(j2), 'Khong tim thay FEC_BEGIN/FEC_END/crc16 trong ofdm33_app.c');
fec = [L(j1:j2), {''}, L(i1:i2)];
app = rx2_block(L);
doc = rx2_block(lines_of(fullfile(root, 'docs', 'rx2', 'rx2_block.c')));
switch opt.block
    case 'auto', use_app = ~isempty(app);
    case 'app',  use_app = true;
    case 'docs', use_app = false;
    otherwise,   error('opt.block: auto | app | docs');
end
if use_app, blk = app;  B.block_src = 'app';  else, blk = doc;  B.block_src = 'docs'; end
assert(~isempty(blk), 'Khong thay khoi RX2_BEGIN..RX2_END (nguon: %s)', B.block_src);
B.same_as_docs = isequal(blk, doc);

%% dich
hsrc = fileread(fullfile(root, 'sw', 'tools', 'rx2_host.c'));
B.exe = fullfile(tmp, 'rx2_host.exe');  B.warn = '';  B.built = false;
new = {'fec_block.inc', strjoin(fec, newline); 'rx2_block.inc', strjoin(blk, newline); 'rx2_host.c', hsrc; 'cc.txt', B.cc};
chg = opt.force || exist(B.exe, 'file') ~= 2;
for i = 1:size(new, 1)
    p = fullfile(tmp, new{i, 1});
    chg = chg || exist(p, 'file') ~= 2 || ~strcmp(fileread(p), new{i, 2});
end
if ~chg, return; end
if exist(B.exe, 'file') == 2, delete(B.exe); end          % dich loi thi khong con file chay cu
for i = 1:size(new, 1)
    fid = fopen(fullfile(tmp, new{i, 1}), 'w');  fwrite(fid, new{i, 2}, 'char');  fclose(fid);
end
[st, out] = system(sprintf('%s"%s" -O2 -std=c99 -Wall -Wno-unused-function -I"%s" "%s" -o "%s" -lm', B.pre, B.cc, tmp, fullfile(tmp, 'rx2_host.c'), B.exe));
assert(st == 0, 'Bien dich rx2_host loi:\n%s', strtrim(out));
B.warn = strtrim(out);  B.built = true;
end

%% ----------------------------------------------------------------------
function L = lines_of(p)
assert(exist(p, 'file') == 2, 'Khong thay file %s', p);
L = regexp(fileread(p), '\r?\n', 'split');
end

function b = rx2_block(L)
a = find(contains(L, 'RX2_BEGIN') & startsWith(L, '/*'), 1);
z = find(contains(L, 'RX2_END') & startsWith(L, '/*'), 1);
if isempty(a) || isempty(z), b = {}; else, b = L(a:z); end
end

function [cc, why] = find_cc(cc)
why = '';
if ~isempty(cc), return; end
c = {getenv('CC'), 'gcc'};
pat = {'C:\Xilinx2\Vitis\*\tps\mingw\*\win64.o\nt\bin\gcc.exe', 'C:\Xilinx\Vitis\*\tps\mingw\*\win64.o\nt\bin\gcc.exe'};
for i = 1:numel(pat)
    l = dir(pat{i});
    for k = numel(l):-1:1, c{end + 1} = fullfile(l(k).folder, l(k).name); end %#ok<AGROW>
end
for i = 1:numel(c)
    if isempty(c{i}), continue; end
    [st, ~] = system(sprintf('"%s" --version', c{i}));
    if st == 0, cc = c{i}; return; end
end
cc = '';  why = 'dat opt.cc hoac bien moi truong CC';
end

function T = test_soft_dec(opt)
% TEST_SOFT_DEC  Kiem thu bo giai mem cua app rev 4.0 (docs/CLAUDE_TASK_SOFT.md pha C muc 7).
%   T = test_soft_dec()                   chay tat ca, in bang PASS/FAIL
%   opt.channels ({'awgn','ho','be'})  opt.snr ([2 4 6 8 10 12 16])  opt.nfr (6: khung moi loai, moi diem)
%   opt.cc ('')  trinh dich C ('' = tu tim nhu test_rep2: gcc tren PATH, MinGW trong Vitis)
%
%   Khung: ben_sim('lamgen') -- khung khong ma / FEC / REP2 qua kenh (awgn, ho, be), bo thu ofdm_rx_ref,
%   lambda 8 bit = mo hinh bit-exact pha A ofdm_soft_q(FFT nguyen, SOFT_SH 16, 'nrmf'), nhu DMA rev 5.
%   1. ofdm_soft_decode (MATLAB, mo hinh app) giai mem = viterbi() cua ben_sim (mo phong pha A, S0q / R2sqk4)
%      tren moi khung giai bang duong mem cung loai (co / khong kep).
%   2. Bit-exact: frame_decode_soft() cua sw/ofdm33_app.c (trich crc16 + FEC_BEGIN..FEC_END, dich tren PC
%      bang sw/tools/soft_decode_host.c) = ofdm_soft_decode.m: loai, CRC, nraw, nerase, duong (soft/hard),
%      muc kep, 224 byte ra. Moi khung 2 ban ghi (expect = loai that + kep; expect ngau nhien, kep ngau
%      nhien) + khung nhieu xung (kep co tac dung), khung toan 0 / bao hoa.
%   3. Ti le khung dung: mem (app 4.0) vs cung (app 3.9, ofdm_frame_decode tren bit dau) theo SNR.
%   Thoi gian giai tren PC (chi de tham khao; thoi gian that tren A53 in o dong dung lenh g).
%   File tam: tempdir/test_soft_dec.
if nargin < 1, opt = struct(); end
d = struct('channels', {{'awgn', 'ho', 'be'}}, 'snr', [2 4 6 8 10 12 16], 'nfr', 6, 'cc', '', 'seed', 5);
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
here = fileparts(mfilename('fullpath'));
tmp = fullfile(tempdir, 'test_soft_dec');
if exist(tmp, 'dir') ~= 7, mkdir(tmp); end
T = struct('name', {}, 'ok', {}, 'detail', {});
add = @(n, c, s) struct('name', n, 'ok', logical(c), 'detail', s);

fprintf('Tao khung lambda (ben_sim lamgen: %s, SNR %s dB, %d khung/loai/diem)...\n', ...
        strjoin(opt.channels, '/'), mat2str(opt.snr), opt.nfr);
F = ben_sim('lamgen', struct('channels', {opt.channels}, 'snr', opt.snr, 'nfr', opt.nfr));
rng(opt.seed, 'twister');

%% ban ghi: (expect, clamp, lambda)
R = struct('ex', {}, 'cl', {}, 'lam', {}, 'fi', {});
for i = 1:numel(F)
    R(end + 1) = struct('ex', F(i).type, 'cl', 1, 'lam', F(i).lam, 'fi', i); %#ok<AGROW>
    R(end + 1) = struct('ex', randi(3) - 1, 'cl', randi(2) - 1, 'lam', F(i).lam, 'fi', i); %#ok<AGROW>
end
nimp = 0;
for i = find([F.type] > 0 & [F.snr] >= 8)              % nhieu xung: 1-3 doan 20-60 bit kenh bao hoa
    l = double(F(i).lam);
    for j = 1:randi(3)
        a = randi(1792 - 60);  n = 20 + randi(40);  l(a + (1:n)) = 127 * sign(randn(n, 1));
    end
    R(end + 1) = struct('ex', F(i).type, 'cl', 1, 'lam', int8(l), 'fi', i); %#ok<AGROW>
    R(end + 1) = struct('ex', F(i).type, 'cl', 0, 'lam', int8(l), 'fi', i); %#ok<AGROW>
    nimp = nimp + 1;
end
R(end + 1) = struct('ex', 1, 'cl', 1, 'lam', zeros(1792, 1, 'int8'), 'fi', 0);
R(end + 1) = struct('ex', 2, 'cl', 1, 'lam', int8(127 * sign(randn(1792, 1))), 'fi', 0);
R(end + 1) = struct('ex', 2, 'cl', 0, 'lam', int8(-127 * ones(1792, 1)), 'fi', 0);

%% 1 + MATLAB tham chieu
ref = cell(numel(R), 1);  nchk = 0;  nbad1 = 0;
for i = 1:numel(R)
    g = ofdm_soft_decode(R(i).lam, R(i).ex, R(i).cl);
    ref{i} = g;
    fi = R(i).fi;
    if fi > 0 && F(fi).type > 0 && strcmp(g.path, 'soft') && g.ftype == F(fi).type && isequal(R(i).lam, F(fi).lam)
        if R(i).cl, rb = F(fi).ref1; else, rb = F(fi).ref0; end
        nchk = nchk + 1;  nbad1 = nbad1 + ~isequal(g.info(:), rb(:));
    end
end
T(end + 1) = add('Giai mem ofdm_soft_decode = viterbi() ben_sim (S0q / R2sq, kep k4 / khong)', nbad1 == 0 && nchk > 0, ...
                 sprintf('%d/%d khung trung', nchk - nbad1, nchk));

%% 2 bit-exact C
[cc, why] = find_cc(opt.cc);
host_us = NaN;
if isempty(cc)
    T(end + 1) = add('Bit-exact frame_decode_soft() C = ofdm_soft_decode.m', false, ['khong co trinh dich C: ' why]);
else
    [c, detail, host_us] = bitexact(cc, here, tmp, R, ref);
    T(end + 1) = add('Bit-exact frame_decode_soft() C (app rev 4.0) = ofdm_soft_decode.m', c, detail);
end

%% 3 mem vs cung
P = ofdm_params();
types = {'S0 (FEC)', 'R2s (REP2)'};
fprintf('\nTi le khung dung (expect = loai that, kep bat) -- mem app 4.0 / cung app 3.9:\n');
fprintf('%-6s %-11s', 'kenh', 'loai');  fprintf('%9d', opt.snr);  fprintf('   (SNR dB)\n');
gain_ok = true;  ns = 0;  nh = 0;
for ic = 1:numel(opt.channels)
    for t = 1:2
        fprintf('%-6s %-11s', opt.channels{ic}, types{t});
        for s = opt.snr
            idx = find([F.type] == t & [F.snr] == s & strcmp({F.channel}, opt.channels{ic}));
            okS = 0;  okH = 0;
            for i = idx
                g = ofdm_soft_decode(F(i).lam, t, true);
                okS = okS + (g.crc_ok && g.ftype == t && isequal(g.info(:), F(i).info(:)));
                hb = xor(double(F(i).lam) < 0, P.whiten);
                dh = uint8(reshape(double(hb), 8, []).' * (2.^(0:7)).').';
                h = ofdm_frame_decode(dh, t);
                okH = okH + (h.crc_ok && h.ftype == t && isequal(h.info(:), F(i).info(:)));
            end
            fprintf('   %2d/%-2d', okS, okH);  ns = ns + okS;  nh = nh + okH;
        end
        fprintf('\n');
    end
end
gain_ok = gain_ok && ns >= nh;
T(end + 1) = add('Mem >= cung (tong khung dung tren moi kenh/SNR)', gain_ok, sprintf('mem %d, cung %d khung', ns, nh));

fprintf('\n================ test_soft_dec: PASS/FAIL ================\n');
for i = 1:numel(T), fprintf('%-70s %-5s %s\n', T(i).name, ifs(T(i).ok, 'PASS', 'FAIL'), T(i).detail); end
if ~isnan(host_us), fprintf('Thoi gian giai tren PC: %.0f us/khung trung binh (tham khao)\n', host_us); end
fprintf('So ban ghi: %d (khung %d, nhieu xung %d)\n', numel(R), numel(F), nimp);
fprintf('==> %s\n', ifs(all([T.ok]), 'TAT CA PASS', 'CO MUC FAIL'));
end

%% ----------------------------------------------------------------------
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

function [ok, detail, us] = bitexact(cc, here, tmp, R, ref)
us = NaN;
src = fileread(fullfile(here, '..', 'sw', 'ofdm33_app.c'));
L = regexp(src, '\r?\n', 'split');
i1 = find(contains(L, 'FEC_BEGIN'), 1);  i2 = find(contains(L, 'FEC_END'), 1);
j1 = find(startsWith(L, 'static u16 crc16('), 1);  j2 = j1 + find(strcmp(L(j1 + 1:end), '}'), 1);
assert(~isempty(i1) && ~isempty(i2) && ~isempty(j1), 'Khong tim thay FEC_BEGIN/FEC_END/crc16 trong ofdm33_app.c');
inc = [L(j1:j2), {''}, L(i1:i2)];
fid = fopen(fullfile(tmp, 'fec_block.inc'), 'w');  fprintf(fid, '%s\n', inc{:});  fclose(fid);
hsrc = fullfile(here, '..', 'sw', 'tools', 'soft_decode_host.c');
exe = fullfile(tmp, 'soft_decode_host.exe');
if exist(exe, 'file'), delete(exe); end
ccdir = fileparts(cc);
pre = '';
if ~isempty(ccdir), pre = sprintf('set "PATH=%s;%%PATH%%" && ', ccdir); end
[st, out] = system(sprintf('%s"%s" -O2 -std=c99 -Wall -I"%s" "%s" -o "%s"', pre, cc, tmp, hsrc, exe));
if st ~= 0, ok = false; detail = ['bien dich loi: ' strtrim(out)]; return; end
n = numel(R);
B = zeros(n, 1794, 'uint8');
for i = 1:n, B(i, :) = [uint8(R(i).ex), uint8(R(i).cl), typecast(int8(R(i).lam(:)).', 'uint8')]; end
fb = fullfile(tmp, 'frames.bin');
fid = fopen(fb, 'wb');  fwrite(fid, B.', 'uint8');  fclose(fid);
[st, out] = system(sprintf('%s"%s" "%s"', pre, exe, fb));
if st ~= 0, ok = false; detail = ['chay loi: ' strtrim(out)]; return; end
ln = regexp(strtrim(out), '\r?\n', 'split');
if numel(ln) ~= n + 1, ok = false; detail = sprintf('C tra %d dong, can %d', numel(ln), n + 1); return; end
tt = sscanf(ln{end}, 'T %d %f');  us = tt(2) / tt(1);
nbad = 0;  cnt = zeros(3, 2);  npath = [0 0];  ncl = 0;
for i = 1:n
    tk = sscanf(ln{i}, '%d %d %d %d %d %d %s');
    g = ref{i};
    p = zeros(1, 224);  p(1:numel(g.info)) = double(g.info);
    m = tk(1) == g.ftype && tk(2) == g.crc_ok && tk(3) == nan2m1(g.nraw) && tk(4) == nan2m1(g.nerase) && ...
        tk(5) == strcmp(g.path, 'soft') && tk(6) == g.clip && strcmp(char(tk(7:end).'), sprintf('%02x', p));
    if ~m && nbad < 3, fprintf('  lech ban ghi %d: C "%s" | MATLAB %d %d %d %d %s %d\n', i, ln{i}(1:min(40, end)), ...
                              g.ftype, g.crc_ok, nan2m1(g.nraw), nan2m1(g.nerase), g.path, g.clip); end
    nbad = nbad + ~m;
    cnt(g.ftype + 1, 1 + g.crc_ok) = cnt(g.ftype + 1, 1 + g.crc_ok) + 1;
    if g.crc_ok, npath(1 + strcmp(g.path, 'soft')) = npath(1 + strcmp(g.path, 'soft')) + 1; end
    ncl = ncl + (g.clip >= 0 && g.clip < 127);
end
ok = nbad == 0;
detail = sprintf('%d/%d ban ghi khop (CRC dung: khong ma %d, FEC %d, REP2 %d; sai %d; dung qua mem %d, cung %d; kep < 127: %d)', ...
                 n - nbad, n, cnt(1, 2), cnt(2, 2), cnt(3, 2), sum(cnt(:, 1)), npath(2), npath(1), ncl);
end

function v = nan2m1(x), if isnan(x), v = -1; else, v = x; end, end
function s = ifs(c, a, b), if c, s = a; else, s = b; end, end

function T = test_rep2(opt)
% TEST_REP2  Kiem thu khung rep2 (lap x2 theo tan so, app rev 3.9) -- docs/CLAUDE_TASK_BEN.md giai doan 2.
%   T = test_rep2()                      chay tat ca, in bang PASS/FAIL
%   opt.chain (true)   phan 3: chuoi thong dai ofdm_tx_signal -> kenh co ho + nhieu -> ofdm_rx_ref
%   opt.nfr (40)       so khung moi diem SNR o phan 3;  opt.snr ([8 10 12 14 16 18])
%   opt.cc ('')        trinh dich C cho phan 2 ('' = tu tim: gcc tren PATH, MinGW trong Vitis)
%   opt.n_bitexact (900) so khung o phan 2
%
%   1. Ma hoa / giai ma: khung rep2 sach giai dung (sua 0, xoa 0); hong mot ban sao -> xoa, van dung;
%      bang lap: hai ban sao o song mang i va i + 28, cung symbol, cung I/Q; song anh.
%   2. Bit-exact: frame_decode() cua sw/ofdm33_app.c (trich khoi FEC_BEGIN..FEC_END, dich tren PC bang
%      sw/tools/frame_decode_host.c) = ofdm_frame_decode.m tren cung khung (3 loai, nhieu muc loi,
%      loai thu truoc 0/1/2): loai, CRC, bit sua, bit xoa, 224 byte ra.
%   3. Chuoi: ofdm_rep2_payloads / ofdm_fec_payloads ('test') -> ofdm_tx_signal (96 kHz, cat dinh nhu
%      run_tx) -> kenh thong dai co ho ~-17 dB tai 33,19 kHz (2 tia, tre 0,226 ms) + nhieu (SNR trong
%      bang nhu run_tx) -> ofdm_rx_ref(..., struct('fec', ...)). FER rep2 vs FEC theo SNR.
%   4. Khung cu: khong ma va FEC van giai nhu truoc (ofdm_rx_ref mac dinh, ofdm_fec_unframe).
%   File tam: tempdir/test_rep2 (khong ghi vao matlab/data).
if nargin < 1, opt = struct(); end
d = struct('chain', true, 'nfr', 40, 'snr', [8 10 12 14 16 18], 'cc', '', 'n_bitexact', 900, 'seed', 3);
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
P = ofdm_params();
here = fileparts(mfilename('fullpath'));
tmp = fullfile(tempdir, 'test_rep2');
guard_datadir(tmp, 'test_rep2');
if exist(tmp, 'dir') ~= 7, mkdir(tmp); end
rng(opt.seed, 'twister');
T = struct('name', {}, 'ok', {}, 'detail', {});
add = @(n, c, s) struct('name', n, 'ok', logical(c), 'detail', s);

%% 1. ma hoa / giai ma
M = ofdm_rep2_map();
n1 = M.pos1 - 1;  n2 = M.pos2 - 1;
c = numel(unique([n1; n2])) == 1792 && all(n2 - n1 == 56) && all(mod(n1, 112) < 56);
T(end + 1) = add('Bang lap: song anh, ban sao i / i+28 cung symbol, cung I/Q', c, ...
                 sprintf('%d vi tri', numel(unique([n1; n2]))));
ok = true;  ok2 = true;  ne = [];  n300 = 0;
for t = 1:50
    b = floor(256 * rand(1, 53));  v = crc16_ccitt(b);
    info = uint8([b, floor(v / 256), mod(v, 256)]);
    cod = ofdm_rep2_frame(info);
    [q, okc, nr, nz] = ofdm_rep2_unframe(cod);
    ok = ok && okc && isequal(q, info) && nr == 0 && nz == 0;
    % hong MOT ban sao cua 200 bit ma ngau nhien (22 %) -> 200 bit xoa, van giai dung
    x = bytes2bits(cod);  k = randperm(896, 200);  sel = rand(1, 200) > 0.5;
    pos = [M.pos1(k(sel)); M.pos2(k(~sel))];  x(pos) = 1 - x(pos);
    [q, okc, nr, nz] = ofdm_rep2_unframe(bits2bytes(x));
    ok2 = ok2 && okc && isequal(q, info) && nr == 0 && nz == 200;  ne(end + 1) = nz; %#ok<AGROW>
    % 300 bit xoa (33 %, gan gioi han cua ma): chi dem so khung giai dung
    x = bytes2bits(cod);  k = randperm(896, 300);  x(M.pos1(k)) = 1 - x(M.pos1(k));
    [q, okc] = ofdm_rep2_unframe(bits2bytes(x));  n300 = n300 + (okc && isequal(q, info));
end
T(end + 1) = add('Khung sach: giai dung, sua 0, xoa 0 (50 khung)', ok, '');
T(end + 1) = add('Hong 1 ban sao cua 200/896 bit ma: xoa = 200, van dung (50 khung)', ok2, ...
                 sprintf('xoa %d..%d; voi 300 bit xoa (33 %%): %d/50 khung dung', min(ne), max(ne), n300));
% 2 ban sao cung sai (khong xoa duoc) o 20 bit ma -> Viterbi sua, nraw = 20
x = bytes2bits(cod);  k = randperm(896, 20);  x([M.pos1(k); M.pos2(k)]) = 1 - x([M.pos1(k); M.pos2(k)]);
[q, okc, nr, nz] = ofdm_rep2_unframe(bits2bytes(x));
T(end + 1) = add('Ca 2 ban sao sai o 20 bit ma: Viterbi sua (sua 20, xoa 0)', okc && isequal(q, info) && nr == 20 && nz == 0, ...
                 sprintf('sua %d, xoa %d', nr, nz));

%% 2. bit-exact voi C cua app
[cc, why] = find_cc(opt.cc);
if isempty(cc)
    T(end + 1) = add('Bit-exact C (app) = MATLAB', false, ['khong co trinh dich C: ' why]);
else
    [c, detail] = bitexact(cc, here, tmp, P, opt.n_bitexact);
    T(end + 1) = add('Bit-exact frame_decode() C (app rev 3.9) = ofdm_frame_decode.m', c, detail);
end

%% 4. khung cu
[c, detail] = old_frames(P);
T(end + 1) = add('Khung cu (khong ma, FEC) giai nhu truoc', c, detail);

%% 3. chuoi thong dai
if opt.chain
    [c, detail, F] = chain(P, opt);
    T(end + 1) = add('Chuoi: rep2 giai dung o SNR cao, loi it hon FEC tren kenh co ho', c, detail);
    T(end).fer = F;
end

fprintf('\n================ test_rep2: PASS/FAIL ================\n');
for i = 1:numel(T), fprintf('%-66s %-5s %s\n', T(i).name, ifs(T(i).ok, 'PASS', 'FAIL'), T(i).detail); end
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

function [ok, detail] = bitexact(cc, here, tmp, P, n)
app = fullfile(here, '..', 'sw', 'ofdm33_app.c');
src = fileread(app);
L = regexp(src, '\r?\n', 'split');
i1 = find(contains(L, 'FEC_BEGIN'), 1);  i2 = find(contains(L, 'FEC_END'), 1);
j1 = find(startsWith(L, 'static u16 crc16('), 1);  j2 = j1 + find(strcmp(L(j1 + 1:end), '}'), 1);
assert(~isempty(i1) && ~isempty(i2) && ~isempty(j1), 'Khong tim thay FEC_BEGIN/FEC_END/crc16 trong ofdm33_app.c');
inc = [L(j1:j2), {''}, L(i1:i2)];
fid = fopen(fullfile(tmp, 'fec_block.inc'), 'w');  fprintf(fid, '%s\n', inc{:});  fclose(fid);
hsrc = fullfile(here, '..', 'sw', 'tools', 'frame_decode_host.c');
exe = fullfile(tmp, 'frame_decode_host.exe');
if exist(exe, 'file'), delete(exe); end
ccdir = fileparts(cc);
pre = '';
if ~isempty(ccdir), pre = sprintf('set "PATH=%s;%%PATH%%" && ', ccdir); end
[st, out] = system(sprintf('%s"%s" -O2 -std=c99 -Wall -I"%s" "%s" -o "%s"', pre, cc, tmp, hsrc, exe));
if st ~= 0, ok = false; detail = ['bien dich loi: ' strtrim(out)]; return; end
% khung thu: 3 loai, nhieu muc loi + chum loi tren mot ban sao (pha-dinh theo song mang)
er = [0 0.002 0.01 0.03 0.06 0.1 0.15 0.25];
F = zeros(n, 225, 'uint8');  ref = cell(n, 1);
for i = 1:n
    t = mod(i - 1, 3);  ex = randi(3) - 1;
    switch t
        case 0
            b = floor(256 * rand(1, 222));  v = crc16_ccitt(b);  d = uint8([b, floor(v / 256), mod(v, 256)]);
        case 1
            b = floor(256 * rand(1, 109));  v = crc16_ccitt(b);  d = ofdm_fec_frame(uint8([b, floor(v / 256), mod(v, 256)]));
        case 2
            b = floor(256 * rand(1, 53));   v = crc16_ccitt(b);  d = ofdm_rep2_frame(uint8([b, floor(v / 256), mod(v, 256)]));
    end
    x = bytes2bits(d);
    e = er(randi(numel(er)));
    x = xor(x, rand(1792, 1) < e);
    if rand < 0.4                                    % chum: 1-6 song mang lien nhau hong o moi symbol
        sc = randi(56) + (0:randi(6) - 1);  sc = sc(sc <= 56) - 1;
        for s = 0:15, k = 112 * s + [2 * sc, 2 * sc + 1] + 1;  x(k) = rand(numel(k), 1) < 0.5; end
    end
    d = bits2bytes(x);
    F(i, :) = [uint8(ex), d];
    ref{i} = ofdm_frame_decode(d, ex);
end
fb = fullfile(tmp, 'frames.bin');
fid = fopen(fb, 'wb');  fwrite(fid, F.', 'uint8');  fclose(fid);
[st, out] = system(sprintf('%s"%s" "%s"', pre, exe, fb));
if st ~= 0, ok = false; detail = ['chay loi: ' strtrim(out)]; return; end
ln = regexp(strtrim(out), '\r?\n', 'split');
if numel(ln) ~= n, ok = false; detail = sprintf('C tra %d dong, can %d', numel(ln), n); return; end
nbad = 0;  cnt = zeros(3, 2);
for i = 1:n
    tk = sscanf(ln{i}, '%d %d %d %d %s');
    g = ref{i};
    p = zeros(1, 224);
    switch g.ftype
        case 0, p = double(g.info);
        otherwise, p(1:numel(g.info)) = double(g.info);
    end
    ph = sprintf('%02x', p);
    cnr = tk(3);  cne = tk(4);
    m = tk(1) == g.ftype && tk(2) == g.crc_ok && isequaln(cnr, nan2m1(g.nraw)) && isequaln(cne, nan2m1(g.nerase)) && ...
        strcmp(char(tk(5:end).'), ph);
    nbad = nbad + ~m;
    cnt(g.ftype + 1, 1 + g.crc_ok) = cnt(g.ftype + 1, 1 + g.crc_ok) + 1;
end
ok = nbad == 0;
detail = sprintf('%d/%d khung khop (loai/CRC dung: khong ma %d, FEC %d, REP2 %d; CRC sai %d)', n - nbad, n, ...
                 cnt(1, 2), cnt(2, 2), cnt(3, 2), sum(cnt(:, 1)));
end

function v = nan2m1(x), if isnan(x), v = -1; else, v = x; end, end

function [ok, detail] = old_frames(P)
% khung khong ma va FEC: ofdm_rx_ref mac dinh = nhu cu (CRC khung khong ma); ofdm_frame_decode nhan dung loai
S = struct('amp', 0.9, 'gap_ms', 50, 'preroll_ms', 100, 'repeat', 1, 'papr_clip_db', Inf, 'fc', P.fc);
pu = ofdm_test_payloads(4, P);  pf = ofdm_fec_payloads('test', 4, P);  pr = ofdm_rep2_payloads('test', 4, P);
y = ofdm_tx_signal([pu; pf; pr], P, S);
r = ofdm_rx_ref(y, P, 'passband');
a = ofdm_rx_ref(y, P, 'passband', struct('fec', 1));
ok = numel(r) == 12 && all([r(1:4).crc_ok]) && ~any([r(5:12).crc_ok]) && numel(a) == 12 && all([a.crc_ok]) && ...
     isequal([a.ftype], [0 0 0 0 1 1 1 1 2 2 2 2]);
for k = 5:8, [~, okf] = ofdm_fec_unframe(r(k).bytes); ok = ok && okf; end
detail = sprintf('mac dinh: CRC %s; fec=1: loai %s', mat2str(double([r.crc_ok])), mat2str([a.ftype]));
end

function [ok, detail, F] = chain(P, opt)
% chuoi thong dai, kenh 2 tia co ho tai 33,19 kHz
S = struct('amp', 0.9, 'gap_ms', 50, 'preroll_ms', 100, 'repeat', 1, 'papr_clip_db', 7, 'fc', P.fc);
f0 = 33190;  tau = 7.5 / f0;  a = 0.75;               % ho tai f0 (tau f0 = 7,5), cac ho khac cach 4,4 kHz
types = {'FEC', 'REP2'};
F = zeros(numel(opt.snr), 2);
for it = 1:2
    if it == 1, pl = ofdm_fec_payloads('test', opt.nfr, P); else, pl = ofdm_rep2_payloads('test', opt.nfr, P); end
    y = ofdm_tx_signal(pl, P, S);
    n = numel(y);  nf = 2^nextpow2(n);
    fr = (0:nf - 1).' / nf * P.fs;  fr(fr > P.fs / 2) = fr(fr > P.fs / 2) - P.fs;
    H = 1 + a * exp(-2j * pi * fr * tau);
    yc = real(ifft(fft(y, nf) .* H));  yc = yc(1:n);
    pw = mean(yc(abs(y) > 0).^2);
    for is = 1:numel(opt.snr)
        r = yc + sqrt(pw / 10^(opt.snr(is) / 10) * (P.fs / 2) / 4000) * randn(n, 1);
        res = ofdm_rx_ref(r, P, 'passband', struct('fec', it));
        good = false(1, opt.nfr);
        for k = 1:numel(res)
            if res(k).crc_ok && res(k).ftype == it && res(k).seq < opt.nfr, good(res(k).seq + 1) = true; end
        end
        F(is, it) = 1 - mean(good);
    end
end
Hb = abs(1 + a * exp(-2j * pi * (f0 + (-2000:62.5:2000)) * tau));
fprintf('Chuoi (kenh 2 tia, ho %.1f dB so TB trong bang tai %.0f Hz, %d khung/diem):\n', ...
        20 * log10(min(Hb) / sqrt(mean(Hb.^2))), f0, opt.nfr);
fprintf('  SNR (dB) : %s\n  FER FEC  : %s\n  FER REP2 : %s\n', sprintf('%6d', opt.snr), sprintf('%6.2f', F(:, 1)), sprintf('%6.2f', F(:, 2)));
ok = F(end, 2) == 0 && all(F(:, 2) <= F(:, 1) + 0.05) && sum(F(:, 2)) < sum(F(:, 1));
detail = sprintf('FER FEC %s | REP2 %s @ SNR %s dB', mat2str(round(F(:, 1).' * 100) / 100), ...
                 mat2str(round(F(:, 2).' * 100) / 100), mat2str(opt.snr));
end

function x = bytes2bits(b), b = double(b(:));  x = reshape(mod(floor(b * 2.^(-(0:7))), 2).', [], 1); end
function b = bits2bytes(x), b = uint8(reshape(double(x(:)), 8, []).' * (2.^(0:7)).').'; end
function s = ifs(c, a, b), if c, s = a; else, s = b; end, end

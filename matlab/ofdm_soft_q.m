function [lam, hard, info] = ofdm_soft_q(Y, ss, mode, lim)
% OFDM_SOFT_Q  Gia tri mem 8 bit cua ofdm_qpsk_demap (ke hoach soft_en, docs/ben_soft_design.md 1.2-1.3).
%   [lam, hard, info] = ofdm_soft_q(Y, ss, mode [, lim])
%   Y    : 128 x 17 dau ra FFT nguyen (cot 1 = LTF, cot 2..17 = 16 symbol du lieu), thu tu bin FFT
%          (nhu rtl_model.rot_fft: dau vao FFT = CORDIC rotate lam tron xuong, FFT khong chia, lam tron)
%   ss   : SOFT_SH (so nguyen)
%   mode : 'sym' | 'frame' | 'nrm' | 'nrmf'  (xem sim/mc/soft_model.py)
%            sym   sh = psh + ss                 (thiet ke 1.2, psh theo symbol)
%            frame sh = 2 psh_f - psh + ss       (psh_f chot o symbol du lieu dau)
%            nrm   sh = 2 m - psh + ss - 24      (m = msb max |Z pilot|; chuan hoa moi muc tin hieu)
%            nrmf  sh = 2 m_f - psh + ss - 24
%   lim  : muc bao hoa (127)
%   lam  : 1792 x 1, thu tu bit kenh n = 112 s + 2 i + q (CHUA bo lam trang), lam < 0 <=> bit 1
%   hard : 1792 x 1 bit cung (= ofdm_qpsk_demap / ref_model.demap_model)
%   info : .psh .m .sh (16 x 1) .eq_sh .nclamp .nsat
%
% Bit-exact voi sim/mc/soft_model.py (eq_ctrl -> cmpy -> demap): kiem bang ofdm_soft_q('check').
if ischar(Y), lam = selfcheck(); return; end
if nargin < 4, lim = 127; end
assert(size(Y, 1) == 128 && size(Y, 2) == 17, 'Y phai la 128 x 17');
yr = real(Y);  yi = imag(Y);
% ---- ofdm_eq_ctrl: H tu LTF (dau theo LTF_BITS), sh = msb(max) - 13 ----
k = [1:32, 96:127].';                 % bin FFT (0-based) theo thu tu ai = 0..63 (f = +1..+32, -32..-1)
jj = [32:63, 0:31].';                 % vi tri trong LTF_BITS (= thu tu P.active)
neg = ltf_neg(jj);
lr = yr(k + 1, 1);  li = yi(k + 1, 1);
mx = max(max(abs(lr)), max(abs(li)));
eqsh = max(msb(mx) - 13, 0);
hr = lr;  hi = li;
hr(neg) = sx(-lr(neg), 24);  hi(neg) = sx(-li(neg), 24);
br = sat16(hr, eqsh);  bi = sat16(sx(-hi, 24), eqsh);
lam = zeros(1792, 1);  hard = zeros(1792, 1);
info = struct('psh', zeros(16, 1), 'm', zeros(16, 1), 'sh', zeros(16, 1), 'eq_sh', eqsh, 'nclamp', 0, 'nsat', 0);
% ---- bang noi suy (chi so ai cua f) ----
fd = setdiff([-32:-1, 1:32], [-28 -20 -12 -4 4 12 20 28]);         % 56 song mang du lieu, tang dan
fa = pil_a(fd);  wb = min(max(fd - fa, 0), 8);  wa = 8 - wb;
ia = f2i(fa) + 1;  ib = f2i(fa + 8) + 1;  id = f2i(fd) + 1;
ip = f2i([-28 -20 -12 -4 4 12 20 28]) + 1;
psh_f = 0;  m_f = 0;
for s = 1:16
    ar = sat16(yr(k + 1, s + 1), eqsh);  ai = sat16(yi(k + 1, s + 1), eqsh);
    zr = sx(floor((ar .* br - ai .* bi) / 512), 24);                 % cmpy: [32:9]
    zi = sx(floor((ar .* bi + ai .* br) / 512), 24);
    pmax = max(max(abs(zr(ip))), max(abs(zi(ip))));
    m = msb(pmax);  psh = max(m - 12, 0);
    if s == 1, psh_f = psh;  m_f = m; end
    switch mode
        case 'sym',   sh = psh + ss;
        case 'frame', sh = 2 * psh_f - psh + ss;
        case 'nrm',   sh = 2 * m - psh + ss - 24;
        case 'nrmf',  sh = 2 * m_f - psh + ss - 24;
        otherwise, error('mode "%s"', mode);
    end
    if sh < 0, info.nclamp = info.nclamp + 1;  sh = 0; end
    sh = min(sh, 47);
    p2 = 2^psh;
    Cr = s16(floor((floor(zr(ia) / p2) .* wa(:) + floor(zr(ib) / p2) .* wb(:)) / 8));
    Ci = s16(floor((floor(zi(ia) / p2) .* wa(:) + floor(zi(ib) / p2) .* wb(:)) / 8));
    dre = zr(id) .* Cr + zi(id) .* Ci;
    dim = zi(id) .* Cr - zr(id) .* Ci;
    li_ = floor(dre / 2^sh);  lq_ = floor(dim / 2^sh);
    info.nsat = info.nsat + sum(abs(li_) > lim) + sum(abs(lq_) > lim);
    v = [min(max(li_, -lim), lim).'; min(max(lq_, -lim), lim).'];
    h = [dre.' < 0; dim.' < 0];
    n = (s - 1) * 112 + (1:112);
    lam(n) = v(:);  hard(n) = h(:);
    info.psh(s) = psh;  info.m(s) = m;  info.sh(s) = sh;
end
end

%% ---------------- ham phu (giong ref_model.py) ----------------
function m = msb(v)
if v <= 0, m = 0; return; end
[~, e] = log2(v);  m = e - 1;
end
function y = sx(x, w)
y = mod(x, 2^w);  y(y >= 2^(w - 1)) = y(y >= 2^(w - 1)) - 2^w;
end
function y = s16(x), y = sx(x, 16); end
function t = sat16(v, s)
t = floor(v / 2^s);  t = min(max(t, -32767), 32767);
end
function i = f2i(f)
i = f - 1;  i(f < 0) = f(f < 0) + 64;
end
function a = pil_a(f)
a = 20 * ones(size(f));
a(f < 20) = 12;  a(f < 12) = 4;  a(f < 4) = -4;  a(f < -4) = -12;  a(f < -12) = -20;  a(f < -20) = -28;
end
function n = ltf_neg(jj)
% LTF_BITS = 0xE78B72904CE8FBC1 (ofdm_eq_ctrl), bit jj = 1 -> LTF = -1
hx = 'E78B72904CE8FBC1';
b = zeros(64, 1);
for i = 1:16
    v = hex2dec(hx(17 - i));                  % nibble i-1 (LSB truoc)
    b(4 * (i - 1) + (1:4)) = bitget(v, 1:4);
end
n = b(jj + 1) == 1;
end

function ok = selfcheck()
% so voi vector cua sim/mc/soft_selftest.py (results/soft_vectors.mat) + LTF_BITS == P.ltf
here = fileparts(mfilename('fullpath'));
f = fullfile(here, '..', 'sim', 'mc', 'results', 'soft_vectors.mat');
assert(exist(f, 'file') == 2, 'Chua co %s: chay python sim/mc/soft_selftest.py', f);
V = load(f);
P = ofdm_params();
c0 = isequal(ltf_neg((0:63).'), P.ltf(:) < 0);
modes = cellstr(V.modes);  nfr = size(V.Y, 1);  nbad = 0;  ntot = 0;
for i = 1:nfr
    Y = squeeze(V.Y(i, :, :)).';                % python: (17, 128) -> 128 x 17
    for im = 1:numel(modes)
        for ss = double(V.ss(:)).'
            ref = double(V.(sprintf('lam_%s_%d', modes{im}, ss))(i, :)).';
            l = ofdm_soft_q(Y, ss, modes{im});
            ntot = ntot + 1;  nbad = nbad + ~isequal(l, ref);
        end
    end
end
ok = c0 && nbad == 0;
fprintf('ofdm_soft_q check: LTF_BITS == P.ltf %d, %d/%d (khung x mode x SS) trung tung byte voi soft_model.py -> %s\n', ...
        c0, ntot - nbad, ntot, ifs(ok, 'PASS', 'FAIL'));
end
function s = ifs(c, a, b), if c, s = a; else, s = b; end, end

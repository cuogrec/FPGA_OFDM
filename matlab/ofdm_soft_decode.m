function r = ofdm_soft_decode(lam, expect, clamp)
% OFDM_SOFT_DECODE  Giai MOT khung mem (1792 lambda 8 bit tu DMA, bitstream rev 5 soft_en = 1) nhu
%   frame_decode_soft() cua app A53 rev 4.0 (sw/ofdm33_app.c) -- mo hinh bit-exact, kiem bang test_soft_dec.m.
%   r = ofdm_soft_decode(lam, expect, clamp)
%   lam    : 1792 so nguyen -127..127, thu tu bit kenh n = 112 s + 2 i + q, CHUA bo lam trang (nhu DMA),
%            lam < 0 <=> bit cung 1 (ofdm_soft_q(..., 16, 'nrmf'))
%   expect : loai thu truoc 0 khong ma / 1 FEC / 2 REP2 (lenh e)          (mac dinh 1)
%   clamp  : true = kep |lambda| <= floor(4 x trung vi |lambda|) cua khung (lenh K, mac dinh bat)
%   r      : .ftype .crc_ok .info (224 / 111 / 55 byte) .nraw .nerase .path ('soft' | 'hard') .clip
%            .seq .nfrag .len .text  (nhu ofdm_frame_decode)
%
%   Thu tu: loai expect truoc roi 0 -> 1 -> 2 (nhu ofdm_frame_decode); loai co ma giai MEM (S0: 1792 lambda
%   khu xen ke 16 x 112, 896 buoc; R2s: lambda(pos1) + lambda(pos2), 448 buoc), khong ma = CRC bit cung.
%   Khong loai nao dung CRC -> du phong CUNG: cac loai co ma voi bo giai rev 3.9 (ofdm_fec_unframe /
%   ofdm_rep2_unframe) tren bit cung. Van khong -> giai lai loai expect (mem neu co ma) de in.
%   Bit cung h(n) = (lam(n) < 0) XOR PN9(n), tinh TRUOC khi kep (= khung cung cua soft_en = 0).
%   Viterbi mem: luoi K = 7 (133/171), metric tuong quan cuc dai sum(o ? -lambda : lambda), pm nguyen,
%   bang nhau giu nhanh tu s0, lan nguoc tu trang thai 0 (= viterbi() cua ben_sim, doi dau).
%   nraw   = so bit kenh co bit cung khac tu ma ma hoa lai tu byte tin da giai (dem 0, duoi 0) = bit kenh sai
%   nerase = REP2: so bit ma co |lambda1 + lambda2| <= 2 ("xoa mem"); NaN voi loai khac
if nargin < 2, expect = 1; end
if nargin < 3, clamp = true; end
persistent P K
if isempty(P)
    P = ofdm_params();
    M = ofdm_rep2_map();
    k = (0:1791).';
    K.il = mod(k, 112) * 16 + floor(k / 112) + 1;          % bit ma k -> vi tri bit kenh (1-based)
    K.p1 = M.pos1;  K.p2 = M.pos2;
    o = zeros(128, 2);
    for rg = 0:127, o(rg + 1, :) = [mod(sum(bitget(bitand(rg, 91), 1:7)), 2), mod(sum(bitget(bitand(rg, 121), 1:7)), 2)]; end
    ns = (0:63).';  bin = floor(ns / 32);
    K.s0 = mod(ns, 32) * 2;  K.s1 = K.s0 + 1;
    r0 = bin * 64 + K.s0;  r1 = bin * 64 + K.s1;
    K.g0a = 1 - 2 * o(r0 + 1, 1);  K.g0b = 1 - 2 * o(r0 + 1, 2);  % +1 khi bit ra 0
    K.g1a = 1 - 2 * o(r1 + 1, 1);  K.g1b = 1 - 2 * o(r1 + 1, 2);
end
lam = double(lam(:));
assert(numel(lam) == 1792, 'Can dung 1792 lambda');
w = double(P.whiten(:));
hb = double(xor(lam < 0, w));                               % bit cung da bo lam trang
d = uint8(reshape(hb, 8, []).' * (2.^(0:7)).').';
clip = -1;
if clamp
    clip = floor(4 * median(abs(lam)));
    lam = min(max(lam, -clip), clip);
end
ld = lam .* (1 - 2 * w);                                    % bo lam trang: > 0 -> bit 0

order = [expect, setdiff([0 1 2], expect)];
r = [];
for t = order
    if t == 0
        c = try_hard(d, hb, 0, ld, K);
    else
        c = try_soft(t, hb, ld, K);
    end
    if c.crc_ok, r = c; break; end
end
if isempty(r)
    for t = order(order > 0)
        c = try_hard(d, hb, t, ld, K);
        if c.crc_ok, r = c; break; end
    end
end
if isempty(r)
    if expect == 0, r = try_hard(d, hb, 0, ld, K); else, r = try_soft(expect, hb, ld, K); end
end
r.clip = clip;
maxlen = [219 106 50];
b = double(r.info);
r.seq = b(1);  r.nfrag = b(2);  r.len = min(b(3), maxlen(r.ftype + 1));
r.text = char(b(4:3 + r.len));
end

function c = try_soft(t, hb, ld, K)
c = struct('ftype', t, 'crc_ok', false, 'info', [], 'nraw', NaN, 'nerase', NaN, 'path', 'soft');
if t == 1
    v = ld(K.il);
    u = sviterbi(v, 896, K);
    info = bits2bytes(u(1:888));
    c.crc_ok = crc16_ccitt(double(info(1:109))) == double(info(110)) * 256 + double(info(111));
else
    v = ld(K.p1) + ld(K.p2);
    c.nerase = sum(abs(v) <= 2);
    u = sviterbi(v, 448, K);
    info = bits2bytes(u(1:440));
    c.crc_ok = crc16_ccitt(double(info(1:53))) == double(info(54)) * 256 + double(info(55));
end
c.info = info;
c.nraw = chan_err(t, info, hb);
end

function c = try_hard(d, hb, t, ld, K)
c = struct('ftype', t, 'crc_ok', false, 'info', d, 'nraw', NaN, 'nerase', NaN, 'path', 'hard');
switch t
    case 0
        b = double(d);
        c.crc_ok = crc16_ccitt(b(1:222)) == b(223) * 256 + b(224);
    case 1
        [c.info, c.crc_ok] = ofdm_fec_unframe(d);
    case 2
        [c.info, c.crc_ok] = ofdm_rep2_unframe(d);
end
c.crc_ok = logical(c.crc_ok);
if t > 0                                                    % dinh nghia nhu duong mem (app: chi khi CRC dung)
    c.nraw = chan_err(t, c.info, hb);
    if t == 2, c.nerase = sum(abs(ld(K.p1) + ld(K.p2)) <= 2); end
end
end

function e = chan_err(t, info, hb)
if t == 1, cw = ofdm_fec_frame(info); else, cw = ofdm_rep2_frame(info); end
x = reshape(mod(floor(double(cw(:)) * 2.^(-(0:7))), 2).', [], 1);
e = sum(x ~= hb);
end

function u = sviterbi(v, T, K)
% v: 2T gia tri mem theo thu tu bit ma (> 0 -> 0). Cuc dai hoa, pm khoi dau 0 / -2^28 nhu C (SV_NEG)
pm = [0; -2^28 * ones(63, 1)];
surv = false(64, T);
for t = 1:T
    a = v(2 * t - 1);  b = v(2 * t);
    m0 = pm(K.s0 + 1) + K.g0a * a + K.g0b * b;
    m1 = pm(K.s1 + 1) + K.g1a * a + K.g1b * b;
    pick = m1 > m0;
    pm = m0;  pm(pick) = m1(pick);
    surv(:, t) = pick;
end
u = zeros(T, 1);  st = 0;
for t = T:-1:1
    u(t) = floor(st / 32);
    st = mod(st, 32) * 2 + surv(st + 1, t);
end
end

function b = bits2bytes(u), b = uint8(reshape(u(:), 8, []).' * (2.^(0:7)).').'; end

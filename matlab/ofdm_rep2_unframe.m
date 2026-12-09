function [info, crc_ok, nraw, nerase] = ofdm_rep2_unframe(coded)
% OFDM_REP2_UNFRAME  224 byte nhan duoc (da bo lam trang) cua khung rep2 -> 55 byte tin.
%   Mo hinh bit-exact cua rep2_decode() trong sw/ofdm33_app.c:
%   moi bit ma k: hai ban sao a = bit kenh pos1(k), b = bit kenh pos2(k) (ofdm_rep2_map);
%   a == b -> nhan a; a ~= b -> XOA. Viterbi cung K = 7 (133/171), do do nhanh = so bit KHONG xoa
%   khac voi dau ra nhanh (bit xoa dong gop 0), so sanh "m1 < m0" (bang nhau -> nhanh tu s0),
%   lan nguoc tu trang thai 0.
%   info   : 55 byte (uint8)
%   crc_ok : CRC-16/CCITT cua byte 1..53 so voi byte 54..55 (big-endian)
%   nraw   : do do duong tot nhat = so bit (khong xoa) da sua
%   nerase : so bit ma bi xoa (hai ban sao khac nhau), 0..896
coded = double(coded(:));
assert(numel(coded) == 224, 'Can dung 224 byte');
x = reshape(mod(floor(coded * 2.^(-(0:7))), 2).', [], 1);  % 1792 bit theo thu tu phat
M = ofdm_rep2_map();
a = x(M.pos1);  b = x(M.pos2);
c = a;  c(a ~= b) = 2;                                      % 2 = xoa
nerase = sum(c == 2);

o0 = zeros(128, 1);  o1 = zeros(128, 1);
for r = 0:127
    o0(r + 1) = mod(sum(bitget(bitand(r, 91), 1:7)), 2);
    o1(r + 1) = mod(sum(bitget(bitand(r, 121), 1:7)), 2);
end
ns  = (0:63).';
bin = floor(ns / 32);
s0  = mod(ns, 32) * 2;  s1 = s0 + 1;
r0  = bin * 64 + s0;    r1 = bin * 64 + s1;
pm  = [0; 100000 * ones(63, 1)];
surv = false(64, 448);
for t = 1:448
    ca = c(2*t - 1);  cb = c(2*t);
    m0 = pm(s0 + 1) + bm(o0(r0 + 1), ca) + bm(o1(r0 + 1), cb);
    m1 = pm(s1 + 1) + bm(o0(r1 + 1), ca) + bm(o1(r1 + 1), cb);
    pick = m1 < m0;
    pm = m0;  pm(pick) = m1(pick);
    surv(:, t) = pick;
end
nraw = pm(1);
u = zeros(448, 1);  st = 0;
for t = 448:-1:1
    u(t) = floor(st / 32);
    st = mod(st, 32) * 2 + surv(st + 1, t);
end
info = uint8(reshape(u(1:440), 8, []).' * (2.^(0:7)).').';
crc_ok = crc16_ccitt(double(info(1:53))) == double(info(54)) * 256 + double(info(55));
end

function d = bm(o, c)
% do do nhanh cua mot bit: 0 neu xoa (c = 2), nguoc lai |o - c|
d = (o ~= c) .* (c ~= 2);
end

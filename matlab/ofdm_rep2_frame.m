function coded = ofdm_rep2_frame(info)
% OFDM_REP2_FRAME  55 byte tin -> 224 byte cho mot khung "rep2" (lap x2 theo tan so, rev 3.9).
%   1) 55 byte -> 440 bit (LSB truoc) + 2 bit dem + 6 bit duoi 0 = 448 bit
%   2) Ma chap K = 7, R = 1/2, 133/171 (giong ofdm_fec_frame) -> 896 bit ma
%   3) Xen ke + lap x2 (ofdm_rep2_map): bit ma k -> bit kenh pos1(k) (song mang du lieu i) va
%      pos2(k) = pos1(k) + 56 (song mang i + 28, cung symbol, cung I/Q)
%   4) Dong goi 1792 bit thanh 224 byte (LSB truoc). Lam trang PN9 do ofdm_payload_to_bits lam,
%      tuc la SAU khi lap -> hai ban sao khong giong nhau tren duong truyen (PAPR nhu khung thuong).
%   Bo thu: ofdm_rep2_unframe (= rep2_decode trong sw/ofdm33_app.c).
info = double(info(:));
assert(numel(info) == 55, 'Can dung 55 byte tin');
u = reshape(mod(floor(info * 2.^(-(0:7))), 2).', [], 1);   % 440 bit, LSB truoc
u = [u; 0; 0; zeros(6, 1)];                                 % 448 bit
c = zeros(896, 1);  st = 0;
for t = 1:448
    reg = u(t) * 64 + st;
    c(2*t - 1) = par(bitand(reg, 91));                      % 133 bat phan
    c(2*t)     = par(bitand(reg, 121));                     % 171 bat phan
    st = floor(reg / 2);
end
M = ofdm_rep2_map();
x = zeros(1792, 1);
x(M.pos1) = c;  x(M.pos2) = c;
coded = uint8(reshape(x, 8, []).' * (2.^(0:7)).').';        % 224 byte
end

function p = par(v)
p = mod(sum(bitget(v, 1:7)), 2);
end

function M = ofdm_rep2_map(variant)
% OFDM_REP2_MAP  Bang xen kẽ + lap x2 theo tan so cho khung "rep2" (rev 3.9).
%   M = ofdm_rep2_map()           bang chinh thuc ('spread'), PHAI khop rep2_init() trong sw/ofdm33_app.c
%   M = ofdm_rep2_map('blk16x56') bang cua mo phong giai doan 1 (chi de so sanh)
%   M.pos1, M.pos2 (896 x 1): vi tri bit kenh (1-based, 1..1792, thu tu phat) cua hai ban sao bit ma k
%   (k = 1..896 theo thu tu bo ma chap). Vi tri bit kenh n (0-based) = 112 s + 2 i + q:
%   symbol s = 0..15, song mang du lieu i = 0..55 (tang dan theo tan so), q = 0 (I, b0) / 1 (Q, b1).
%   Ban sao 2 o song mang i + 28 (cach ~1,75-2 kHz), cung symbol, cung I/Q: pos2 = pos1 + 56.
%
%   'spread' (k = 0..895, j = k mod 28, r = floor(k / 28)):
%       i = 9 j mod 28                   -> 28 bit ma lien nhau o 28 song mang khac nhau; 3 bit lien nhau
%                                           cach nhau >= 9 song mang (~560 Hz)
%       u = (r + 5 j) mod 32             -> bit lien nhau cach 5 symbol
%       s = u mod 16,  q = floor(u / 16)
%   Song anh: voi j co dinh, u chay het theo r; i chi phu thuoc j (kiem tra trong ham).
%   'blk16x56' (giai doan 1): bit ma k va k + 7 cung song mang (8 k mod 28 chu ky 7).
if nargin < 1, variant = 'spread'; end
k = (0:895).';
switch variant
    case 'spread'
        j = mod(k, 28);  r = floor(k / 28);
        i = mod(9 * j, 28);
        u = mod(r + 5 * j, 32);
        s = mod(u, 16);  q = floor(u / 16);
        n = 112 * s + 2 * i + q;
    case 'blk16x56'
        p = mod(k, 56) * 16 + floor(k / 56);          % vi tri trong luoi 896 (16 symbol x 56 bit)
        n = 112 * floor(p / 56) + mod(p, 56);
    otherwise
        error('variant = spread | blk16x56');
end
assert(numel(unique(n)) == 896 && all(mod(n, 112) < 56), 'ofdm_rep2_map: khong song anh');
M = struct('variant', variant, 'pos1', n + 1, 'pos2', n + 57);
end

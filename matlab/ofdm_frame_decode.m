function r = ofdm_frame_decode(d, expect)
% OFDM_FRAME_DECODE  Giai MOT khung 224 byte (da bo lam trang) nhu frame_decode() cua app A53 rev 3.9:
%   thu loai 'expect' truoc (0 = khong ma, 1 = FEC R = 1/2, 2 = rep2 lap x2), roi cac loai con lai
%   theo thu tu 0 -> 1 -> 2; nhan loai dau tien co CRC dung. Khong loai nao dung -> bao loai 'expect'.
%   r: .ftype (0/1/2) .crc_ok .info (byte tin cua loai do: 224 / 111 / 55) .nraw (bit da sua; NaN voi 0)
%      .nerase (bit ma bi xoa; NaN tru rep2) .seq .nfrag .len .text
%   Do dai van ban toi da: 219 / 106 / 50 byte.
if nargin < 2, expect = 1; end
d = uint8(d(:)).';
assert(numel(d) == 224, 'Can dung 224 byte');
order = [expect, setdiff([0 1 2], expect)];
for t = order
    c = try_type(d, t);
    if c.crc_ok, break; end
end
if ~c.crc_ok, c = try_type(d, expect); end
r = c;
maxlen = [219 106 50];
b = double(r.info);
r.seq = b(1);  r.nfrag = b(2);  r.len = min(b(3), maxlen(r.ftype + 1));
r.text = safe_utf8(b(4:3 + r.len));
end

function c = try_type(d, t)
c = struct('ftype', t, 'crc_ok', false, 'info', d, 'nraw', NaN, 'nerase', NaN);
switch t
    case 0
        b = double(d);
        c.crc_ok = crc16_ccitt(b(1:222)) == b(223) * 256 + b(224);
    case 1
        [c.info, c.crc_ok, c.nraw] = ofdm_fec_unframe(d);
    case 2
        [c.info, c.crc_ok, c.nraw, c.nerase] = ofdm_rep2_unframe(d);
end
c.crc_ok = logical(c.crc_ok);
end

function t = safe_utf8(u)
try
    t = native2unicode(uint8(u), 'UTF-8');
catch
    u(u > 126 | u < 32) = double('?');  t = char(u);
end
end

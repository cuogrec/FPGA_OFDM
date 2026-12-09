function [coded, info] = ofdm_rep2_payloads(kind, arg, P)
% OFDM_REP2_PAYLOADS  Tao khung "rep2" (R = 1/2 + lap x2 theo tan so; 224 byte da ma hoa moi khung).
%   [coded, info] = ofdm_rep2_payloads('text', 'Xin chao', P)  -> van ban, 50 byte/khung
%   [coded, info] = ofdm_rep2_payloads('test', 50, P)          -> 50 khung thu (dem bit loi)
%   info  : [nfr x 55] byte tin truoc ma hoa
%     van ban: [seq, nfr, len, 50 byte text, CRC-16 (big-endian)]
%     khung thu: [seq, 0xE5, 0, mod(29k+7,256) voi k = 3..52, CRC-16]
%   coded : [nfr x 224] -> dua thang vao ofdm_tx_signal nhu payload thuong.
%   App tren board (rev 3.9): lenh 'e' den "FEC REP2" (tu nhan loai khung theo CRC du dat gi), 'k' neu khung thu.
TXT = 50;
switch kind
    case 'text'
        u   = double(unicode2native(arg, 'UTF-8'));
        nfr = max(1, ceil(numel(u) / TXT));
        assert(nfr <= 255, 'Van ban qua dai (toi da 255 khung x 50 byte)');
        info = zeros(nfr, 55);
        for f = 1:nfr
            seg = u((f-1)*TXT + 1 : min(f*TXT, numel(u)));
            b = zeros(1, 53);
            b(1) = mod(f - 1, 256);  b(2) = nfr;  b(3) = numel(seg);
            b(4:3 + numel(seg)) = seg;
            info(f, :) = [b, crc_bytes(b)];
        end
    case 'test'
        nfr = arg;  assert(nfr >= 1 && nfr <= 256);
        info = zeros(nfr, 55);
        k = 3:52;
        for f = 1:nfr
            b = zeros(1, 53);
            b(1) = mod(f - 1, 256);  b(2) = 229;  b(3) = 0;
            b(4:53) = mod(29*k + 7, 256);
            info(f, :) = [b, crc_bytes(b)];
        end
    otherwise
        error('kind = text | test');
end
info  = uint8(info);
coded = zeros(size(info, 1), 224, 'uint8');
for f = 1:size(info, 1)
    coded(f, :) = ofdm_rep2_frame(info(f, :));
end
end

function c = crc_bytes(b)
v = crc16_ccitt(b);
c = [floor(v / 256), mod(v, 256)];
end

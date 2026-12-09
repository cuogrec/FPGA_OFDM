function res = ofdm_decode_dma(src, fec)
% OFDM_DECODE_DMA  Giai ket qua FPGA (dma_bits): moi khung 224 byte = 56 word 32 bit
%   little-endian, bit LSB truoc, CHUA bo lam trang.
%   src : ten file nhi phan (dump DDR) hoac vector uint8
%   fec : (tuy chon) giai ma nhu app rev 3.9 (ofdm_frame_decode): 0 / 1 / 2 = loai thu truoc
%         (khong ma / FEC R = 1/2 / rep2). Bo trong = nhu cu (khung khong ma).
%         Co fec: them .ftype .fixed .erased; seq nfrag len text crc_ok la cua khung da giai.
if nargin < 2, fec = []; end
P = ofdm_params();
if ischar(src), fid = fopen(src, 'rb'); b = fread(fid, inf, 'uint8=>uint8'); fclose(fid);
else, b = uint8(src(:)); end
nfr = floor(numel(b) / 224);
res = struct([]);
for f = 1:nfr
    raw  = double(b((f-1)*224 + (1:224)));
    bits = reshape(mod(floor(raw * 2.^(-(0:7))), 2).', [], 1);
    r    = ofdm_parse_payload(ofdm_bits_to_payload(bits, P));
    if ~isempty(fec)
        g = ofdm_frame_decode(r.bytes, fec);
        r.seq = g.seq;  r.nfrag = g.nfrag;  r.len = g.len;  r.text = g.text;  r.crc_ok = g.crc_ok;
        r.ftype = g.ftype;  r.fixed = g.nraw;  r.erased = g.nerase;
    end
    if isempty(res), res = r; else, res(end+1) = r; end %#ok<AGROW>
end
for f = 1:numel(res)
    if res(f).crc_ok, st = 'OK'; else, st = 'LOI'; end
    ex = '';
    if ~isempty(fec)
        nm = {'khong ma', 'FEC', 'REP2'};  ex = sprintf('  [%s', nm{res(f).ftype + 1});
        if ~isnan(res(f).fixed), ex = sprintf('%s, sua %d', ex, res(f).fixed); end
        if ~isnan(res(f).erased), ex = sprintf('%s, xoa %d', ex, res(f).erased); end
        ex = [ex ']'];
    end
    fprintf('khung %2d: seq %3d  CRC %-4s%s  "%s"\n', f, res(f).seq, st, ex, res(f).text);
end
end

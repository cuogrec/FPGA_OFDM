function res = ofdm_decode_dma(src, fec, opt)
% OFDM_DECODE_DMA  Giai ket qua FPGA (dma_bits): moi khung 224 byte = 56 word 32 bit
%   little-endian, bit LSB truoc, CHUA bo lam trang.
%   src : ten file nhi phan (dump DDR) hoac vector uint8
%   fec : (tuy chon) giai ma nhu app rev 3.9 (ofdm_frame_decode): 0 / 1 / 2 = loai thu truoc
%         (khong ma / FEC R = 1/2 / rep2). Bo trong = nhu cu (khung khong ma).
%         Co fec: them .ftype .fixed .erased; seq nfrag len text crc_ok la cua khung da giai.
%   opt : (tuy chon, rev 4.0) .soft (false): dump CHE DO MEM cua bitstream rev 5 (soft_en = 1) -- moi khung
%         1792 byte = 448 word, byte n = lambda 8 bit co dau cua bit kenh n (< 0 <=> bit 1), chua bo lam trang;
%         giai nhu app rev 4.0 (ofdm_soft_decode: Viterbi mem S0 / R2s, du phong cung), fec rong -> 1.
%         .clamp (true): kep |lambda| <= 4 x trung vi (lenh K). Them .path ('soft' | 'hard') .clip .lam (1792 x 1).
%         Bit cung (.bytes, phan tich khac) = dau lambda, nhu khung 224 byte cua soft_en = 0.
if nargin < 2, fec = []; end
if nargin < 3, opt = struct(); end
soft = isfield(opt, 'soft') && ~isempty(opt.soft) && logical(opt.soft);
clamp = ~isfield(opt, 'clamp') || logical(opt.clamp);
if soft && isempty(fec), fec = 1; end
P = ofdm_params();
if ischar(src), fid = fopen(src, 'rb'); b = fread(fid, inf, 'uint8=>uint8'); fclose(fid);
else, b = uint8(src(:)); end
fb = 224;  if soft, fb = 1792; end
nfr = floor(numel(b) / fb);
res = struct([]);
for f = 1:nfr
    raw  = b((f-1)*fb + (1:fb));
    if soft
        lam  = double(typecast(raw(:), 'int8'));
        bits = double(lam < 0);                                 % bit cung = dau lambda (chua bo lam trang)
    else
        bits = reshape(mod(floor(double(raw) * 2.^(-(0:7))), 2).', [], 1);
    end
    r    = ofdm_parse_payload(ofdm_bits_to_payload(bits, P));
    if soft
        g = ofdm_soft_decode(lam, fec, clamp);
        r.seq = g.seq;  r.nfrag = g.nfrag;  r.len = g.len;  r.text = g.text;  r.crc_ok = g.crc_ok;
        r.ftype = g.ftype;  r.fixed = g.nraw;  r.erased = g.nerase;  r.path = g.path;  r.clip = g.clip;  r.lam = lam;
    elseif ~isempty(fec)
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
        if soft, ex = sprintf('%s %s', ex, ifs(strcmp(res(f).path, 'soft'), 'mem', 'cung')); end
        if ~isnan(res(f).fixed), ex = sprintf('%s, %s %d', ex, ifs(soft, 'bit kenh sai', 'sua'), res(f).fixed); end
        if ~isnan(res(f).erased), ex = sprintf('%s, %s %d', ex, ifs(soft, '|l|<=2', 'xoa'), res(f).erased); end
        ex = [ex ']'];
    end
    fprintf('khung %2d: seq %3d  CRC %-4s%s  "%s"\n', f, res(f).seq, st, ex, res(f).text);
end
end

function s = ifs(c, a, b), if c, s = a; else, s = b; end, end

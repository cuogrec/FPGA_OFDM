function res = ofdm_rx_ref(x, P, kind, opt)
% OFDM_RX_REF  Bo thu tham chieu (float) -- cung thuat toan voi FPGA.
%   x    : tin hieu thu
%   kind : 'passband' (thuc, 96 kHz: WAV / ghi am)  |  'baseband' (phuc, 8 kHz: dma_raw)
%   opt  : .thr (0.6) .toffs (0) .plot (false) .fc (P.fc)
%          tuy chon thu nghiem (ben_sim.m; mac dinh = bo thu FPGA, ket qua khong doi):
%          .nltf (1)     so LTF dau khung (2: khung co 2 LTF lien nhau, H = trung binh) -- KHONG co tren FPGA
%          .h_smooth (0) lam tron H theo tan so, cua so W song mang (3 / 5), bo doc pha tuyen tinh truoc
%          .n0, .cfo_hz  dong bo ly tuong (bo qua Schmidl-Cox): cua so FFT preamble bat dau tai n0, CFO biet truoc
%          .fec ([])     giai ma khung nhu app A53 rev 3.9 (ofdm_frame_decode): 0 / 1 / 2 = loai thu truoc
%                        (khong ma / FEC R = 1/2 / rep2 lap x2); seq nfrag len text crc_ok la cua khung DA GIAI,
%                        them .ftype .fixed (bit da sua) .erased (bit xoa, rep2). [] = nhu cu (khung khong ma)
%          .soft ([])    8 = giai nhu app rev 4.0 + bitstream rev 5 (soft_en): lambda 8 bit = mo hinh bit-exact PL
%                        (ofdm_fftq -> ofdm_soft_q(..., 16, 'nrmf')), ofdm_soft_decode (Viterbi mem S0 / R2s, kep,
%                        du phong cung); loai thu truoc = .fec (rong -> 1). 'baseband': x phai la bang goc nguyen
%                        nhu dump (int16, |bb| ~45 LSB); 'passband': bang goc sau DDC duoc chinh ve |bb| rms
%                        .soft_lsb (45) LSB moi khung roi lam tron (xap xi muc tren board). .clamp (true).
%                        Them .lam (1792 x 1, chua bo lam trang) .path ('soft' | 'hard') .clip; .fixed = bit kenh sai,
%                        .erased (REP2) = bit ma |lambda1 + lambda2| <= 2 (dinh nghia cua app rev 4.0)
%   res  : mang struct moi khung: seq nfrag len text crc_ok cfo_hz snr_db start
%          .bits (1792 bit kenh cung, chua bo lam trang)  .D (56 x 16: Z.conj(C), gia tri mem tu nhien,
%          dau Re/Im = bit cung, |D| ~ |H|^2 |C| = trong so tin cay)
if nargin < 4, opt = struct(); end
thr   = getopt(opt, 'thr', 150/256);
toffs = getopt(opt, 'toffs', 0);
fc    = getopt(opt, 'fc', P.fc);
doplot= getopt(opt, 'plot', false);
N = P.N; CP = P.CP; L = N/2; SL = N + CP;

% ---- DDC: tron -fc, loc thong thap, chia 12 ----
if strcmp(kind, 'passband')
    x  = double(x(:, 1));
    n  = (0:numel(x)-1).';
    xm = x .* exp(-2j*pi*fc/P.fs*n);
    K  = 16; m = (-K*P.dec:K*P.dec).'; c = 3000/P.fs;
    h  = 2*c*sincf(2*c*m) .* (0.54 + 0.46*cos(pi*m/(K*P.dec)));  h = h/sum(h);
    y  = conv(xm, h);  y = y(K*P.dec+1 : K*P.dec+numel(xm));
    r  = y(1:P.dec:end);
else
    r  = x(:);
end

% ---- Schmidl & Cox: P(d), R(d) (R tren ca cua so 2L, giong RTL) ----
nr = numel(r);
if nr < 2*L + 3*SL, res = struct([]); return; end
pr = conj(r(1:end-L)) .* r(1+L:end);
cP = [0; cumsum(pr)];  Pd = cP(1+L:end) - cP(1:end-L);            % d = 1..nr-2L+1
e  = abs(r).^2;  cE = [0; cumsum(e)];  Rd = cE(1+2*L:end) - cE(1:end-2*L);
nd = min(numel(Pd), numel(Rd));  Pd = Pd(1:nd);  Rd = Rd(1:nd);
M  = 2*abs(Pd) ./ max(Rd, eps);
rmin = 4 * prctile_(Rd, 10);
above = (M >= thr) & (Rd >= rmin);

res = struct('seq', {}, 'nfrag', {}, 'len', {}, 'text', {}, 'crc_ok', {}, ...
             'cfo_hz', {}, 'snr_db', {}, 'start', {}, 'bytes', {}, ...
             'H', {}, 'zd', {}, 'pil', {}, 'bits', {}, 'D', {}, 'ftype', {}, 'fixed', {}, 'erased', {});
nltf = getopt(opt, 'nltf', 1);  hsm = getopt(opt, 'h_smooth', 0);  fec = getopt(opt, 'fec', []);
so = struct('bits', getopt(opt, 'soft', []), 'lsb', getopt(opt, 'soft_lsb', 45), 'clamp', getopt(opt, 'clamp', true), ...
            'kind', kind, 'fec', fec);
if ~isempty(so.bits)
    assert(so.bits == 8, 'opt.soft: chi ho tro 8 (lambda 8 bit nhu bitstream rev 5)');
    assert(nltf == 1 && P.ltf_rep == 0 && hsm <= 1, 'opt.soft: chi khung chuan (1 LTF, khong lap LTF, khong lam tron H)');
    if isempty(so.fec), so.fec = 1; end
    res(1).lam = [];  res(1).path = [];  res(1).clip = [];  res(1) = [];   % them truong, mang van rong
end
assert(nltf == 1 || P.ltf_rep == 0, 'nltf > 1 chua ho tro cung ltf_rep');
FS = SL * (P.frame_syms + nltf - 1);                 % so mau mot khung
if isfield(opt, 'n0') && ~isempty(opt.n0)            % dong bo ly tuong: 1 khung tai n0
    phi = opt.cfo_hz * pi * N / P.fsb;
    if opt.n0 + FS - 1 <= nr
        [t, Zf] = decode_one(r, opt.n0, phi, P, nltf, hsm, fec);
        if ~isempty(so.bits), t = soft_one(t, r, opt.n0, P, so); end
        res = orderfields(t, res);
    end
    return;
end
% H   : 64 x 1, kenh uoc luong tu LTF (thu tu P.active)
% zd  : 56 x 16, ky hieu du lieu sau can bang (cot = symbol)
% pil : 8 x 16, Y_pilot / H_LTF moi symbol (=1 neu kenh khong doi trong khung)
d = 1;  Zall = [];
while d <= nd
    if ~above(d), d = d + 1; continue; end
    d1 = d; d2 = d; below = 0; [pb, ib] = deal(abs(Pd(d)), d);
    while d < nd && below < CP/2 && d - d1 <= 4*CP + 2*L
        d = d + 1;
        if above(d), d2 = d; below = 0; if abs(Pd(d)) > pb, pb = abs(Pd(d)); ib = d; end
        else, below = below + 1; end
    end
    if d - d1 > 4*CP + 2*L, while d <= nd && above(d), d = d + 1; end, continue; end
    n0  = floor((d1 + d2)/2) + CP/4 + toffs;          % cua so FFT cua preamble
    if n0 + FS - 1 > nr, break; end
    phi = angle(Pd(ib));                               % = pi * eps
    [t, Zf] = decode_one(r, n0, phi, P, nltf, hsm, fec);
    if ~isempty(so.bits), t = soft_one(t, r, n0, P, so); end
    k = numel(res) + 1;
    res(k) = orderfields(t, res);
    Zall = [Zall; Zf]; %#ok<AGROW>
    d = n0 + FS - SL;                                    % tiep tuc sau khung
end
if doplot && ~isempty(Zall)
    figure; subplot(1,2,1); plot(M); hold on; plot([1 nd], thr*[1 1], 'r--');
    title('Metric Schmidl-Cox'); xlabel('mau 8 kHz');
    subplot(1,2,2); plot(Zall/sqrt(mean(abs(Zall).^2)), '.'); axis equal; grid on;
    title('Chom sao sau can bang');
end
end

function [t, Zf] = decode_one(r, n0, phi, P, nltf, hsm, fec)
% giai 1 khung: cua so FFT preamble tai n0, bu CFO phi (= pi * eps)
N = P.N; CP = P.CP; L = N/2; SL = N + CP;
nn  = (0:SL*(P.frame_syms + nltf - 1)-1).';
seg = r(n0 + nn) .* exp(-1j * phi / L * nn);        % bu CFO
Y   = @(s) fft(seg(s*SL + (1:N)));                % s = 1: LTF, 2..: data
ia  = mod(P.active, N) + 1;
H = zeros(N,1);
for j = 1:nltf, Yl = Y(j);  H(ia) = H(ia) + Yl(ia) .* P.ltf(:) / nltf; end
if hsm > 1, H(ia) = smooth_h(H(ia), P.active(:), hsm); end
bits = zeros(P.bits_per_frame, 1);  Zf = [];  Df = [];  pil = zeros(numel(P.pilots), P.NSYM);
ip  = mod(P.pilots, N) + 1;  idd = mod(P.data, N) + 1;
% noi suy pilot (giong RTL): pilot gan nhat ben trai ka, ty le a; bien bang: pilot gan nhat
ka = zeros(numel(P.data), 1);  a = ka;
for i = 1:numel(P.data)
    f = P.data(i);
    k1 = find(P.pilots <= f, 1, 'last');  if isempty(k1), k1 = 1; end
    k1 = min(k1, numel(P.pilots) - 1);
    ka(i) = k1;  a(i) = min(max((f - P.pilots(k1)) / 8, 0), 1);
end
si = nltf;                                         % chi so symbol trong khung (nltf = LTF cuoi)
for s = 1:P.NSYM
    if P.ltf_rep > 0 && s > 1 && mod(s - 1, P.ltf_rep) == 0   % LTF lap: uoc luong lai kenh
        si = si + 1;  Yl = Y(si);  H(ia) = Yl(ia) .* P.ltf(:);
        if hsm > 1, H(ia) = smooth_h(H(ia), P.active(:), hsm); end
    end
    si = si + 1;
    Ys = Y(si);  Z = Ys .* conj(H);
    zp = Z(ip);                                    % pilot
    pil(:, s) = Ys(ip) ./ H(ip);
    C  = (1 - a) .* zp(ka) + a .* zp(ka + 1);
    D  = Z(idd) .* conj(C);
    zd = D ./ abs(C) ./ max(abs(H(idd)).^2, eps);
    Zf = [Zf; zd]; %#ok<AGROW>
    Df = [Df; D]; %#ok<AGROW>
    b  = [real(zd) < 0, imag(zd) < 0].';
    bits((s-1)*112 + (1:112)) = b(:);
end
q  = (sign(real(Zf)) + 1j*sign(imag(Zf))) / sqrt(2);
snr = 10*log10(mean(abs(q).^2) / mean(abs(Zf*sqrt(1/mean(abs(Zf).^2)) - q).^2));
t = ofdm_parse_payload(ofdm_bits_to_payload(bits, P));
t.cfo_hz = phi / pi * P.fsb / N;
t.snr_db = snr;
t.start  = n0;
t.H      = H(ia);
t.zd     = reshape(Zf, numel(P.data), P.NSYM);
t.pil    = pil;
t.bits   = bits;
t.D      = reshape(Df, numel(P.data), P.NSYM);
t.ftype  = NaN;  t.fixed = NaN;  t.erased = NaN;
if ~isempty(fec)                                   % giai ma nhu app (khong ma / FEC / rep2)
    g = ofdm_frame_decode(t.bytes, fec);
    t.seq = g.seq;  t.nfrag = g.nfrag;  t.len = g.len;  t.text = g.text;  t.crc_ok = g.crc_ok;
    t.ftype = g.ftype;  t.fixed = g.nraw;  t.erased = g.nerase;
end
end

function t = soft_one(t, r, n0, P, so)
% rev 4.0: lambda 8 bit nhu PL rev 5 + giai nhu app (ofdm_soft_decode)
SL = P.N + P.CP;
if strcmp(so.kind, 'baseband')
    rq = r;
else                                               % chinh muc bang goc ve |bb| rms so.lsb LSB tren khung
    fr = r(n0 + (0:SL * 17 + P.N - 1));
    rq = round(r * so.lsb / sqrt(mean(abs(fr).^2)));
end
lam = ofdm_soft_q(ofdm_fftq(rq, n0, t.cfo_hz, P), 16, 'nrmf');
g = ofdm_soft_decode(lam, so.fec, so.clamp);
t.seq = g.seq;  t.nfrag = g.nfrag;  t.len = g.len;  t.text = g.text;  t.crc_ok = g.crc_ok;
t.ftype = g.ftype;  t.fixed = g.nraw;  t.erased = g.nerase;
t.lam = lam;  t.path = g.path;  t.clip = g.clip;
end

function Hs = smooth_h(Ha, f, W)
% lam tron H theo tan so: bo doc pha tuyen tinh (do lech cua so FFT), trung binh truot cua so W
% doi xung (thu hep o bien bang de khong lech pha), tra lai doc pha
st = angle(sum(Ha(2:end) .* conj(Ha(1:end-1)) .* (diff(f) == 1)));
rp = exp(1j * st * f);
Hd = Ha .* conj(rp);  Hs = Hd;  h = floor(W / 2);  n = numel(Ha);
for i = 1:n
    w = min([h, i - 1, n - i]);
    Hs(i) = mean(Hd(i - w:i + w));
end
Hs = Hs .* rp;
end

function v = getopt(o, f, d), if isfield(o, f), v = o.(f); else, v = d; end, end
function s = sincf(x), s = ones(size(x)); i = x ~= 0; s(i) = sin(pi*x(i))./(pi*x(i)); end
function p = prctile_(v, q), v = sort(v); p = v(max(1, round(q/100*numel(v)))); end

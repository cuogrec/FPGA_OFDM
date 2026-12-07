function [y, meta] = make_probe(P, opt)
% MAKE_PROBE  Vong tham do kenh 4,000 s (96 kHz, 384 000 mau), phat lap lien nhau duoc.
%   [y, meta] = make_probe(P, opt)        P = ofdm_params();  opt: struct, moi truong co mac dinh
%
%   Doan          bat dau (s)        dai (s)   noi dung
%   im lang       0,00               0,50      0
%   tone          0,50               0,50      sin 33 kHz
%   chirp x 6     1,00 + 0,40*i      0,10      LFM len 31 -> 35 kHz (nghi 0,30 s), i = 0..5
%   OFDM          3,40               0,36      1 khung thu co FEC (ofdm_fec_payloads('test', 1, P), seq 0)
%   im lang       3,76               0,24      0
%
%   opt.amp     (0.9)  bien do dinh cua tone, chirp va OFDM (OFDM chuan hoa dinh ve amp)
%   opt.clip_db (Inf)  cat dinh bang goc OFDM nhu S.papr_clip_db cua run_tx (dB tren RMS)
%   opt.taper_ms (5)   cua so cos hai dau tone / chirp
%   opt.save    (true) ghi probe.wav (96 kHz, 24 bit) + probe_meta.mat vao opt.dir
%   opt.dir     (thu muc chua make_probe.m)
%   opt.verbose (true)
%
%   meta: moc thoi gian tung doan (giay va mau bang goc 8 kHz, tinh tu dau vong, mau dau = 0),
%         chirp_bb (chirp tham chieu bang goc phuc 8 kHz, 800 mau, -2000 -> +2000 Hz, cung cua so),
%         bit / ky hieu QPSK da biet cua khung OFDM, opt, P, ngay tao.
%   Khong dung Signal Processing Toolbox; chay duoc tren Octave.
if nargin < 1 || isempty(P), P = ofdm_params(); end
if nargin < 2, opt = struct(); end
opt = defopt(opt, 'amp', 0.9);
opt = defopt(opt, 'clip_db', Inf);
opt = defopt(opt, 'taper_ms', 5);
opt = defopt(opt, 'save', true);
opt = defopt(opt, 'dir', fileparts(mfilename('fullpath')));
opt = defopt(opt, 'verbose', true);
assert(P.ltf_rep == 0, 'make_probe: khung OFDM cua vong tham do dung ltf_rep = 0');

fs = P.fs;  fsb = P.fsb;
T_CYCLE = 4.0;
T_TONE  = [0.50 0.50];                     % [bat dau, dai]
T_CH0   = 1.00;  T_CHSTEP = 0.40;  T_CHLEN = 0.10;  NCH = 6;
F_CH    = [31000 35000];
T_OFDM  = 3.40;

N = round(T_CYCLE * fs);
y = zeros(N, 1);
nt = round(opt.taper_ms * 1e-3 * fs);

% ---- tone ----
L = round(T_TONE(2) * fs);
t = (0:L - 1).' / fs;
s = opt.amp * sin(2 * pi * P.fc * t) .* taper(L, nt);
i0 = round(T_TONE(1) * fs);
y(i0 + (1:L)) = s;

% ---- chirp ----
L = round(T_CHLEN * fs);
t = (0:L - 1).' / fs;
k = (F_CH(2) - F_CH(1)) / T_CHLEN;
ch = opt.amp * sin(2 * pi * (F_CH(1) * t + k / 2 * t.^2)) .* taper(L, nt);
for i = 0:NCH - 1
    i0 = round((T_CH0 + T_CHSTEP * i) * fs);
    y(i0 + (1:L)) = ch;
end

% ---- OFDM ----
[coded, infob] = ofdm_fec_payloads('test', 1, P);
S = struct('fc', P.fc, 'amp', opt.amp, 'gap_ms', 0, 'preroll_ms', 0, 'repeat', 1, ...
           'papr_clip_db', opt.clip_db, 'postroll_ms', 0);
[yo, oinfo] = ofdm_tx_signal(coded, P, S);
i0 = round(T_OFDM * fs);
assert(i0 + numel(yo) <= N, 'Khung OFDM vuot qua vong 4 s');
y(i0 + (1:numel(yo))) = yo;

% ---- tham chieu bang goc ----
Lb = round(T_CHLEN * fsb);                                  % 800
tb = (0:Lb - 1).' / fsb;
B  = F_CH(2) - F_CH(1);
chirp_bb = exp(1j * 2 * pi * (-B / 2 * tb + B / T_CHLEN / 2 * tb.^2)) .* ...
           taper(Lb, round(opt.taper_ms * 1e-3 * fsb));
bits = ofdm_payload_to_bits(coded(1, :), P);                 % 1792 bit da lam trang (nhu dua vao khung)
sym  = reshape(qpsk(bits), numel(P.data), P.NSYM);           % 56 x 16, thu tu P.data

% ---- meta ----
meta = struct();
meta.version   = 1;
meta.fs        = fs;  meta.fsb = fsb;  meta.fc = P.fc;
meta.period_s  = T_CYCLE;  meta.period_bb = round(T_CYCLE * fsb);
meta.silence_s = [0 0.50; 3.76 0.24];                        % [bat dau dai] moi dong
meta.tone_s    = T_TONE;
meta.chirp_t0_s = T_CH0 + T_CHSTEP * (0:NCH - 1);
meta.chirp_len_s = T_CHLEN;  meta.chirp_step_s = T_CHSTEP;  meta.chirp_f_hz = F_CH;
meta.ofdm_s    = [T_OFDM numel(yo) / fs];
meta.silence_bb = round(meta.silence_s * fsb);               % mau 8 kHz tinh tu dau vong (0 = mau dau)
meta.tone_bb   = round(T_TONE * fsb);
meta.chirp_t0_bb = round(meta.chirp_t0_s * fsb);
meta.chirp_len_bb = Lb;
meta.ofdm_bb   = round(meta.ofdm_s * fsb);
meta.chirp_bb  = chirp_bb;
meta.chirp_BT  = B * T_CHLEN;
meta.taper_ms  = opt.taper_ms;
meta.ofdm_payload = coded(1, :);                             % 224 byte da ma hoa (dua vao ofdm_tx_signal)
meta.ofdm_info = infob(1, :);                                % 111 byte tin truoc FEC
meta.ofdm_bits = bits;
meta.ofdm_sym  = sym;
meta.ofdm_papr_db = oinfo.papr_db;
meta.opt       = opt;
meta.P         = P;
meta.created   = datestr(now, 'yyyy-mm-dd HH:MM:SS');

if opt.verbose
    pw = @(v) 10 * log10(mean(v.^2) + eps);
    fprintf(['Vong tham do %.2f s: tone + 6 chirp %g-%g kHz (BT = %g) + 1 khung OFDM (PAPR %.1f dB), ' ...
             'dinh %.2f\n'], N / fs, F_CH(1) / 1e3, F_CH(2) / 1e3, meta.chirp_BT, oinfo.papr_db, opt.amp);
    fprintf('  cong suat TB: tone %.1f dB, chirp %.1f dB, OFDM %.1f dB (so voi FS)\n', ...
            pw(y(round(0.52 * fs):round(0.98 * fs))), pw(ch), pw(yo(yo ~= 0)));
end
if opt.save
    wf = fullfile(opt.dir, 'probe.wav');  mf = fullfile(opt.dir, 'probe_meta.mat');
    audiowrite(wf, y, fs, 'BitsPerSample', 24);
    save(mf, '-v7', 'meta');
    if opt.verbose, fprintf('  da ghi %s (96 kHz, 24 bit) va %s\n', wf, mf); end
end
end

function w = taper(L, nt)
% cua so cos (Tukey) tu viet: nt mau len, nt mau xuong
w = ones(L, 1);
if nt > 0
    r = 0.5 - 0.5 * cos(pi * (0:nt - 1).' / nt);
    w(1:nt) = r;  w(end - nt + 1:end) = flipud(r);
end
end

function v = qpsk(b)            % giong ofdm_build_frame: b0 -> dau I, b1 -> dau Q
b = double(b(:));
v = ((1 - 2 * b(1:2:end)) + 1j * (1 - 2 * b(2:2:end))) / sqrt(2);
end

function o = defopt(o, f, d)
if ~isfield(o, f) || isempty(o.(f)), o.(f) = d; end
end

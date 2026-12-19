function Y = ofdm_fftq(y, n0, cfo_hz, P)
% OFDM_FFTQ  Dau ra FFT nguyen cua RTL cho mot khung (bitstream: cart_sat -> CORDIC rotate -> FFT khong chia),
%   dau vao cho ofdm_soft_q (lambda 8 bit nhu PL rev 5). Tach tu ben_sim (pha A), dung chung voi ofdm_rx_ref.
%   y      : bang goc nguyen 8 kHz (int16 nhu dma_raw / dump lenh d)
%   n0     : chi so (1-based) dau cua so FFT cua preamble (res.start cua ofdm_rx_ref)
%   cfo_hz : CFO uoc luong (res.cfo_hz)
%   Y      : 128 x 17 (cot 1 = LTF, 2..17 = 16 symbol du lieu)
%   cart_sat (bb_shift 2: +-8191), CORDIC rotate lam tron xuong, FFT lam tron -- nhu sim/mc rtl_model.rot_fft.
N = P.N;  SL = N + P.CP;  L = N / 2;
nn = (0:SL * 17 + N - 1).';
r = double(y(:));  r = min(max(real(r), -8191), 8191) + 1j * min(max(imag(r), -8191), 8191);
phi = cfo_hz * pi * N / P.fsb;
seg = r(n0 + nn) .* exp(-1j * phi / L * nn);
seg = floor(real(seg)) + 1j * floor(imag(seg));
Y = zeros(N, 17);
for s = 1:17, v = fft(seg(s * SL + (1:N)));  Y(:, s) = round(real(v)) + 1j * round(imag(v)); end
end

function [bb, H] = lake_ddc(y, P, opt)
% LAKE_DDC  Mo hinh DDC cua FPGA: tin hieu thuc 96 kHz -> bang goc phuc 8 kHz.
%   [bb, H] = lake_ddc(y, P)            bb = 2*LPF(y .* e^(-j*2*pi*fc*t)), lay 1/12 (float, bien do
%                                        tone = bien do y)
%   [bb, H] = lake_ddc(y, P, opt)
%     opt.gain  : gain_shift; neu co thi bb tinh theo LSB nhu dma_raw:
%                 |bb| = adc * 4096 * 2^gain * FIR_GAIN  (FIR_GAIN = 0,5 nhu app; adc = phan so FS)
%     opt.quant : true -> lam tron + bao hoa int16 (chi khi co opt.gain)
%     opt.sign  : -1 (mac dinh) tron e^(-j..); +1 de thu quy uoc nguoc
%   H : struct dap ung FIR: H.h (72 tap, tong = 1), H.resp_db(f_hz) ham tra ve dB tai tan so f
%       (lech khoi 33 kHz), dung de bu dap ung FIR.
%   FIR: 72 tap tu tcl/ofdm33_rx_bd.tcl (FIR Compiler, decimate 12). Khong can toolbox.
if nargin < 3, opt = struct(); end
h = fir_taps();
H.h = h;
H.resp_db = @(f) fir_resp_db(h, f, P.fs);
if isempty(y), bb = []; return; end
sg = 1;  if isfield(opt, 'sign'), sg = -opt.sign; end
y  = double(y(:));
n  = (0:numel(y) - 1).';
xm = y .* exp(-1j * sg * 2 * pi * P.fc / P.fs * n);
z  = conv(xm, h);
gd = (numel(h) - 1) / 2;                          % tre nhom 35,5 mau 96 kHz
z  = z(floor(gd) + 1 : floor(gd) + numel(y));
bb = 2 * z(1:P.dec:end);
if isfield(opt, 'gain') && ~isempty(opt.gain) && ~isnan(opt.gain)
    bb = bb * 4096 * 2^opt.gain * 0.5;
    if isfield(opt, 'quant') && opt.quant
        bb = complex(sat16(round(real(bb))), sat16(round(imag(bb))));
    end
end
end

function v = sat16(v)
v = min(max(v, -32768), 32767);
end

function d = fir_resp_db(h, f, fs)
n = (0:numel(h) - 1);
d = zeros(size(f));
for i = 1:numel(f)
    d(i) = 20 * log10(abs(sum(h .* exp(-2j * pi * f(i) / fs * n))) + 1e-12);
end
end

function h = fir_taps()
h = [0.000752807,0.000920901,0.001168781,0.001695484,0.001983058,0.002422575,0.002547267, ...
     0.002670707,0.002383598,0.001955289,0.001055015,-0.000056499,-0.001608554,-0.003312607, ...
     -0.005286226,-0.007198863,-0.009061883,-0.010515769,-0.011499762,-0.011664331,-0.010936769, ...
     -0.009035801,-0.005945730,-0.001512742,0.004162784,0.011066052,0.018953760,0.027638258, ...
     0.036750330,0.045971553,0.054865944,0.063064734,0.070154510,0.075814193,0.079747250, ...
     0.081767733,0.081767733,0.079747250,0.075814193,0.070154510,0.063064734,0.054865944, ...
     0.045971553,0.036750330,0.027638258,0.018953760,0.011066052,0.004162784,-0.001512742, ...
     -0.005945730,-0.009035801,-0.010936769,-0.011664331,-0.011499762,-0.010515769,-0.009061883, ...
     -0.007198863,-0.005286226,-0.003312607,-0.001608554,-0.000056499,0.001055015,0.001955289, ...
     0.002383598,0.002670707,0.002547267,0.002422575,0.001983058,0.001695484,0.001168781, ...
     0.000920901,0.000752807];
h = h / sum(h);
end

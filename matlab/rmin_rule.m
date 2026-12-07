function [rmin, how, Rs] = rmin_rule(Rn, src, x)
% RMIN_RULE  Nguong rmin cua bo phat hien khung tu muc nhieu (lenh n) va muc tin hieu neu co.
%   [rmin, how, Rs] = rmin_rule(Rn)                   chua co muc tin hieu: rmin = 8 x R_noise (nhu app goi y)
%   [rmin, how, Rs] = rmin_rule(Rn, 'tone', bb)       bb = |bb| (LSB) cua tone 33 kHz (lenh l, hoac cot |bb| cua m)
%                                                     -> rms OFDM ~ bb - 8 dB, R_signal = 128 x rms^2
%   [rmin, how, Rs] = rmin_rule(Rn, 'level', [pk crest])  dong 'level' sau g: rms OFDM = pk / crest
%   [rmin, how, Rs] = rmin_rule(Rn, 'Rs', Rs)         R_signal da biet
%   co R_signal: rmin = sqrt(R_noise x R_signal)  (trung binh nhan: cach deu nhieu va tin hieu theo dB)
%
%   R = 128 x rms^2: tong |bb|^2 tren cua so 128 mau (= 2L cua bo phat hien), cung dinh nghia voi
%   R_noise trong dong "Noise: rms <x> LSB, peak <p>, R_noise <R> -> ..." (sw/ofdm33_app.c, cmd_noise)
%   va Rn / Rs cua level_analyze. bb, pk phai do o CUNG gain_shift voi Rn (nguoi goi tu doi: x 2^dg).
%   Rs <= 0 / NaN -> quay ve 8 x R_noise.
OFDM_TONE_DB = 8;                 % rms OFDM thap hon |bb| tone cung bien do phat ~8 dB
K_NOSIG = 8;
Rs = NaN;
if nargin >= 3
    switch src
        case 'tone',  Rs = 128 * (x(1) * 10^(-OFDM_TONE_DB / 20))^2;
        case 'level', if numel(x) >= 2 && x(2) > 0, Rs = 128 * (x(1) / x(2))^2; end
        case 'Rs',    Rs = x;
        otherwise,    error('rmin_rule: nguon "%s" khong biet', src);
    end
end
if isfinite(Rs) && Rs > 0 && isfinite(Rn) && Rn > 0
    rmin = round(sqrt(Rn * Rs));
    how = sprintf('sqrt(R_noise %.0f x R_signal %.0f)', Rn, Rs);
else
    Rs = NaN;
    rmin = round(K_NOSIG * Rn);
    how = sprintf('%d x R_noise %.0f (chua co muc tin hieu)', K_NOSIG, Rn);
end
end

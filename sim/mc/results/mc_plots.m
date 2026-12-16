
function mc_plots(d)
f = figure('Visible','off','Position',[0 0 1200 500]);
for k = 1:2
  nm = {'awgn','4tap'};  fn = fullfile(d, ['ber_' nm{k} '.dat']);
  if ~isfile(fn), continue; end
  T = readtable(fn, 'FileType','text', 'Delimiter',' ');
  subplot(1,2,k);
  semilogy(T.snr, T.ber_raw, 'o-', T.snr, T.ber_genie, 's--', T.snr, T.ber_coded, 'd-', T.snr, T.fer, '^-'); hold on;
  lg = {'BER raw','BER genie (R1 frames)','BER coded','FER'};
  if k == 1, semilogy(T.snr, T.ber_theory, 'k:'); lg{end+1} = 'QPSK theory'; end
  gf = fullfile(d, ['genie_' nm{k} '.dat']);
  if isfile(gf)
    G = readtable(gf, 'FileType','text', 'Delimiter',' ');
    semilogy(G.snr, G.ber_raw, 'k--', G.snr, max(G.fer, 1e-6), 'k-.'); lg = [lg, {'genie BER (0.5 dB)','genie FER'}];
  end
  grid on; xlabel('SNR (dB, 4 kHz)'); ylim([1e-6 1]); title(['R1 ' nm{k}]);
  legend(lg, 'Location','southwest');
end
exportgraphics(f, fullfile(d, 'R1_ber.png')); close(f);
fn = fullfile(d, 'sync.dat');
if isfile(fn)
  T = readtable(fn, 'FileType','text', 'Delimiter',' ');
  f = figure('Visible','off','Position',[0 0 1200 400]);
  for c = 0:1
    S = T(T.chan == c, :);
    subplot(1,3,1); plot(S.snr, S.pd, 'o-'); hold on; grid on; title('Pd'); xlabel('SNR');
    subplot(1,3,2); semilogy(S.snr, S.cfo_rms_hz, 'o-'); hold on; grid on; title('CFO rms err (Hz)'); xlabel('SNR');
    subplot(1,3,3); errorbar(S.snr, S.n0_mean, S.n0_std, 'o-'); hold on; grid on; title('n0 - n0ref'); xlabel('SNR');
  end
  legend({'AWGN','4 tap'}); exportgraphics(f, fullfile(d, 'R2_sync.png')); close(f);
end
fn = fullfile(d, 'ltf_rep.dat');
if isfile(fn)
  T = readtable(fn, 'FileType','text', 'Delimiter',' ');
  f = figure('Visible','off','Position',[0 0 1200 400]);
  fs = unique(T.fade); Ms = [0 8 4];
  B = zeros(numel(fs), 3); F = B;
  for i = 1:numel(fs), for j = 1:3, r = T(T.fade == fs(i) & T.M == Ms(j), :); B(i,j) = r.ber_raw_mean; F(i,j) = r.fer; end, end
  subplot(1,2,1); bar(categorical(string(fs)), B); set(gca,'YScale','log'); grid on; title('R3 BER raw mean'); legend('M=0','M=8','M=4');
  subplot(1,2,2); bar(categorical(string(fs)), F); grid on; title('R3 FER'); legend('M=0','M=8','M=4');
  exportgraphics(f, fullfile(d, 'R3_ltf.png')); close(f);
end
fn = fullfile(d, 'doppler.dat');
if isfile(fn)
  T = readtable(fn, 'FileType','text', 'Delimiter',' ');
  f = figure('Visible','off','Position',[0 0 900 400]);
  yyaxis left; plot(T.ppm, T.pd, 'o-', T.ppm, T.fer, 's-'); ylabel('Pd / FER');
  yyaxis right; semilogy(T.ppm, max(T.ber_raw, 1e-5), 'd-'); ylabel('BER raw');
  grid on; xlabel('ppm'); title('R4 clock offset, 25 dB, 4 tap');
  exportgraphics(f, fullfile(d, 'R4_doppler.png')); close(f);
end
end

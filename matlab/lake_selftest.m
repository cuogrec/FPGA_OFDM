function [T, R0] = lake_selftest(opt)
% LAKE_SELFTEST  Kiem tra lake_channel bang du lieu tong hop (khong can board).
%   T = lake_selftest()            in bang PASS/FAIL, tra ve mang struct ket qua
%   opt.snr_list ([20 0 -10 -20])  SNR trong bang (dB) cua tin hieu so voi nhieu
%   opt.seed (1)  opt.dir (thu muc tam)  opt.plot (false)  opt.keep (false: xoa file tam)
%
%   Chuoi: make_probe -> mo hinh DDC (lake_ddc) -> kenh tap tre 0 dB @ 0, -6 dB @ 0,5 ms,
%   -12 dB @ 1,5 ms, -18 dB @ 3,0 ms (pha ngau nhien) -> CFO 1,5 Hz + bien dong pha cham
%   (0,3 rad, chu ky 12 s) -> nhieu trang phuc (400 LSB rms) -> luong tu int16 nhu phan cung
%   -> ghi .bin va file chu gia dang dump UART (16 goi x 4096 mau) -> lake_channel.
%   Chay duoc tren Octave.
if nargin < 1, opt = struct(); end
if ~isfield(opt, 'snr_list'), opt.snr_list = [20 0 -10 -20]; end
if ~isfield(opt, 'seed'), opt.seed = 1; end
if ~isfield(opt, 'dir'), opt.dir = fullfile(tempdir, 'lake_selftest'); end
if ~isfield(opt, 'plot'), opt.plot = false; end
if ~isfield(opt, 'keep'), opt.keep = false; end
guard_datadir(opt.dir, 'lake_selftest (dữ liệu tổng hợp)');   % khong ghi du lieu gia vao matlab/data
if exist(opt.dir, 'dir') ~= 7, mkdir(opt.dir); end

P = ofdm_params();  fsb = P.fsb;
[y, meta] = make_probe(P, struct('save', false, 'verbose', false));
x1 = lake_ddc(y, P);                                    % 1 vong, bien do tone = 0,9 (float)
x  = repmat(x1, 4, 1);                                  % 16 s
PER = meta.period_bb;  NREC = 16 * 4096;
D   = [0 4 12 24];  PDB = [0 -6 -12 -18];               % 0 / 0,5 / 1,5 / 3,0 ms
CFO = 1.5;  TH_A = 0.3;  TH_T = 12;  SIGN = 400;        % nhieu: rms phuc tong (LSB)
p = 10.^(PDB / 10);  dm = D / fsb * 1e3;
tau_m = sum(p .* dm) / sum(p);  tau_true = sqrt(sum(p .* (dm - tau_m).^2) / sum(p));
fprintf('lake_selftest: kenh 4 tia, tau_rms that %.3f ms, CFO %.2f Hz, nhieu %d LSB rms\n', ...
        tau_true, CFO, SIGN);

seed_rng(opt.seed);
ph  = 2 * pi * rand(1, numel(D));
h   = 10.^(PDB / 20) .* exp(1j * ph);
th0 = 2 * pi * rand;
s = zeros(size(x));
for i = 1:numel(D)
    s(D(i) + 1:end) = s(D(i) + 1:end) + h(i) * x(1:end - D(i));
end
n  = (0:numel(s) - 1).';
tt = n / fsb;
th = TH_A * sin(2 * pi * tt / TH_T + th0);
s  = s .* exp(1j * (2 * pi * CFO * tt + th));
finst = CFO + TH_A * cos(2 * pi * tt / TH_T + th0) / TH_T;   % tan so tuc thoi (Hz)
o0 = 8001 + floor(rand * PER);                                % mau dau cua ban ghi trong s (1-based)
rec = s(o0:o0 + NREC - 1);
fi  = finst(o0:o0 + NREC - 1);
c0_true = mod(-(o0 - 1), PER);                                % dau vong trong ban ghi (0-based)

% vi tri that: doan tone / chirp (de tinh SNR that va CFO that), so chirp nam tron trong ban ghi
Nv = NREC - meta.chirp_len_bb + 1;
segi = [];  fi_t = [];  n_true = 0;
for m = -1:ceil(NREC / PER)
    b = c0_true + m * PER;
    i1 = b + round(0.52 * fsb) + 1;  i2 = b + round(0.98 * fsb);
    if i1 >= 1 && i2 <= NREC, segi = [segi, i1:i2]; fi_t = [fi_t; fi(i1:i2)]; end %#ok<AGROW>
    for i = 1:6
        pk = b + meta.chirp_t0_bb(i) + 1;
        j1 = pk + 40;  j2 = pk + meta.chirp_len_bb - 41;
        if j1 >= 1 && j2 <= NREC, segi = [segi, j1:j2]; end %#ok<AGROW>
        if pk - 32 >= 1 && pk + 336 <= Nv, n_true = n_true + 1; end
    end
end
Psig = mean(abs(rec(segi)).^2);
cfo_true = mean(fi_t);
Pn_in = SIGN^2 * 0.5;                                   % nhieu trang: nua cong suat nam trong +-2 kHz
noise = SIGN / sqrt(2) * complex(randn(NREC, 1), randn(NREC, 1));

T = struct([]);
L = {};
for snr = opt.snr_list
    g  = sqrt(10^(snr / 10) * Pn_in / Psig);
    v  = g * rec + noise;
    v  = complex(sat16(round(real(v))), sat16(round(imag(v))));
    nm = sprintf('selftest_%+03d', snr);
    fb = fullfile(opt.dir, [nm '_raw.bin']);  ft = fullfile(opt.dir, [nm '_dump.txt']);
    write_bin(fb, v);  write_txt(ft, v);
    rb = read_dump_samples(fb);  rt = read_dump_samples(ft);
    same = isequal(rb, rt) && isequal(rb, v);
    R = lake_channel(ft, struct('meta', meta, 'gain', 4, 'plot', opt.plot, 'save', true, ...
                                'summary_csv', '', 'tag', nm, 'verbose', true));   % save: thu muc tam (guard)
    e = struct('snr', snr, 'R', R, 'readers_same', same);
    e.cir = cir_check(fullfile(opt.dir, [nm '_dump_cir.mat']), D, h, fsb);
    % tap
    e.tap_err = NaN(1, numel(D));
    for i = 1:numel(D)
        if ~isempty(R.path_delay_smp), e.tap_err(i) = min(abs(R.path_delay_smp - D(i))); end
    end
    e.tau_err = abs(R.tau_rms_ms - tau_true) / tau_true;
    e.snr_err = abs(R.snr_inband_db - snr);
    e.cfo_err = abs(R.cfo_mean_hz - cfo_true);
    e.c0_err  = abs(mod(R.cycle_c0 - c0_true + PER / 2, PER) - PER / 2);
    e.n_true  = n_true;
    T = [T, e]; %#ok<AGROW>
end

% them: chi co nhieu (khong phat) -> khong duoc bao co vong / chirp
v0 = complex(sat16(round(real(noise))), sat16(round(imag(noise))));
f0 = fullfile(opt.dir, 'selftest_noise_raw.bin');  write_bin(f0, v0);
R0 = lake_channel(f0, struct('meta', meta, 'gain', 4, 'plot', false, 'save', false, ...
                             'summary_csv', '', 'tag', 'selftest_noise', 'verbose', false));

% bang PASS/FAIL
fprintf('\n================ lake_selftest: PASS/FAIL ================\n');
row = @(name, cond, detail) fprintf('%-46s %-5s %s\n', name, pf(cond), detail);
allok = true;
for e = T
    s = e.snr;
    if ~e.readers_same, allok = false; end
    if s >= 0
        c = all(e.tap_err <= 1);
        row(sprintf('Tre cac tap (SNR %+d dB)', s), c, sprintf('sai %s mau (tap %s), tim duoc %s', ...
            mat2str(round(e.tap_err * 10) / 10), mat2str(D), mat2str(e.R.path_delay_smp)));
        allok = allok && c;
        c = e.tau_err <= 0.15;
        row(sprintf('tau_rms (SNR %+d dB)', s), c, sprintf('%.3f ms, that %.3f ms, sai %.1f %%', ...
            e.R.tau_rms_ms, tau_true, 100 * e.tau_err));
        allok = allok && c;
        c = e.snr_err <= 2;
        row(sprintf('snr_inband_db (SNR %+d dB)', s), c, sprintf('%.2f dB, sai %.2f dB', ...
            e.R.snr_inband_db, e.snr_err));
        allok = allok && c;
        c = e.cfo_err <= 0.1;
        row(sprintf('CFO tu tone (SNR %+d dB)', s), c, sprintf('%.3f Hz, that %.3f Hz, sai %.3f Hz', ...
            e.R.cfo_mean_hz, cfo_true, e.cfo_err));
        allok = allok && c;
        % (them) *_cir.mat phai la CIR DA KHU dap ung he do: H suy tu tap khop H_inst trong bang, va khop kenh that
        k = e.cir;
        % ca cua so (cir_win): khop gan tuyet doi; tap da chon (bo tap duoi san nhieu = khu nhieu): noi theo SNR
        c = k.ok && k.nmse_win_db <= -30 && k.nmse_inst_db <= ternary(s >= 20, -20, -15) && ...
            k.rms_inst_db <= ternary(s >= 20, 0.5, 1.5);
        row(sprintf('(them) _cir.mat khop H_inst (SNR %+d dB)', s), c, sprintf( ...
            'cua so NMSE %.1f dB; %d tap: NMSE %.1f dB, |H| sai rms %.2f dB', k.nmse_win_db, k.ntap, ...
            k.nmse_inst_db, k.rms_inst_db));
        allok = allok && c;
        c = k.ok && k.rms_true_db <= ternary(s >= 20, 1, 2) && k.edge_db >= -3;
        row(sprintf('(them) |H| tu _cir.mat = kenh that (SNR %+d dB)', s), c, sprintf( ...
            '|H| sai rms %.2f dB, mep bang %.1f dB (chua khu: ~-25 dB)', k.rms_true_db, k.edge_db));
        allok = allok && c;
    end
    if s >= -10
        c = e.R.n_chirp == e.n_true;
        row(sprintf('Phat hien chirp (SNR %+d dB)', s), c, sprintf('%d / %d chirp, che do %s', ...
            e.R.n_chirp, e.n_true, e.R.chirp_mode));
        allok = allok && c;
    else
        c = e.R.cycle_found && e.c0_err <= 2;
        row(sprintf('Pha vong, che do SNR thap (SNR %+d dB)', s), c, sprintf( ...
            'z %.1f, c0 sai %g mau, %d/%d chirp vuot nguong, che do %s', e.R.cycle_z, e.c0_err, ...
            e.R.n_chirp, e.n_true, e.R.chirp_mode));
        allok = allok && c;
    end
    if s >= 20
        c = e.R.ofdm_crc_ok >= 1;                       % giai duoc: it nhat 1 khung CRC (FEC) dung
        row(sprintf('Khung OFDM (SNR %+d dB)', s), c, sprintf('%d khung, CRC dung %d, SNR %.1f dB', ...
            e.R.ofdm_found, e.R.ofdm_crc_ok, e.R.ofdm_snr_db));
        allok = allok && c;
    end
    if ~e.readers_same
        row(sprintf('Doc .txt = .bin (SNR %+d dB)', s), false, 'hai file cho mau khac nhau');
    end
end
c = strcmp(R0.chirp_mode, 'none');
row('(them) Chi nhieu: khong bao co chirp', c, sprintf('che do %s, z %.1f, tone %.1f dB', ...
    R0.chirp_mode, R0.cycle_z, R0.tone_peak_db));
allok = allok && c;
% (them) dump co / khong co khung OFDM va chirp phai tra CUNG bo truong (loi H2 cua test_ho:
% "Number of fields in structure arrays being concatenated do not match"), va gom bang cell duoc
Rall = [{T.R}, {R0}];
nofdm = cellfun(@(r) r.ofdm_found, Rall);
f1 = fieldnames(Rall{1});
same = all(cellfun(@(r) isequal(fieldnames(r), f1), Rall));
try, Rcat = [Rall{:}]; okcat = numel(Rcat) == numel(Rall); catch, okcat = false; end
c = same && okcat && any(nofdm > 0) && any(nofdm == 0);
row('(them) Co / khong co OFDM: cung bo truong', c, sprintf('%d truong, khung OFDM moi ca %s, ghep [R...] %s', ...
    numel(f1), mat2str(nofdm), ternary(okcat, 'OK', 'LOI')));
allok = allok && c;
Rold = rmfield(Rall{1}, {'ofdm_snr_db', 'ofdm_cfo_hz', 'ofdm_nfix', 'ltf_f_hz', 'ltf_H_db'});   % gia ket qua ban cu
v = lake_collect([Rall, {Rold}], 'ofdm_snr_db');
c = numel(v) == numel(Rall) + 1 && isnan(v(end)) && isequal(numel(lake_collect([Rall, {Rold}], 'chirp_mode')), numel(Rall) + 1);
row('(them) lake_collect gom ket qua khac truong', c, sprintf('ofdm_snr_db %s', mat2str(round(v * 10) / 10)));
allok = allok && c;
% (them) chan ghi nham du lieu gia vao matlab/data (guard_datadir): board gia / XSCT gia / phat lai
[c, detail] = check_guard(f0, meta);
row('(them) Chạy giả không ghi được vào matlab\data', c, detail);
allok = allok && c;
fprintf('Doc file chu (gia dump UART) va .bin: %s\n', pf(all([T.readers_same])));
fprintf('==> %s\n', ternary(allok, 'TAT CA PASS', 'CO MUC FAIL'));
if ~opt.keep
    delete(fullfile(opt.dir, 'selftest_*'));
end
end

function k = cir_check(fc, D, h, fsb)
% So |H| suy tu tap trong *_cir.mat voi (1) H_inst trung binh luu cung file, (2) kenh tong hop that.
% Chi so tren cac bin |H_inst| >= -10 dB so trung binh (dB o ho sau khong on dinh).
k = struct('ok', false, 'nmse_win_db', NaN, 'nmse_inst_db', NaN, 'rms_inst_db', NaN, 'rms_true_db', NaN, 'edge_db', NaN, 'ntap', 0);
if exist(fc, 'file') ~= 2, return; end
s = load(fc);  c = s.ch;
f = c.H_f_hz(:);  Hi = c.H(:);
Hc = exp(-2j * pi * f * c.delay_smp(:).' / fsb) * c.taps(:);
m  = abs(Hi).^2 >= 0.1 * mean(abs(Hi).^2);
Hw = exp(-2j * pi * f * c.win_smp(:).' / fsb) * c.cir_win(:);
k.nmse_win_db = 10 * log10(sum(abs(Hw - Hi).^2) / sum(abs(Hi).^2));
k.nmse_inst_db = 10 * log10(sum(abs(Hc - Hi).^2) / sum(abs(Hi).^2));
db = @(x) 20 * log10(abs(x) / sqrt(mean(abs(x).^2)));     % x da loc theo m
k.rms_inst_db = sqrt(mean((db(Hc(m)) - db(Hi(m))).^2));
% kenh that: tre so voi tia manh nhat (D(1) = 0, 0 dB). Lake_channel co the chon chieu DDC nguoc -> thu ca f va -f
Ht = exp(-2j * pi * f * D(:).' / fsb) * h(:);
Hf = exp(-2j * pi * (-f) * D(:).' / fsb) * h(:);
k.rms_true_db = min(sqrt(mean((db(Hc(m)) - db(Ht(m))).^2)), sqrt(mean((db(Hc(m)) - db(Hf(m))).^2)));
% mep bang (|f| > 1700 Hz): |H| trung binh so voi ca bang -- tap chua khu cho ~-25 dB
e = abs(f) > 1700;
k.edge_db = 10 * log10(mean(abs(Hc(e)).^2) / mean(abs(Hc).^2));
k.ntap = numel(c.taps);
k.ok = true;
end

function [ok, detail] = check_guard(f0, meta)
% guard_datadir phai: chan matlab/data va thu muc con (ca duong dan tuong doi / co '..'), cho qua thu muc tam
% va thu muc anh em ten bat dau bang "data"; tu nhan ra board gia (serialport.m ngoai MATLAB tren path);
% ofdm33_gui phat lai / rx_log / lake_channel voi board gia phai bao loi truoc khi ghi.
here = fileparts(mfilename('fullpath'));  data = fullfile(here, 'data');
blocked = @(fn) is_err(fn);
r = struct();
r.data    = blocked(@() guard_datadir(data, 'thử'));
r.sub     = blocked(@() guard_datadir(fullfile(data, 'gui_x', 'uart.log'), 'thử'));
r.dotdot  = blocked(@() guard_datadir(fullfile(here, 'sw_x', '..', 'data', 'ho_y'), 'thử'));
old = pwd;  cd(here);
r.rel     = blocked(@() guard_datadir(fullfile('data', 'z'), 'thử'));
cd(old);
r.tmp     = ~blocked(@() guard_datadir(fullfile(tempdir, 'ofdm33_test'), 'thử'));
r.sibling = ~blocked(@() guard_datadir(fullfile(here, 'data_cu'), 'thử'));
r.real    = ~blocked(@() guard_datadir(data));                         % chay that, khong board gia: cho qua
r.gui     = blocked(@() ofdm33_gui('replay', f0, 'datadir', data));    % loi truoc khi mo cua so
% board gia: thu muc tam co serialport.m dat len dau path
md = fullfile(tempdir, 'lake_selftest_mock');  if exist(md, 'dir') ~= 7, mkdir(md); end
fid = fopen(fullfile(md, 'serialport.m'), 'w');  fprintf(fid, 'function s = serialport(varargin)\ns = [];\nend\n');  fclose(fid);
addpath(md);  rehash;
try
    r.mock_det = guard_datadir();
    r.mock     = blocked(@() guard_datadir(data));
    r.rxlog    = blocked(@() rx_log('s', 'dir', data));
    r.lake     = blocked(@() lake_channel(f0, struct('meta', meta, 'gain', 4, 'plot', false, 'save', false, ...
                                    'summary_csv', fullfile(data, 'lake_summary.csv'), 'verbose', false)));
    r.mock_tmp = ~blocked(@() guard_datadir(fullfile(tempdir, 'ofdm33_test')));
catch err
    r.mock_err = false;  fprintf(2, 'check_guard: %s\n', err.message);
end
rmpath(md);  rehash;
r.unmock = ~guard_datadir();
f = fieldnames(r);  v = cellfun(@(k) r.(k), f);
ok = all(v);
detail = sprintf('%d/%d ca', nnz(v), numel(v));
if ~ok, detail = [detail ', sai: ' strjoin(f(~v).', ' ')]; end
end

function y = is_err(fn)
y = false;
try, fn(); catch err, y = strcmp(err.identifier, 'ofdm33:fakeIntoData'); end
end

function seed_rng(s)
try
    rng(s, 'twister');
catch
    rand('state', s); randn('state', s); %#ok<RAND>
end
end

function v = sat16(v), v = min(max(v, -32768), 32767); end
function s = pf(c), if c, s = 'PASS'; else, s = 'FAIL'; end, end
function s = ternary(c, a, b), if c, s = a; else, s = b; end, end

function write_bin(f, v)
fid = fopen(f, 'wb');
fwrite(fid, [real(v(:)).'; imag(v(:)).'], 'int16', 0, 'ieee-le');
fclose(fid);
end

function write_txt(f, v)
% giong dau ra lenh 'd' cua app (rev 3.7/3.8)
fid = fopen(f, 'wb');
fprintf(fid, 'd\r\npackets of 4096 samples (0.512 s each) [4]: %d\r\n', numel(v) / 4096);
fprintf(fid, 'XSCT alternative: mrd -bin -file raw.bin 0x00100000 %d\r\n', numel(v));
fprintf(fid, 'RAW_BEGIN %d\r\n', numel(v));
fprintf(fid, '%d,%d\r\n', [real(v(:)).'; imag(v(:)).']);
fprintf(fid, 'RAW_END\r\n> ');
fclose(fid);
end

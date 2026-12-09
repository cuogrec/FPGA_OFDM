%% ======================================================================
%  CANH BAO app rev 3.9: e quay vong off -> FEC -> REP2, kiem s sau khi chuyen (script nay viet cho e bat/tat 0/1).
%  test_be_bientd.m -- T3: DU TRU CONG SUAT TRONG BE (~10-15 phut)
%    Giam bien do phat tung buoc; moi buoc 100 khung thu (che do test, FEC).
%    Moi buoc tu chon gain_shift va rmin (AGC TAT) de khong bi:
%      - bao hoa (dinh <= ~0,34 FS), va
%      - rmin chan mat khung yeu (rmin <= Rs/4) hay qua sat nhieu (>= 16 Rn khi du cho).
%    Nhieu be nhay theo dot: moi buoc do 'n' 3 lan (cach ~1 s), rmin tinh tu TRUNG VI;
%    Rn_min / Rn_med / Rn_max cua tung buoc duoc in va ghi vao CSV.
%    Dung khi 2 buoc lien tiep < 50 % khung dung.
%
%  Truoc khi chay: DONG TERA TERM. Nuoc yen, khong cham vao be / dau do / num am luong.
%  Muc tham chieu lay tu T1 (be_T1, 30/11): amp 0,3 -> dinh ADC -45,1 dBFS.
%  Neu doi khoang cach / chiet ap NE5532: chay lai test_vitri va sua T.ref_peak_dbfs.
%  ======================================================================
clear; clc;

%% ---------------- THIET LAP ----------------
T.port   = 'COM6';
T.device = 'Scarlett';
T.tag    = 'be_T3';
T.note   = 'be';
T.thr    = 180;
T.amps   = [0.9 0.3 0.1 0.05 0.03 0.02 0.015 0.01 0.007 0.005 0.003 0.002];
T.frames = 100;
T.preroll_s = 2.0;
T.ref_amp       = 0.3;     % tu T1
T.ref_peak_dbfs = -45.1;   % dinh ADC (dBFS) o T.ref_amp
T.crest   = 3.0;           % he so dinh OFDM (dinh / rms)
T.pk_max  = 700;           % dinh bang goc toi da (FS = 2048) khi chon gain
T.gmin    = 2;  T.gmax = 6;
T.k_noise = 16;            % rmin >= 16 x nang luong nhieu khi tin hieu du manh
T.rmin_floor = 1500;
T.n_noise     = 3;         % so lan do nhieu ('n') moi buoc; rmin dung trung vi
T.noise_gap_s = 1.0;       % khoang cach giua cac lan do nhieu

P   = ofdm_params();
PER = (P.N + P.CP) * P.frame_syms / P.fsb + 0.150;      % 0,51 s (khoang nghi 150 ms)

%% ---------------- CHUAN BI ----------------
st = board_status(T.port);
if isnan(st.agc), error('Khong doc duoc trang thai board (app rev 3.x?).'); end
if ~isnan(st.ltf) && st.ltf ~= 0, rx_log('f', 'value', 0, 'port', T.port); end
rx_log('t', 'value', T.thr, 'port', T.port);
ensure(T.port, 'fec',  'e', 1);
ensure(T.port, 'test', 'k', 1);
ensure(T.port, 'agc',  'a', 0);
devid = find_device(T.device);
pl = ofdm_fec_payloads('test', 50, P);
input('Nuoc YEN, khong cham vao be. Enter de bat dau... ', 's');

R = [];  nbad = 0;
fprintf('\n amp   dB    gain  Rn(tv)   rmin     dung/ky vong  mat  nham  bitsua TB  max  ADC dBFS  Rn_min  Rn_max\n');
for amp = T.amps
    % --- chon gain_shift: lon nhat ma dinh <= pk_max
    pk = @(g) 2048 * 10^((T.ref_peak_dbfs + 6.02 * g) / 20) * amp / T.ref_amp;
    g = T.gmin;
    for gg = T.gmin:T.gmax, if pk(gg) <= T.pk_max, g = gg; end, end
    set_gain(T.port, g);
    % --- do nhieu o gain nay (khong phat gi): nhieu be nhay theo dot -> do
    %     T.n_noise lan, lay TRUNG VI de mot lan trung dot nhieu khong lam sai rmin
    Rns = NaN(1, T.n_noise);
    for kn = 1:T.n_noise
        if kn > 1, pause(T.noise_gap_s); end
        o = rx_log('n', 'port', T.port);
        Rns(kn) = tok(strjoin(o.lines, ' '), 'R_noise (\d+)');
        if isnan(Rns(kn)), error('Khong doc duoc R_noise tu lenh n.'); end
    end
    Rn = median(Rns);
    fprintf('   amp %5.3f gain %d: R_noise = %s -> trung vi %d\n', amp, g, ...
            strjoin(arrayfun(@(v) sprintf('%d', v), Rns, 'UniformOutput', false), ' / '), round(Rn));
    % --- rmin: giua nhieu va tin hieu, nhung khong chan khung yeu
    Rs   = 128 * (pk(g) / T.crest)^2;
    rmin = max(T.k_noise * Rn, sqrt(Rn * Rs));
    rmin = min(rmin, Rs / 4);
    rmin = round(max(rmin, T.rmin_floor));
    rx_log('r', 'value', rmin, 'port', T.port);
    % --- phat + thu
    S = struct('fc', P.fc, 'amp', amp, 'gap_ms', 150, 'preroll_ms', T.preroll_s * 1000, ...
               'papr_clip_db', Inf, 'repeat', ceil((T.frames + 10) / 50));
    y = ofdm_tx_signal(pl, P, S);
    po = audioplayer(y, P.fs, 24, devid);  play(po);  pause(0.3);
    out = rx_log('g', 'N', T.frames, 'secs', (T.frames + 8) * PER + T.preroll_s + 5, 'idle', 12, ...
                 'tag', sprintf('%s_amp%05.3f', T.tag, amp), 'port', T.port, 'note', T.note);
    stop(po);  pause(1.0);
    r = classify_p(out.rows, PER * 1000);
    [pkdb, ~] = adc_peak(out.files{2});
    row = [amp, 20 * log10(amp / 0.9), g, Rn, rmin, r.ok, r.expected, r.ok_pct, r.missed, r.junk, ...
           r.raw_mean, r.raw_max, pkdb, min(Rns), Rn, max(Rns)];
    R = [R; row]; %#ok<AGROW>
    fprintf('%5.3f %5.1f  %d   %7.0f  %7d   %3d/%-3d (%3.0f%%)  %3d  %3d    %6.1f  %4g   %6.1f   %7d %7d\n', ...
            row(1), row(2), g, Rn, rmin, r.ok, r.expected, r.ok_pct, r.missed, r.junk, ...
            r.raw_mean, r.raw_max, pkdb, min(Rns), max(Rns));
    if r.ok_pct < 50, nbad = nbad + 1; else, nbad = 0; end
    if nbad >= 2, fprintf('2 buoc lien tiep < 50%% -> dung.\n'); break; end
end

%% ---------------- KET QUA ----------------
fprintf('\n================ KET QUA T3 (du tru cong suat) ================\n');
fprintf(' amp    dB re 0,9  gain   Rn_min   Rn_med   Rn_max   rmin      khung dung     bit sua TB  bat nham  ADC dBFS\n');
for i = 1:size(R, 1)
    fprintf('%6.3f   %6.1f     %d  %7d  %7.0f  %7d  %8d   %3d/%-3d %4.0f%%   %6.1f     %3d     %6.1f\n', ...
            R(i, 1), R(i, 2), R(i, 3), R(i, 14), R(i, 15), R(i, 16), R(i, 5), R(i, 6), R(i, 7), R(i, 8), ...
            R(i, 11), R(i, 10), R(i, 13));
end
k90 = find(R(:, 8) >= 90, 1, 'last');
if ~isempty(k90)
    fprintf('\nMuc thap nhat con >= 90%% khung dung: amp %.3f (%.1f dB so voi 0,9; %.1f dB so voi 0,3)\n', ...
            R(k90, 1), R(k90, 2), 20 * log10(R(k90, 1) / 0.3));
end
d = fullfile(fileparts(mfilename('fullpath')), 'data');
f = fullfile(d, sprintf('T3_%s_%s.csv', T.tag, datestr(now, 'yyyymmdd_HHMMSS')));
fid = fopen(f, 'w');
if fid > 0
    fprintf(fid, 'amp,db_re09,gain,Rn,rmin,ok,expected,ok_pct,missed,junk,raw_mean,raw_max,adc_peak_dbfs,Rn_min,Rn_med,Rn_max\n');
    fprintf(fid, '%.4f,%.2f,%d,%g,%d,%d,%d,%.1f,%d,%d,%.2f,%g,%.1f,%d,%g,%d\n', R.');
    fclose(fid);  fprintf('Da luu %s\n', f);
end

%% ======================================================================
function set_gain(port, gain)
% '+'/'-' tat AGC va doi rmin theo; rmin duoc dat lai sau do
for k = 1:12
    st = board_status(port);
    if st.gain == gain, return; end
    if st.gain < gain, rx_log('+', 'port', port); else, rx_log('-', 'port', port); end
end
error('Khong dat duoc gain_shift %d.', gain);
end

function [pk_db, g] = adc_peak(logf)
pk_db = NaN;  g = NaN;
try
    s = fileread(logf);
    t = regexp(s, 'level: last peak (\d+), max \d+ of 2048, crest [\d.]+ \| gain_shift (\d+)', 'tokens', 'once');
    if ~isempty(t)
        pk = str2double(t{1});  g = str2double(t{2});
        pk_db = 20 * log10(max(pk, 1) / 2048) - 6.02 * g;
    end
catch
end
end

function r = classify_p(rows, per_ms)
% khung bat nham: KHONG dung CRC VA (lech nhip > 5 ms, hoac > 200 bit kenh sai)
r = struct('ok', 0, 'real', 0, 'junk', 0, 'expected', 0, 'missed', 0, 'ok_pct', 0, ...
           'raw_mean', NaN, 'raw_max', NaN);
if isempty(rows), return; end
t = rows(:, 1);  raw = rows(:, 7);  ok = rows(:, 3) == 1;
ref = t(find(ok, 1));  if isempty(ref), ref = t(1); end
ph  = mod(t - ref + per_ms / 2, per_ms) - per_ms / 2;
bad = ~ok & (abs(ph) > 5 | raw > 200);
if ~any(ok), bad = false(size(ok)); end
g = rows(~bad, :);
r.junk = sum(bad);  r.real = size(g, 1);  r.ok = sum(g(:, 3));
if r.real
    r.expected = round((max(g(:, 1)) - min(g(:, 1))) / per_ms) + 1;
    r.missed   = max(r.expected - r.real, 0);
    r.ok_pct   = 100 * r.ok / r.expected;
    r.raw_mean = mean(g(:, 7));  r.raw_max = max(g(:, 7));
end
end

function ensure(port, field, key, want)
st = board_status(port);
if isnan(st.(field)), error('Khong doc duoc "%s" tu lenh s.', field); end
if st.(field) ~= want, rx_log(key, 'port', port); end
end

function st = board_status(port)
for k = 1:2
    o = rx_log('s', 'port', port);
    s = strjoin(o.lines, ' ');
    if ~isempty(regexp(s, 'agc \d', 'once')), break; end
    pause(1.0);
end
st.gain = tok(s, 'gain_shift (\d+)');  st.rmin = tok(s, 'rmin (\d+)');
st.test = tok(s, 'test (\d)');  st.fec = tok(s, 'fec (\d)');  st.agc = tok(s, 'agc (\d)');
st.ltf  = tok(s, 'ltf (\d+)');
end

function v = tok(s, pat)
t = regexp(s, pat, 'tokens', 'once');
if isempty(t), v = NaN; else, v = str2double(t{1}); end
end

function id = find_device(name)
info = audiodevinfo;
names = {info.output.Name};
k = find(~cellfun(@isempty, regexpi(names, name)), 1);
if isempty(k), error('Khong thay thiet bi "%s". Co: %s', name, strjoin(names, ' | ')); end
id = info.output(k).ID;
fprintf('Phat qua: %s\n', names{k});
end

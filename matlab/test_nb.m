%% ======================================================================
%  test_nb.m -- CHONG NHIEU BANG HEP TREN PL (bitstream rev 4 + app rev 3.9), docs/build_rev4/TEST_REV4.md muc 4
%  Muc dich: co lap tac dung cua PL (ofdm_sync_sc, nb_off = gpio_cfg bit 27). Vi vay:
%    - tu dong muc (AGC) TAT, gain_shift va rmin CO DINH, GIONG NHAU cho ca nb BAT va nb TAT
%      (app rev 3.4+ doi luat rmin theo nb khi AGC bat -> ban cu khong tach duoc PL va phan mem);
%    - khung FEC thuong (lenh e quay vong off -> FEC -> REP2: script bam e va doc lai s den khi fec 1).
%  Bang do (moi o T.frames khung), cho nb BAT roi nb TAT:
%    khong tone | tone 32 kHz 0 / +6 / +10 dB (theo rms OFDM) | chi tone +6 dB 30 s | im lang 30 s
%  rmin: T.rmin = [] -> tu chon TRUOC khi do bang, KHONG co tone: lenh n (R_noise) + phat tone 33 kHz
%        bien do T.amp, lenh l (|bb|) -> rmin = sqrt(R_noise x R_signal) (rmin_rule.m). Hoac gan so.
%  Log: matlab/data/rev4_<yyyymmdd>/ (CSV/log tung luot g, runs.csv, NB_results_*.txt).
%  Truoc khi chay: DONG TERA TERM; da nap bitstream rev 4 + app rev 3.9. ~45 phut.
%  ======================================================================
clear; clc;

T.port   = 'COM6';
T.device = 'Scarlett';
T.note   = 'be rev4';
T.thr    = 180;
T.amp    = 0.3;
T.gain   = 4;
T.rmin   = [];                  % [] = tu chon (xem tren); so = dung gia tri nay cho ca bang
T.tones  = [-Inf 0 6 10];       % dB so voi rms OFDM; -Inf = khong tone
T.frames = 60;
T.c_secs = 30;                  % chi tone / im lang
T.c_db   = 6;
T.nbs    = [1 0];               % 1 = chong nhieu BAT (nb_off 0), 0 = TAT (nb_off 1)
T.preroll_s = 2.0;
T.dir    = fullfile(fileparts(mfilename('fullpath')), 'data', ['rev4_' datestr(now, 'yyyymmdd')]);

P   = ofdm_params();
PER = (P.N + P.CP) * P.frame_syms / P.fsb + 0.150;
if ~exist(T.dir, 'dir'), mkdir(T.dir); end

%% ---------------- thiet lap board ----------------
st = board_status(T.port);
if isnan(st.nb) || isnan(st.ltf), error('App chua co lenh p / f: nap app rev 3.9.'); end
ensure(T.port, 'agc', 'a', 0);                       % AGC TAT truoc khi chinh gain
st = board_status(T.port);
set_gain(T.port, st.gain, T.gain);
rx_log('t', 'value', T.thr, 'port', T.port);
rx_log('f', 'value', 0, 'port', T.port);             % khung thuong, khong lap LTF
set_fec(T.port, 1);
ensure(T.port, 'test', 'k', 1);
devid = find_device(T.device);

%% ---------------- rmin (mot gia tri cho ca bang) ----------------
if isempty(T.rmin)
    input('Chon rmin: KHONG phat gi. Bam Enter de do nhieu (lenh n)... ', 's');
    o  = rx_log('n', 'port', T.port);
    Rn = tok(strjoin(o.lines, ' '), 'R_noise ([\d.]+)');
    fprintf('Phat tone 33 kHz bien do %.2f, do |bb| (lenh l)...\n', T.amp);
    yt = ofdm_tone(P, struct('mode', 'tone', 'tone_s', 12, 'amp', T.amp, 'fc', P.fc));
    po = audioplayer(yt, P.fs, 24, devid);  play(po);  pause(1.0);
    o  = rx_log('l', 'port', T.port);
    stop(po);  pause(0.5);
    bb = tok(strjoin(o.lines, ' '), '\|bb\| ([\d.]+) LSB');
    [T.rmin, how] = rmin_rule(Rn, 'tone', bb);
    fprintf('rmin = %d  (%s, |bb| tone %.0f)\n', T.rmin, how, bb);
else
    how = 'gan tay';
end
rx_log('r', 'value', T.rmin, 'port', T.port);
st = board_status(T.port);
if st.agc ~= 0 || st.gain ~= T.gain || st.rmin ~= T.rmin || st.fec ~= 1
    error('Board khong dung thiet lap (agc %g, gain %g, rmin %g, fec %g).', st.agc, st.gain, st.rmin, st.fec);
end
R = {sprintf('Thiet lap: AGC tat, gain_shift %d, rmin %d (%s), thr %d, FEC, amp %.2f, %d khung/o', ...
             T.gain, T.rmin, how, T.thr, T.amp, T.frames)};
fprintf('-> %s\n', R{1});

pl = ofdm_fec_payloads('test', 50, P);
S  = struct('fc', P.fc, 'amp', T.amp, 'gap_ms', 150, 'preroll_ms', T.preroll_s * 1000, ...
            'papr_clip_db', Inf, 'repeat', ceil((T.frames + 10) / 50));
y0 = ofdm_tx_signal(pl, P, S);
on = abs(y0) > 1e-6 * max(abs(y0));  rms_s = sqrt(mean(y0(on) .^ 2));

%% ---------------- bang do ----------------
for nb = T.nbs
    ensure(T.port, 'nb', 'p', nb);
    for db = T.tones
        if isinf(db), y = y0; nm = 'khongtone'; else, y = add_tone(y0, 32000, db, T.amp, P); nm = sprintf('tone%+03d', db); end
        r = measure(sprintf('NB%d_%s', nb, nm), y, T, P, PER, devid);
        R{end+1} = sprintf('nb %s | %-10s: %3d/%3d khung dung (%5.1f%%), bat nham %d, bit sua TB %.1f', ...
            onoff(nb), nm, r.ok, r.expected, r.ok_pct, r.junk, r.raw_mean); %#ok<SAGROW>
        fprintf('-> %s\n', R{end});
    end
    % chi tone +c_db
    t  = (0:round(T.c_secs * P.fs) - 1).' / P.fs;
    yt = sqrt(2) * rms_s * 10^(T.c_db / 20) * sin(2 * pi * 32000 * t);
    yt = min(max(yt, -0.99), 0.99);
    fprintf('\n===== nb %s: CHI TONE %+d dB, %d s =====\n', onoff(nb), T.c_db, T.c_secs);
    po = audioplayer(yt, P.fs, 24, devid);  play(po);  pause(0.3);
    out = rx_log('g', 'N', 1000, 'secs', T.c_secs - 1, 'idle', T.c_secs + 10, ...
                 'tag', sprintf('NB%d_chitone%+03d', nb, T.c_db), 'port', T.port, 'note', T.note, 'dir', T.dir);
    stop(po);  pause(1.0);
    R{end+1} = sprintf('nb %s | chi tone %+d dB %d s: %d lan phat hien nham', onoff(nb), T.c_db, T.c_secs, nrows(out)); %#ok<SAGROW>
    fprintf('-> %s\n', R{end});
    % im lang
    fprintf('\n===== nb %s: IM LANG %d s (khong phat) =====\n', onoff(nb), T.c_secs);
    out = rx_log('g', 'N', 1000, 'secs', T.c_secs, 'idle', T.c_secs + 10, ...
                 'tag', sprintf('NB%d_imlang', nb), 'port', T.port, 'note', T.note, 'dir', T.dir);
    R{end+1} = sprintf('nb %s | im lang %d s: %d lan phat hien nham', onoff(nb), T.c_secs, nrows(out)); %#ok<SAGROW>
    fprintf('-> %s\n', R{end});
end
ensure(T.port, 'nb', 'p', 1);

fprintf('\n================ TOM TAT CHONG NHIEU BANG HEP (rev 4) ================\n');
f = fullfile(T.dir, sprintf('NB_results_%s.txt', datestr(now, 'yyyymmdd_HHMMSS')));
fid = fopen(f, 'w');
for k = 1:numel(R), fprintf('%s\n', R{k}); if fid > 0, fprintf(fid, '%s\n', R{k}); end, end
if fid > 0, fclose(fid); fprintf('Da luu %s\n', f); end

%% ======================================================================
function n = nrows(out)
if isfield(out, 'rows'), n = size(out.rows, 1); else, n = 0; end
end

function r = measure(tag, y, T, P, PER, devid)
fprintf('\n===== %s =====\n', tag);
po = audioplayer(y, P.fs, 24, devid);  play(po);  pause(0.3);
out = rx_log('g', 'N', T.frames, 'secs', (T.frames + 8) * PER + T.preroll_s + 5, 'idle', 12, ...
             'tag', tag, 'port', T.port, 'note', T.note, 'dir', T.dir);
stop(po);  pause(1.0);
rows = [];  if isfield(out, 'rows'), rows = out.rows; end
r = classify_p(rows, PER * 1000);
end

function s = onoff(nb)
if nb, s = 'BAT'; else, s = 'TAT'; end
end

function y = add_tone(y, f0, rel_db, amp, P)
% tron tone f0 (Hz) vao tin hieu phat; muc tone (rms) = rms OFDM + rel_db; chuan hoa lai dinh = amp
on  = abs(y) > 1e-6 * max(abs(y));
rms_s = sqrt(mean(y(on) .^ 2));
t   = (0:numel(y) - 1).' / P.fs;
y   = y + sqrt(2) * rms_s * 10^(rel_db / 20) * sin(2 * pi * f0 * t);
y   = amp * y / max(abs(y));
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
if ~any(ok), bad = false(size(ok)); end         % khong khung nao dung: tinh het la khung that (0 %)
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
st = board_status(port);
if st.(field) ~= want, error('Khong dat duoc %s = %d (doc lai %g).', field, want, st.(field)); end
end

function set_fec(port, want)
% app rev 3.9: e quay vong fec 0 -> 1 -> 2 -> 0; bam toi da 3 lan, moi lan doc lai s
for k = 1:4
    st = board_status(port);
    if st.fec == want, return; end
    rx_log('e', 'port', port);
end
error('Khong dat duoc fec %d (doc lai %g).', want, st.fec);
end

function set_gain(port, g0, g1)
while g0 < g1, rx_log('+', 'port', port); g0 = g0 + 1; end
while g0 > g1, rx_log('-', 'port', port); g0 = g0 - 1; end
end

function st = board_status(port)
o = rx_log('s', 'port', port);
s = strjoin(o.lines, ' ');
st.gain = tok(s, 'gain_shift (\d+)');  st.rmin = tok(s, 'rmin (\d+)');
st.test = tok(s, 'test (\d)');  st.fec = tok(s, 'fec (\d)');  st.agc = tok(s, 'agc (\d)');
st.nb = tok(s, 'nb (\d)');  st.ltf = tok(s, 'ltf (\d+)');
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

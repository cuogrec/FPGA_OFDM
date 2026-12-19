%% ======================================================================
%  test_soft.m -- QUYET DINH MEM O BE (bitstream rev 5 + app rev 4.0), docs/TEST_SOFT.md
%  Muc dich: so REP2 / FEC giai CUNG (soft 0, nhu rev 4) va MEM (soft 1, Viterbi mem + kep) tren CUNG tin hieu,
%  CUNG rmin, chay lien nhau o moi bien do phat. Cau hinh nhu do 09/12 va 17/12:
%    khong ampli, Focusrite max, cat dinh 7 dB, gain_shift 4 (AGC tat), thr 180, nb bat, ltf 0, T.frames khung/luot.
%  17/12 tin hieu manh hon 09/12 ~3,5 dB (REP2 A 0,2 da 150/150) -> dai bien do keo xuong thap:
%    REP2 A = 0,2 / 0,15 / 0,12 / 0,1 / 0,08;  FEC A = 0,3 / 0,2 / 0,15.
%  rmin: dau buoi lenh n (R_noise) + tone 33 kHz bien do T.tone_amp, lenh l (|bb|) -> moi bien do A:
%        rmin(A) = sqrt(R_noise x R_signal(A)) (rmin_rule.m, |bb| ti le A), khong duoi T.rmin_min va khong duoi
%        muc da bi bat nham. MOI rmin moi: g im lang T.silent_s s; co dong F -> rmin x T.rmin_step (toi da T.rmin_tries).
%  Log: matlab/data/rev5_<yyyymmdd>/ (CSV/log tung luot g, runs.csv, SOFT_results_*.txt / .csv).
%  Bang: A, rmin, che do, soft, phat hien, dung, BER kenh, thoi gian giai ma (TB / max, tu dong dung g).
%  Tieu chi (in cuoi bang): REP2 mem >= 90 % o bien do REP2 cung <= 20 %; loi (dB) o muc 90 %; khong hoi quy o
%  bien do lon; thoi gian giai max < 200 ms.
%  T.dry_run = true: KHONG can board / am thanh (board gia lap, ket qua gia) -- de kiem trinh tu lenh va bang.
%  Truoc khi chay: DONG TERA TERM; nap bitstream rev 5 + app rev 4.0 (docs/TEST_SOFT.md muc 1). ~70 phut.
%  ======================================================================
clear; clc;

T.port     = 'COM6';
T.device   = 'Scarlett';
T.note     = 'be soft';
T.thr      = 180;
T.gain     = 4;
T.clip_db  = 7;
T.frames   = 150;
T.rep2_amps = [0.2 0.15 0.12 0.1 0.08];
T.fec_amps  = [0.3 0.2 0.15];
T.softs    = [0 1];              % moi bien do: cung roi mem, lien nhau
T.clamp    = 1;                  % kep 4 x trung vi (lenh K) khi mem
T.tone_amp = 0.2;                % bien do tone 33 kHz cho lenh l (do |bb| mot lan, cac A khac ti le)
T.rmin     = [];                 % [] = theo bien do (tren); so = mot gia tri cho ca bang
T.rmin_min = 800;                % khong dat rmin duoi muc nay (09/12: g im lang o 800 -> 0 dong F)
T.silent_s = 30;  T.rmin_step = 1.5;  T.rmin_tries = 3;
T.preroll_s = 2.0;
T.dry_run  = false;
T.dir      = fullfile(fileparts(mfilename('fullpath')), 'data', ['rev5_' datestr(now, 'yyyymmdd')]);

P   = ofdm_params();
PER = (P.N + P.CP) * P.frame_syms / P.fsb + 0.150;
if T.dry_run, T.dir = fullfile(tempdir, 'test_soft_dry'); end
guard_datadir(T.dir);
if ~exist(T.dir, 'dir'), mkdir(T.dir); end
B = struct('dry', T.dry_run, 'port', T.port, 'dir', T.dir, 'note', T.note, 'log', {{}}, 'amp', NaN, 'md', '', 'per', PER, ...
           'sim', struct('gain', 2, 'rmin', 4000, 'agc', 1, 'test', 0, 'fec', 1, 'ltf', 0, 'nb', 1, 'thr', 180, ...
                         'soft', 1, 'clamp', 1, 'pl', 5), 'silent_F', [1 0 0 0 0 0]);
rng(1);

%% ---------------- thiet lap board ----------------
st = bstatus(B);
if isnan(st.soft), error('App tren board chua phai rev 4.0 (dong s khong co "soft").'); end
if st.pl ~= 5, error('Bitstream tren board khong co ngo ra mem (pl %g): nap build_soft/ofdm33_rx_rev5.bit.', st.pl); end
B = ensure(B, 'agc', 'a', 0);
st = bstatus(B);
while st.gain < T.gain, B = bcmd(B, '+'); st = bstatus(B); end
while st.gain > T.gain, B = bcmd(B, '-'); st = bstatus(B); end
B = bcmd(B, 't', 'value', T.thr);
B = bcmd(B, 'f', 'value', 0);
B = ensure(B, 'nb', 'p', 1);
B = ensure(B, 'test', 'k', 1);
B = ensure(B, 'clamp', 'K', T.clamp);
devid = [];  if ~T.dry_run, devid = find_device(T.device); end

%% ---------------- muc nhieu / tin hieu -> rmin theo bien do ----------------
Rn = NaN;  bb0 = NaN;
if isempty(T.rmin)
    if ~T.dry_run, input('Chon rmin: KHONG phat gi. Enter de do nhieu (lenh n)... ', 's'); end
    [B, o] = bcmd(B, 'n');
    Rn = tok(strjoin(o.lines, ' '), 'R_noise ([\d.]+)');
    fprintf('Phat tone 33 kHz bien do %.2f, do |bb| (lenh l)...\n', T.tone_amp);
    po = [];
    if ~T.dry_run
        yt = ofdm_tone(P, struct('mode', 'tone', 'tone_s', 12, 'amp', T.tone_amp, 'fc', P.fc));
        po = audioplayer(yt, P.fs, 24, devid);  play(po);  pause(1.0);
    end
    [B, o] = bcmd(B, 'l');
    if ~isempty(po), stop(po);  pause(0.5); end
    bb0 = tok(strjoin(o.lines, ' '), '\|bb\| ([\d.]+) LSB');
    fprintf('R_noise %.0f, |bb| tone %.0f LSB o A %.2f (gain_shift %d)\n', Rn, bb0, T.tone_amp, T.gain);
    B = bcmd(B, 'r', 'value', 4000);                   % lenh n tu dat rmin = 8 x nhieu: bo
end
R = {sprintf(['Thiet lap: bitstream rev 5 + app 4.0, AGC tat, gain_shift %d, thr %d, nb bat, ltf 0, cat dinh %g dB, ' ...
              '%d khung/luot, kep %d; R_noise %.0f, |bb| tone %.0f @ A %.2f'], T.gain, T.thr, T.clip_db, T.frames, ...
              T.clamp, Rn, bb0, T.tone_amp)};
fprintf('-> %s\n', R{1});

%% ---------------- bang do ----------------
modes = {'rep2', T.rep2_amps; 'fec', T.fec_amps};
RES = struct('mode', {}, 'amp', {}, 'rmin', {}, 'soft', {}, 'detected', {}, 'ok', {}, 'expected', {}, 'ok_pct', {}, ...
             'junk', {}, 'chber', {}, 'erased', {}, 'dec_avg', {}, 'dec_max', {}, 'nsoft', {}, 'nhard', {}, 'file', {});
checked = zeros(0, 2);                                 % [rmin so dong F] cac lan g im lang
floor_r = T.rmin_min;                                  % rmin khong duoi muc nay (tang khi im lang bi bat nham)
for im = 1:size(modes, 1)
    md = modes{im, 1};  fecv = ifs(strcmp(md, 'rep2'), 2, 1);
    B = set_fec(B, fecv);
    pl = ifs(strcmp(md, 'rep2'), ofdm_rep2_payloads('test', 50, P), ofdm_fec_payloads('test', 50, P));
    for A = modes{im, 2}
        % ---- rmin cho bien do nay ----
        if ~isempty(T.rmin), rm = T.rmin;
        else, rm = round(rmin_rule(Rn, 'tone', bb0 * A / T.tone_amp)); end
        rm = max(rm, floor_r);
        for k = 0:T.rmin_tries
            j = find(checked(:, 1) == rm, 1);
            if isempty(j)
                B = bcmd(B, 'r', 'value', rm);
                fprintf('\n===== g im lang %d s, rmin %d =====\n', T.silent_s, rm);
                [B, o] = bcmd(B, 'g', 'N', 1000, 'secs', T.silent_s, 'idle', T.silent_s + 10, ...
                              'tag', sprintf('SOFT_imlang_r%d', rm), 'silent', true);
                checked(end + 1, :) = [rm, size(o.rows, 1)]; %#ok<SAGROW>
                j = size(checked, 1);
                R{end + 1} = sprintf('g im lang %d s, rmin %d: %d dong F', T.silent_s, rm, checked(j, 2)); %#ok<SAGROW>
                fprintf('-> %s\n', R{end});
            end
            if checked(j, 2) == 0 || k == T.rmin_tries, break; end
            rm = round(rm * T.rmin_step);  floor_r = max(floor_r, rm);
        end
        B = bcmd(B, 'r', 'value', rm);
        % ---- tin hieu: 50 khung thu x lap, bien do A, cat dinh ----
        S = struct('fc', P.fc, 'amp', A, 'gap_ms', 150, 'preroll_ms', T.preroll_s * 1000, ...
                   'papr_clip_db', T.clip_db, 'repeat', ceil((T.frames + 10) / 50));
        y = [];  if ~T.dry_run, y = ofdm_tx_signal(pl, P, S); end
        for sf = T.softs
            B = ensure(B, 'soft', 'S', sf);
            tag = sprintf('SOFT_%s_A%03d_s%d', md, round(A * 1000), sf);
            fprintf('\n===== %s A %.2f rmin %d soft %d =====\n', upper(md), A, rm, sf);
            po = [];
            if ~T.dry_run, po = audioplayer(y, P.fs, 24, devid);  play(po);  pause(0.3); end
            B.amp = A;  B.md = md;
            [B, o] = bcmd(B, 'g', 'N', T.frames, 'secs', (T.frames + 8) * PER + T.preroll_s + 5, 'idle', 12, 'tag', tag);
            if ~isempty(po), stop(po);  pause(1.0); end
            r = result(o, PER, md);
            RES(end + 1) = struct('mode', md, 'amp', A, 'rmin', rm, 'soft', sf, 'detected', r.real, 'ok', r.ok, ...
                                  'expected', T.frames, 'ok_pct', 100 * r.ok / T.frames, 'junk', r.junk, ...
                                  'chber', r.chber, 'erased', r.erased, 'dec_avg', r.dec_avg, 'dec_max', r.dec_max, ...
                                  'nsoft', r.nsoft, 'nhard', r.nhard, 'file', r.file); %#ok<SAGROW>
            fprintf('-> %s\n', row_str(RES(end)));
        end
    end
end
B = ensure(B, 'soft', 'S', 1);                         % de board o mac dinh

%% ---------------- bang + danh gia ----------------
hdr = sprintf('%-5s %5s %6s %4s %9s %13s %9s %8s %16s %8s', 'mode', 'A', 'rmin', 'soft', 'phat hien', 'dung', ...
              'BER kenh', 'xoa*', 'giai ma TB/max', 'bat nham');
R{end + 1} = '';  R{end + 1} = hdr;
for k = 1:numel(RES), R{end + 1} = row_str(RES(k)); end %#ok<SAGROW>
R{end + 1} = '* xoa: REP2 cung = cap ban sao khac nhau; REP2 mem = bit ma |lambda1 + lambda2| <= 2 (trung binh / khung)';
R = [R, verdict(RES)];
fprintf('\n================ TOM TAT QUYET DINH MEM (rev 5 + app 4.0) ================\n');
stamp = datestr(now, 'yyyymmdd_HHMMSS');
f = fullfile(T.dir, sprintf('SOFT_results_%s.txt', stamp));
fid = fopen(f, 'w');
for k = 1:numel(R), fprintf('%s\n', R{k}); if fid > 0, fprintf(fid, '%s\n', R{k}); end, end
if fid > 0, fclose(fid); fprintf('Da luu %s\n', f); end
fc = fullfile(T.dir, sprintf('SOFT_results_%s.csv', stamp));
fid = fopen(fc, 'w');
if fid > 0
    fprintf(fid, 'mode,amp,rmin,soft,frames,detected,ok,ok_pct,junk,chber,erased_mean,dec_avg_ms,dec_max_ms,n_soft,n_hard,file\n');
    for k = 1:numel(RES)
        s = RES(k);
        fprintf(fid, '%s,%g,%d,%d,%d,%d,%d,%.1f,%d,%.4g,%.4g,%.4g,%.4g,%g,%g,%s\n', s.mode, s.amp, s.rmin, s.soft, ...
                s.expected, s.detected, s.ok, s.ok_pct, s.junk, s.chber, s.erased, s.dec_avg, s.dec_max, s.nsoft, s.nhard, s.file);
    end
    fclose(fid);  fprintf('Da luu %s\n', fc);
end
if T.dry_run, fprintf('\nCHAY KHO: trinh tu lenh UART\n%s\n', strjoin(B.log, ' ')); end

%% ======================================================================
function r = result(o, PER, md)
rows = o.rows;
c = classify_frames(rows, PER * 1000);
r = struct('real', c.real, 'ok', c.ok, 'junk', c.junk, 'chber', NaN, 'erased', NaN, 'dec_avg', NaN, 'dec_max', NaN, ...
           'nsoft', NaN, 'nhard', NaN, 'file', '');
if ~isempty(rows)
    x = rows(:, 7);  x = x(~isnan(x));                  % raw_err = bit kenh sai (REP2 cung: xoa + 2 x sua; mem: sua)
    if ~isempty(x), r.chber = sum(x) / (1792 * numel(x)); end
    if strcmp(md, 'rep2'), e = rows(:, 8);  e = e(~isnan(e));  if ~isempty(e), r.erased = mean(e); end, end
end
if isfield(o, 'summary')
    sm = o.summary;
    if isfield(sm, 'dec_avg'), r.dec_avg = sm.dec_avg;  r.dec_max = sm.dec_max;  r.nsoft = sm.soft;  r.nhard = sm.hard; end
end
if isfield(o, 'files') && ~isempty(o.files), [~, r.file] = fileparts(o.files{1}); end
end

function s = row_str(x)
s = sprintf('%-5s %5.2f %6d %4d %5d/%-3d %5d/%-3d %3.0f%% %9.2e %8s %16s %8d', upper(x.mode), x.amp, x.rmin, x.soft, ...
            x.detected, x.expected, x.ok, x.expected, x.ok_pct, x.chber, ifs(isnan(x.erased), '-', sprintf('%.0f', x.erased)), ...
            ifs(isnan(x.dec_max), '-', sprintf('%.1f / %.1f ms', x.dec_avg, x.dec_max)), x.junk);
end

function L = verdict(RES)
% tieu chi docs/TEST_SOFT.md muc 5
L = {'', 'DANH GIA:'};
if isempty(RES), return; end
for md = {'rep2', 'fec'}
    h = RES(strcmp({RES.mode}, md{1}) & [RES.soft] == 0);  s = RES(strcmp({RES.mode}, md{1}) & [RES.soft] == 1);
    if isempty(h) || isempty(s), continue; end
    [~, ih] = sort([h.amp]);  h = h(ih);  [~, is] = sort([s.amp]);  s = s(is);
    a90h = a_at(h, 90);  a90s = a_at(s, 90);
    g = 20 * log10(a90h / a90s);
    L{end + 1} = sprintf('%s: bien do dat 90 %% khung dung: cung %s, mem %s -> loi %s', upper(md{1}), fa(a90h), fa(a90s), ...
                         ifs(isfinite(g), sprintf('%.1f dB', g), 'chua xac dinh (mo rong dai bien do)')); %#ok<AGROW>
    k = find([h.ok_pct] <= 20 & ismember([h.amp], [s.amp]));
    for j = k
        sj = s([s.amp] == h(j).amp);
        L{end + 1} = sprintf('  A %.2f: cung %.0f %% (<= 20 %%) -> mem %.0f %% : %s', h(j).amp, h(j).ok_pct, sj.ok_pct, ...
                             ifs(sj.ok_pct >= 90, 'DAT (>= 90 %)', 'CHUA DAT')); %#ok<AGROW>
    end
    if isempty(k), L{end + 1} = sprintf('  %s cung chua xuong <= 20 %% o bien do nao: ha bien do de thay vach', upper(md{1})); end %#ok<AGROW>
    am = max([h.amp]);  hm = h([h.amp] == am);  sm = s([s.amp] == am);
    L{end + 1} = sprintf('  A lon nhat %.2f: cung %.0f %%, mem %.0f %% -> %s', am, hm.ok_pct, sm.ok_pct, ...
                         ifs(sm.ok_pct >= hm.ok_pct - 2, 'khong hoi quy', 'HOI QUY')); %#ok<AGROW>
end
dm = max([RES([RES.soft] == 1).dec_max]);
if isempty(dm) || isnan(dm), L{end + 1} = 'Thoi gian giai: khong doc duoc (dong dung g)';
else, L{end + 1} = sprintf('Thoi gian giai max (mem) %.1f ms: %s', dm, ifs(dm < 200, 'DAT (< 200 ms)', 'CHUA DAT')); end
d0 = RES([RES.soft] == 0);
if ~isempty(d0) && all(isnan([d0.nsoft]) | [d0.nsoft] == 0)
    L{end + 1} = 'soft 0: moi khung 224 byte, giai cung (nhu rev 4) -- so voi bang 09/12 / 17/12 o cung bien do';
end
end

function a = a_at(x, pct)
% bien do nho nhat (noi suy tuyen tinh theo dB) ma ti le dung >= pct; x sap tang dan theo amp
a = NaN;  p = [x.ok_pct];  A = [x.amp];
k = find(p >= pct, 1);
if isempty(k), return; end
if k == 1, a = A(1); return; end
t = (pct - p(k - 1)) / (p(k) - p(k - 1));
a = 10^((log10(A(k - 1)) * (1 - t) + log10(A(k)) * t));
end

function s = fa(a), if isnan(a), s = '?'; else, s = sprintf('A %.3f', a); end, end

%% ---------------- board (that / gia lap) ----------------
function [B, o] = bcmd(B, cmd, varargin)
a = struct();  for i = 1:2:numel(varargin), a.(varargin{i}) = varargin{i + 1}; end
silent = isfield(a, 'silent') && a.silent;
if ~B.dry
    args = {'port', B.port};
    if any(cmd == 'g'), args = [args, {'N', a.N, 'secs', a.secs, 'idle', a.idle, 'tag', a.tag, 'note', B.note, 'dir', B.dir}]; end
    if isfield(a, 'value'), args = [args, {'value', a.value}]; end
    o = rx_log(cmd, args{:});
    return;
end
s = B.sim;  o = struct('rows', zeros(0, 8), 'lines', {{}}, 'files', {{''}}, 'summary', struct());  tx = cmd;
switch cmd
    case 'a', s.agc = 1 - s.agc;
    case 'k', s.test = 1 - s.test;
    case 'p', s.nb = 1 - s.nb;
    case 'K', s.clamp = 1 - s.clamp;
    case 'S', s.soft = 1 - s.soft;
    case 'e', s.fec = mod(s.fec + 1, 3);
    case '+', s.gain = s.gain + 1;  s.rmin = s.rmin * 4;
    case '-', s.gain = s.gain - 1;  s.rmin = round(s.rmin / 4);
    case {'r', 't', 'f'}
        tx = sprintf('%s %d', cmd, a.value);
        if cmd == 'r', s.rmin = a.value; elseif cmd == 't', s.thr = a.value; else, s.ltf = a.value; end
    case 'n', o.lines = {'Noise: rms 2.6 LSB, peak 13, R_noise 880 -> rmin = 7040 (8x)'};  s.rmin = 7040;
    case 'l', o.lines = {'Tone: |bb| 160 LSB (peak 171), ADC ~ -40.1 dBFS (+/-3 dB), offset +0.10 Hz (+3 ppm)'};
    case 'g'
        if silent
            nF = 0;  if ~isempty(B.silent_F), nF = B.silent_F(1);  B.silent_F(1) = []; end
            o.rows = repmat([0 0 0 0 200 ifs(s.soft == 1, 1792, 224) 600 NaN], nF, 1);
            tx = sprintf('g im lang (rmin %d) -> %d dong F', s.rmin, nF);
        else
            % mo hinh gia: ti le dung logistic theo dB, mem lech 2,5 dB (REP2) / 1,5 dB (FEC)
            a0 = ifs(strcmp(B.md, 'rep2'), 0.14, 0.25) * 10^(-ifs(s.soft == 1, ifs(strcmp(B.md, 'rep2'), 2.5, 1.5), 0) / 20);
            pok = 1 ./ (1 + exp(-(20 * log10(B.amp / a0)) / 0.8));
            n = a.N;  okv = double(rand(n, 1) < pok);
            o.rows = [600 + 1000 * B.per * (0:n - 1).', mod(0:n - 1, 50).', okv, 0.1 * ones(n, 1), 20 * (1 - okv), ...
                      ifs(s.soft == 1, 1792, 224) * ones(n, 1), round(1792 * 0.05 * (0.14 / B.amp)) * ones(n, 1), ...
                      ifs(strcmp(B.md, 'rep2'), 30, NaN) * ones(n, 1)];
            o.summary = struct('dec_avg', ifs(s.soft == 1, 4.1, 1.2), 'dec_max', ifs(s.soft == 1, 11.3, 3.5), ...
                               'soft', ifs(s.soft == 1, sum(okv), 0), 'hard', 0);
            tx = sprintf('g N %d (%s A %.2f rmin %d soft %d)', n, B.md, B.amp, s.rmin, s.soft);
        end
end
B.sim = s;
if cmd ~= 's', B.log{end + 1} = strtok(tx);  fprintf('  UART> %s\n', tx); end
end

function st = bstatus(B)
if B.dry
    s = B.sim;
    st = struct('gain', s.gain, 'rmin', s.rmin, 'test', s.test, 'fec', s.fec, 'agc', s.agc, 'ltf', s.ltf, 'nb', s.nb, ...
                'soft', s.soft, 'clamp', s.clamp, 'pl', s.pl);
    return;
end
st = struct('gain', NaN, 'rmin', NaN, 'test', NaN, 'fec', NaN, 'agc', NaN, 'ltf', NaN, 'nb', NaN, 'soft', NaN, 'clamp', NaN, 'pl', NaN);
for t = 1:2                                            % lan s dau co the chi dung g dang chay
    o = rx_log('s', 'port', B.port);
    for i = 1:numel(o.lines)
        [k, x] = app_parse_line(o.lines{i});
        if strcmp(k, 'status'), f = fieldnames(st); for j = 1:numel(f), st.(f{j}) = x.(f{j}); end, return; end
    end
    pause(1.0);
end
end

function B = ensure(B, field, key, want)
for k = 1:3
    st = bstatus(B);
    if isnan(st.(field)), error('Khong doc duoc "%s" tu lenh s.', field); end
    if st.(field) == want, return; end
    B = bcmd(B, key);
end
st = bstatus(B);
if st.(field) ~= want, error('Khong dat duoc %s = %d (doc lai %g).', field, want, st.(field)); end
end

function B = set_fec(B, want)
for k = 1:4                                            % e quay vong 0 -> 1 -> 2 -> 0, doc lai s moi lan
    st = bstatus(B);
    if st.fec == want, return; end
    B = bcmd(B, 'e');
end
error('Khong dat duoc fec %d.', want);
end

function v = tok(s, pat)
t = regexp(s, pat, 'tokens', 'once');
if isempty(t), v = NaN; else, v = str2double(t{1}); end
end

function y = ifs(c, a, b), if c, y = a; else, y = b; end, end

function id = find_device(name)
info = audiodevinfo;
names = {info.output.Name};
k = find(~cellfun(@isempty, regexpi(names, name)), 1);
if isempty(k), error('Khong thay thiet bi "%s". Co: %s', name, strjoin(names, ' | ')); end
id = info.output(k).ID;
fprintf('Phat qua: %s\n', names{k});
end

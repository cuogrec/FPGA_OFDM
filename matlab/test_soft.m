%% ======================================================================
%  test_soft.m -- QUYET DINH MEM O BE (bitstream rev 5 + app rev 4.0), docs/TEST_SOFT.md
%  Muc dich: so REP2 / FEC giai CUNG (soft 0, nhu rev 4) va MEM (soft 1, Viterbi mem + kep) tren CUNG tin hieu,
%  CUNG rmin, chay lien nhau o moi bien do phat. Cau hinh nhu do 09/12 va 17/12:
%    khong ampli, Focusrite max, cat dinh 7 dB, gain_shift 4 (AGC tat), thr 180, nb bat, ltf 0, T.frames khung/luot.
%  17/12 tin hieu manh hon 09/12 ~3,5 dB (REP2 A 0,2 da 150/150) -> dai bien do keo xuong, buoc ~1-1,5 dB quanh vach:
%    REP2 A = 0,2 / 0,17 / 0,15 / 0,135 / 0,12 / 0,1;  FEC A = 0,3 / 0,25 / 0,2 / 0,17 / 0,15.
%  rmin: dau buoi lenh n (R_noise) + tone 33 kHz bien do T.tone_amp, lenh l (|bb|) -> moi bien do A:
%        rmin(A) = sqrt(R_noise x R_signal(A)) (rmin_rule.m, |bb| ti le A), khong duoi T.rmin_min va khong duoi
%        muc da bi bat nham. MOI rmin moi: g im lang T.silent_s s; co dong F -> rmin x T.rmin_step (toi da T.rmin_tries);
%        rmin da tang ma im lang sach -> thanh san cho cac bien do sau. Het so lan ma van co dong F -> CANH BAO lon
%        (in ngay + ghi vao SOFT_results), dung rmin cuoi cho bien do nay, KHONG nang san (rmin khong leo mai).
%  Dem khung (soft_frame_count.m, KHONG dung classify_frames):
%    phat hien = bo dem cua board (dong dung g: "detected n"); dung = dong F CRC dung;
%    phat = so o nhip khung tu dong F dung nhip dau den cuoi (round((t cuoi - t dau) / chu ky) + 1); mat = o khong co F;
%    bat nham = CRC sai VA lech nhip (CRC sai dung nhip = loi giai ma); khong co khung dung lam moc -> NaN;
%    dung % = dung / phat. det_pct = (phat - mat) / phat < 95 % -> canh bao, bien do do khong dung de tinh dB.
%    mat dau luot: suy tu seq cua khung dung dau tien (phat tu seq 0, 50 khung lap lai), cong vao mat va phat (cot "mdau");
%      > T.head_max khung -> canh bao rieng: co the g bat dau tre hon luc phat. Khong co khung dung -> khong ro, khong cong.
%    luot thieu: so dong F < T.frames -> canh bao, bien do do cung khong dung (phat du ~168 khung trong thoi gian cho nen
%      thieu dong F la da mat >= ~10 %).
%    t_ms cua app lay SAU khi giai ma -> khung giai hong den tre (09/12: 9-12 ms): cua so nhip [-5, 5 + tre] ms,
%    tre = max(15, thoi gian giai max cua luot) (T.late_ms = [] ) hoac T.late_ms (0 = doi xung +/-5 ms).
%    BER kenh: luot cung = moi dong F (nhu cu); luot mem = CHI khung CRC dung (ghi ro o cot "tren").
%  Log: matlab/data/rev5_<yyyymmdd>/ (CSV/log tung luot g, runs.csv, SOFT_results_*.txt / .csv).
%  Tieu chi CHINH: loi REP2 >= 1,5 dB o muc 90 % khung dung (A90 cung / A90 mem, noi suy theo dB).
%  Phu: mem >= 90 % o bien do cung <= 20 %; khong hoi quy o bien do lon nhat; giai ma max < 200 ms; soft 0 = rev 4.
%  T.softs: [0 1] (mac dinh) / [1 0] / 1 / 0; T.rep2_amps hoac T.fec_amps = [] -> bo loai do.
%  T.dry_run = true: KHONG can board / am thanh (board gia lap, ket qua gia) -- de kiem trinh tu lenh va bang.
%  Truoc khi chay: DONG TERA TERM; nap bitstream rev 5 + app rev 4.0 (docs/TEST_SOFT.md muc 1). ~80 phut.
%  ======================================================================
clear; clc;

T.port     = 'COM6';
T.device   = 'Scarlett';
T.note     = 'be soft';
T.thr      = 180;
T.gain     = 4;
T.clip_db  = 7;
T.frames   = 150;
T.rep2_amps = [0.2 0.17 0.15 0.135 0.12 0.1];
T.fec_amps  = [0.3 0.25 0.2 0.17 0.15];
T.softs    = [0 1];              % moi bien do: cung roi mem, lien nhau
T.clamp    = 1;                  % kep 4 x trung vi (lenh K) khi mem
T.tone_amp = 0.2;                % bien do tone 33 kHz cho lenh l (do |bb| mot lan, cac A khac ti le)
T.rmin     = [];                 % [] = theo bien do (tren); so = mot gia tri cho ca bang
T.rmin_min = 800;                % khong dat rmin duoi muc nay (09/12: g im lang o 800 -> 0 dong F)
T.silent_s = 30;  T.rmin_step = 1.5;  T.rmin_tries = 3;
T.late_ms  = [];                 % tre cho phep cua khung CRC sai (ms); [] = max(15, giai ma max cua luot)
T.det_min  = 95;                 % % (phat - mat) / phat toi thieu de dung bien do khi tinh dB
T.seq_len  = 50;                 % so khung thu trong mot vong phat (seq 0..49), phat tu seq 0
T.head_max = 18;                 % mat dau luot nhieu hon -> canh bao g bat dau tre (phat du 168 - 150 khung)
T.gain_db  = 1.5;                % tieu chi chinh: loi REP2 (dB)
T.preroll_s = 2.0;
T.dry_run  = false;
T.dir      = fullfile(fileparts(mfilename('fullpath')), 'data', ['rev5_' datestr(now, 'yyyymmdd')]);

P   = ofdm_params();
PER = (P.N + P.CP) * P.frame_syms / P.fsb + 0.150;     % chu ky khung (s): khung + khoang nghi 150 ms (S.gap_ms duoi)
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
              '%d khung/luot, chu ky %.0f ms, kep %d, soft %s; R_noise %.0f, |bb| tone %.0f @ A %.2f'], T.gain, T.thr, ...
              T.clip_db, T.frames, 1000 * PER, T.clamp, mat2str(T.softs), Rn, bb0, T.tone_amp)};
fprintf('-> %s\n', R{1});

%% ---------------- bang do ----------------
modes = {'rep2', T.rep2_amps; 'fec', T.fec_amps};
RES = struct('mode', {}, 'amp', {}, 'rmin', {}, 'soft', {}, 'rows', {}, 'detected', {}, 'phat', {}, 'ok', {}, ...
             'mat', {}, 'junk', {}, 'ok_pct', {}, 'det_pct', {}, 'chber', {}, 'chber_on', {}, 'chber_n', {}, ...
             'erased', {}, 'dec_avg', {}, 'dec_max', {}, 'nsoft', {}, 'nhard', {}, 'late_ms', {}, 'mat_dau', {}, 'short', {}, 'use', {}, 'file', {});
W = {};                                                % canh bao: in ngay, in lai cuoi bang, ghi vao SOFT_results
checked = zeros(0, 2);                                 % [rmin so dong F] cac lan g im lang
floor_r = T.rmin_min;                                  % rmin khong duoi muc nay (tang khi im lang bi bat nham)
for im = 1:size(modes, 1)
    md = modes{im, 1};  amps = modes{im, 2};
    if isempty(amps), continue; end
    B = set_fec(B, ifs(strcmp(md, 'rep2'), 2, 1));
    pl = [];
    if ~T.dry_run, pl = ifs(strcmp(md, 'rep2'), ofdm_rep2_payloads('test', 50, P), ofdm_fec_payloads('test', 50, P)); end
    for A = amps(:).'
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
            if checked(j, 2) == 0
                if k > 0, floor_r = max(floor_r, rm); end      % chi nang san khi rmin da tang VA im lang sach
                break;
            end
            if k == T.rmin_tries, break; end
            rm = round(rm * T.rmin_step);
        end
        if checked(j, 2) > 0
            [W, R] = warn_big(W, R, sprintf(['%s A %.3f: g im lang o rmin %d VAN CON %d dong F sau %d lan tang rmin ' ...
                     '(x %.1f) -> luot nay co the lan khung bat nham; kiem nguon nhieu / tang T.rmin_min'], upper(md), A, ...
                     rm, checked(j, 2), T.rmin_tries, T.rmin_step));
        end
        B = bcmd(B, 'r', 'value', rm);
        % ---- tin hieu: 50 khung thu x lap, bien do A, cat dinh ----
        S = struct('fc', P.fc, 'amp', A, 'gap_ms', 150, 'preroll_ms', T.preroll_s * 1000, ...
                   'papr_clip_db', T.clip_db, 'repeat', ceil((T.frames + 10) / 50));
        y = [];  if ~T.dry_run, y = ofdm_tx_signal(pl, P, S); end
        for sf = T.softs(:).'
            B = ensure(B, 'soft', 'S', sf);
            tag = sprintf('SOFT_%s_A%03d_s%d', md, round(A * 1000), sf);
            fprintf('\n===== %s A %.3f rmin %d soft %d =====\n', upper(md), A, rm, sf);
            po = [];
            if ~T.dry_run, po = audioplayer(y, P.fs, 24, devid);  play(po);  pause(0.3); end
            B.amp = A;  B.md = md;
            [B, o] = bcmd(B, 'g', 'N', T.frames, 'secs', (T.frames + 8) * PER + T.preroll_s + 5, 'idle', 12, 'tag', tag);
            if ~isempty(po), stop(po);  pause(1.0); end
            [x, wf] = result(o, PER, T, md, A, rm, sf);
            RES(end + 1) = x; %#ok<SAGROW>
            fprintf('-> %s\n', row_str(x));
            if x.short
                [W, R] = warn_big(W, R, sprintf('%s A %.3f soft %d: luot thieu: %d / %d dong F -> khong dung bien do nay de tinh dB', ...
                         upper(md), A, sf, x.rows, T.frames));
            end
            if x.mat_dau > T.head_max
                [W, R] = warn_big(W, R, sprintf(['%s A %.3f soft %d: khung dau tien nhan duoc cach dau tin hieu %d khung (> %d): ' ...
                         'co the g bat dau tre hon luc phat, khong phai mat khung -> do lai luot nay'], upper(md), A, sf, ...
                         x.mat_dau, T.head_max));
            end
            if x.det_pct < T.det_min
                [W, R] = warn_big(W, R, sprintf('%s A %.3f soft %d: mat %s / phat %s (con %.1f %% < %d %%)%s -> khong dung bien do nay de tinh dB', ...
                         upper(md), A, sf, n2s(x.mat), n2s(x.phat), floor(10 * x.det_pct) / 10, T.det_min, ...
                         ifs(isnan(x.junk), ', khong co moc nhip', '')));
            end
            if ~isempty(wf), [W, R] = warn_big(W, R, sprintf('%s A %.3f soft %d: %s', upper(md), A, sf, wf)); end
        end
    end
end
B = ensure(B, 'soft', 'S', 1);                         % de board o mac dinh

%% ---------------- bang + danh gia ----------------
R{end + 1} = '';
R{end + 1} = sprintf('%-5s %5s %6s %4s %5s %11s %13s %4s %4s %8s %9s %-6s %5s %16s', 'loai', 'A', 'rmin', 'soft', 'phat', ...
                     'phat hien', 'dung', 'mat', 'mdau', 'batnham', 'BER kenh', 'tren', 'xoa', 'giai ma TB/max');
for k = 1:numel(RES), R{end + 1} = row_str(RES(k)); end %#ok<SAGROW>
R = [R, { ...
    '  phat: so o nhip khung tu dong F dung nhip dau den cuoi (chu ky khop tu khung dung) + mdau; dung % = dung / phat', ...
    sprintf('  phat hien: bo dem cua board (gom ca bat nham); ! = khong dung de tinh dB: < %d dong F', T.frames), ...
    sprintf('       hoac (phat - mat) / phat < %d %%', T.det_min), ...
    '  mat: o nhip khong co dong F, gom mdau = khung mat truoc dong F dung nhip dau tien (suy tu seq khung dung dau)', ...
    '  bat nham: CRC sai VA lech nhip ngoai [-5, 5 + tre] ms (tre = cot late_ms trong .csv);', ...
    '       "khong co moc nhip" = ca luot khong co khung CRC dung: bat nham "-", phat / mat tinh tren moi dong F,', ...
    '       khong ro mat dau luot (mdau "-", khong cong)', ...
    '  BER kenh, cot "tren": F = moi dong F (luot cung, nhu cu); OKn = chi n khung CRC dung (luot mem: raw_err = bit', ...
    '       dau khac tu ma ma hoa lai tu ban tin giai duoc -> chi la bit kenh sai khi giai dung)', ...
    '  xoa: REP2 cung = cap ban sao khac nhau; REP2 mem = bit ma |lambda1 + lambda2| <= 2 (trung binh / khung)'}];
R = [R, verdict(RES, T)];
if ~isempty(W)
    R = [R, {'', '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!! CANH BAO !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!'}, strcat({'!!! '}, W), ...
         {'!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!'}];
end
fprintf('\n================ TOM TAT QUYET DINH MEM (rev 5 + app 4.0) ================\n');
stamp = datestr(now, 'yyyymmdd_HHMMSS');
f = fullfile(T.dir, sprintf('SOFT_results_%s.txt', stamp));
fid = fopen(f, 'w');
for k = 1:numel(R), fprintf('%s\n', R{k}); if fid > 0, fprintf(fid, '%s\n', R{k}); end, end
if fid > 0, fclose(fid); fprintf('Da luu %s\n', f); end
fc = fullfile(T.dir, sprintf('SOFT_results_%s.csv', stamp));
fid = fopen(fc, 'w');
if fid > 0
    fprintf(fid, ['mode,amp,rmin,soft,f_rows,detected,sent,ok,missed,junk,ok_pct,det_pct,chber,chber_on,chber_n,' ...
                  'erased_mean,dec_avg_ms,dec_max_ms,n_soft,n_hard,late_ms,missed_head,used,file\n']);
    for k = 1:numel(RES)
        s = RES(k);
        fprintf(fid, '%s,%g,%d,%d,%d,%g,%g,%d,%g,%g,%.1f,%.1f,%.4g,%s,%d,%.4g,%.4g,%.4g,%g,%g,%g,%g,%d,%s\n', s.mode, s.amp, ...
                s.rmin, s.soft, s.rows, s.detected, s.phat, s.ok, s.mat, s.junk, s.ok_pct, s.det_pct, s.chber, s.chber_on, ...
                s.chber_n, s.erased, s.dec_avg, s.dec_max, s.nsoft, s.nhard, s.late_ms, s.mat_dau, s.use, s.file);
    end
    fclose(fid);  fprintf('Da luu %s\n', fc);
end
if T.dry_run, fprintf('\nCHAY KHO: trinh tu lenh UART\n%s\n', strjoin(B.log, ' ')); end

%% ======================================================================
function [x, wf] = result(o, PER, T, md, A, rm, sf)
r = soft_frame_count(o.rows, o.summary, 1000 * PER, struct('late_ms', T.late_ms, 'seq_len', T.seq_len, ...
                     'frames', T.frames, 'det_min', T.det_min));
wf = r.warn;
x = struct('mode', md, 'amp', A, 'rmin', rm, 'soft', sf, 'rows', r.rows, 'detected', r.detected, 'phat', r.phat, ...
           'ok', r.ok, 'mat', r.mat, 'junk', r.junk, 'ok_pct', r.ok_pct, 'det_pct', r.det_pct, 'chber', r.chber, ...
           'chber_on', r.chber_on, 'chber_n', r.chber_n, 'erased', NaN, 'dec_avg', NaN, 'dec_max', NaN, ...
           'nsoft', NaN, 'nhard', NaN, 'late_ms', r.late_ms, 'mat_dau', r.mat_dau, 'short', r.short, 'use', r.use, 'file', '');
if strcmp(md, 'rep2'), x.erased = r.erased; end
sm = o.summary;
if isfield(sm, 'dec_avg'), x.dec_avg = sm.dec_avg;  x.dec_max = sm.dec_max;  x.nsoft = sm.soft;  x.nhard = sm.hard; end
if isfield(o, 'files') && ~isempty(o.files), [~, x.file] = fileparts(o.files{1}); end
end

function s = row_str(x)
s = sprintf('%-5s %5.3f %6d %4d %5s %11s %13s %4s %4s %8s %9s %-6s %5s %16s', upper(x.mode), x.amp, x.rmin, x.soft, ...
            n2s(x.phat), sprintf('%s%s', n2s(x.detected), ifs(x.use, ' ', '!')), ...
            sprintf('%d (%s)', x.ok, pct_s(x.ok_pct)), n2s(x.mat), n2s(x.mat_dau), n2s(x.junk), e2s(x.chber), ...
            ifs(strcmp(x.chber_on, 'ok'), sprintf('OK%d', x.chber_n), 'F'), ...
            ifs(isnan(x.erased), '-', sprintf('%.0f', x.erased)), ...
            ifs(isnan(x.dec_max), '-', sprintf('%.1f / %.1f ms', x.dec_avg, x.dec_max)));
if isnan(x.junk), s = [s '  khong co moc nhip, khong ro mat dau luot']; end       % ca luot khong co khung CRC dung
end

function L = verdict(RES, T)
% tieu chi docs/TEST_SOFT.md muc 6; chinh: loi REP2 >= T.gain_db
L = {'', sprintf('DANH GIA (tieu chi chinh: loi REP2 >= %.1f dB o muc 90 %% khung dung):', T.gain_db)};
if isempty(RES), L{end + 1} = '  khong co luot nao'; return; end
main = 'CHUA KET LUAN (khong co luot REP2 cung + mem)';
for md = {'rep2', 'fec'}
    X = RES(strcmp({RES.mode}, md{1}));
    if isempty(X), continue; end
    M = upper(md{1});
    amps = unique([X.amp]);
    low = amps(arrayfun(@(a) any(~[X([X.amp] == a).use]), amps));
    if ~isempty(low)
        L{end + 1} = sprintf('  %s: bo A = %s khi tinh dB (luot thieu dong F hoac (phat - mat) / phat < %d %%)', M, strjoin(arrayfun(@(a) ...
                             sprintf('%.3f', a), low, 'UniformOutput', false), ', '), T.det_min); %#ok<AGROW>
    end
    h = X([X.soft] == 0 & ~ismember([X.amp], low));  s = X([X.soft] == 1 & ~ismember([X.amp], low));
    [~, i1] = sort([h.amp]);  h = h(i1);  [~, i2] = sort([s.amp]);  s = s(i2);
    if (isempty(h) || isempty(s)) && any([X.soft] == 0) && any([X.soft] == 1)
        L{end + 1} = sprintf('  %s: khong con bien do nao dung duoc cho ca cung va mem (mat khung qua nhieu)', M); %#ok<AGROW>
        if strcmp(md{1}, 'rep2'), main = 'CHUA KET LUAN: REP2 mat khung qua nhieu, kiem rmin / muc tin hieu roi do lai'; end
        continue;
    end
    if isempty(h) || isempty(s)
        L{end + 1} = sprintf('  %s: chi co luot %s -> khong so duoc cung / mem', M, ifs(isempty(s), 'cung', 'mem')); %#ok<AGROW>
        if ~isempty(X([X.soft] == 1)) && isempty(h)
            for x = X([X.soft] == 1), L{end + 1} = sprintf('    mem A %.3f: %d dung (%s)', x.amp, x.ok, pct_s(x.ok_pct)); end %#ok<AGROW>
        end
        continue;
    end
    [ah, fh] = a_at(h, 90);  [as, fs] = a_at(s, 90);
    [gs, gv, gk] = gain_str(ah, fh, as, fs);
    L{end + 1} = sprintf('  %s: A90 cung %s, mem %s -> loi %s', M, a_str(ah, fh), a_str(as, fs), gs); %#ok<AGROW>
    if strcmp(md{1}, 'rep2')
        switch gk
            case 0,  ok = gv >= T.gain_db;
            case 1,  ok = ifs(gv >= T.gain_db, true, NaN);          % chi biet loi >= gv
            case -1, ok = ifs(gv < T.gain_db, false, NaN);          % chi biet loi <= gv
            otherwise, ok = NaN;
        end
        if isnan(ok)
            main = 'CHUA KET LUAN: mo rong dai bien do REP2 cho ca cung va mem cat 90 %';
        elseif ok
            main = sprintf('DAT (loi REP2 %s >= %.1f dB)', gs, T.gain_db);
        else
            main = sprintf('CHUA DAT (loi REP2 %s < %.1f dB)', gs, T.gain_db);
        end
    end
    % phu: mem >= 90 % o bien do cung <= 20 %
    k = find([h.ok_pct] <= 20 & ismember([h.amp], [s.amp]));
    for j = k
        sj = s([s.amp] == h(j).amp);
        L{end + 1} = sprintf('    A %.3f: cung %s (<= 20 %%) -> mem %s : %s', h(j).amp, pct_s(h(j).ok_pct), pct_s(sj.ok_pct), ...
                             ifs(sj.ok_pct >= 90, 'dat (>= 90 %)', 'chua dat')); %#ok<AGROW>
    end
    if isempty(k), L{end + 1} = sprintf('    %s cung chua xuong <= 20 %% o bien do nao', M); end %#ok<AGROW>
    am = max(intersect([h.amp], [s.amp]));
    if ~isempty(am)
        hm = h([h.amp] == am);  sm = s([s.amp] == am);
        L{end + 1} = sprintf('    A lon nhat %.3f: cung %s, mem %s -> %s', am, pct_s(hm.ok_pct), pct_s(sm.ok_pct), ...
                             ifs(sm.ok_pct >= hm.ok_pct - 2, 'khong hoi quy', 'HOI QUY')); %#ok<AGROW>
    end
end
L{end + 1} = ['  => TIEU CHI CHINH: ' main];
xs = RES([RES.soft] == 1);  dm = max([xs.dec_max]);
if isempty(dm) || isnan(dm), L{end + 1} = '  Thoi gian giai (mem): khong co / khong doc duoc (dong dung g)';
else, L{end + 1} = sprintf('  Thoi gian giai max (mem) %.1f ms: %s', dm, ifs(dm < 200, 'dat (< 200 ms)', 'CHUA DAT')); end
d0 = RES([RES.soft] == 0);
if ~isempty(d0)
    L{end + 1} = '  soft 0: khung 224 byte, giai cung (nhu rev 4) -- so voi bang 09/12 / 17/12 o cung bien do';
end
end

function [a, f] = a_at(x, pct)
% bien do dat pct % khung dung, x sap tang theo amp. Cat tu duoi: tren bien do cuoi cung con < pct.
% f = 0 noi suy (theo dB); -1: moi bien do da >= pct -> A90 <= A(1); +1: chua bien do nao vuot -> A90 > A(end)
p = [x.ok_pct];  A = [x.amp];
j = find(~(p >= pct), 1, 'last');
if isempty(j), a = A(1);  f = -1;  return; end
if j == numel(A), a = A(end);  f = 1;  return; end
t = (pct - p(j)) / (p(j + 1) - p(j));
a = 10^(log10(A(j)) * (1 - t) + log10(A(j + 1)) * t);  f = 0;
end

function s = a_str(a, f)
switch f
    case 0,  s = sprintf('A %.3f', a);
    case -1, s = sprintf('<= A %.3f', a);
    otherwise, s = sprintf('> A %.3f', a);
end
end

function [s, g, k] = gain_str(ah, fh, as, fs)
% loi = 20 log10(A90 cung / A90 mem); k = 0 chinh xac, 1 can duoi (>=), -1 can tren (<=), NaN khong xac dinh
g = 20 * log10(ah / as);
if fh == 0 && fs == 0, k = 0;  s = sprintf('%.1f dB', g);
elseif fh >= 0 && fs <= 0, k = 1;  s = sprintf('>= %.1f dB', g);
elseif fh <= 0 && fs >= 0, k = -1; s = sprintf('<= %.1f dB', g);
else, k = NaN;  s = 'chua xac dinh (ca hai A90 deu ngoai dai bien do)';
end
end

function [W, R] = warn_big(W, R, msg)
W{end + 1} = msg;
fprintf(2, '\n!!!!!!!!!!!!!!!!!!!!!!!!!!!!!! CANH BAO !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n!!! %s\n', msg);
fprintf(2, '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n\n');
R{end + 1} = ['!!! CANH BAO: ' msg];
end

function s = n2s(v), if isempty(v) || isnan(v), s = '-'; else, s = sprintf('%d', round(v)); end, end
function s = e2s(v), if isnan(v), s = '-'; else, s = sprintf('%.2e', v); end, end
function s = pct_s(v), if isnan(v), s = '- %'; else, s = sprintf('%.0f %%', v); end, end

%% ---------------- board (that / gia lap) ----------------
function [B, o] = bcmd(B, cmd, varargin)
a = struct();  for i = 1:2:numel(varargin), a.(varargin{i}) = varargin{i + 1}; end
silent = isfield(a, 'silent') && a.silent;
if ~B.dry
    args = {'port', B.port};
    if any(cmd == 'g'), args = [args, {'N', a.N, 'secs', a.secs, 'idle', a.idle, 'tag', a.tag, 'note', B.note, 'dir', B.dir}]; end
    if isfield(a, 'value'), args = [args, {'value', a.value}]; end
    o = rx_log(cmd, args{:});
    if ~isfield(o, 'rows'), o.rows = zeros(0, 8); end
    if ~isfield(o, 'summary'), o.summary = struct(); end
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
        sf = s.soft == 1;  by = ifs(sf, 1792, 224);  r2 = strcmp(B.md, 'rep2');
        if silent
            nF = 0;  if ~isempty(B.silent_F), nF = B.silent_F(1);  B.silent_F(1) = []; end
            o.rows = repmat([0 0 0 0 200 by 600 NaN], nF, 1);
            o.summary = struct('detected', nF);
            tx = sprintf('g im lang (rmin %d) -> %d dong F', s.rmin, nF);
        else
            % mo hinh gia: ti le dung logistic theo dB (mem lech 2,5 dB REP2 / 1,5 dB FEC), phat hien giam duoi A ~0,09,
            % khung giai hong den tre 5..dec_max ms (t_ms sau giai ma), 1 % bat nham truoc khung (khung that mat)
            a0 = ifs(r2, 0.14, 0.25) * 10^(-ifs(sf, ifs(r2, 2.5, 1.5), 0) / 20);
            ad = ifs(r2, 0.085, 0.13);
            dmax = ifs(sf, 11.3, 3.5);  per = 1000 * B.per;  ber = 0.05 * 0.14 / B.amp;
            pdet = 1 / (1 + exp(-(20 * log10(B.amp / ad)) / 0.8));
            pok  = 1 / (1 + exp(-(20 * log10(B.amp / a0)) / 0.8));
            rows = zeros(0, 8);  nok = 0;
            for k = 0:floor((1000 * a.secs - 2000) / per)   % nhu that: ~168 khung trong thoi gian cho
                if size(rows, 1) >= a.N, break; end
                tk = 2000 + per * k;
                if rand < 0.01
                    rows(end + 1, :) = [round(tk - 40 - 30 * rand), randi(255), 0, 0.1, 400, by, 900, ifs(r2, 450, NaN)]; %#ok<AGROW>
                    continue;
                end
                if rand > pdet, continue; end
                okk = rand < pok;  nok = nok + okk;
                raw = round(1792 * ifs(okk || ~sf, ber, 0.25) * (0.8 + 0.4 * rand));
                rows(end + 1, :) = [round(tk + ifs(okk, 0, 5 + (dmax - 5) * rand)), mod(k, 50), okk, 0.1, ...
                                    ifs(okk, 0, 30), by, raw, ifs(r2, round(raw / 3), NaN)]; %#ok<AGROW>
            end
            o.rows = rows;
            o.summary = struct('detected', size(rows, 1) + (rand < 0.3), 'dec_avg', ifs(sf, 4.1, 1.2), 'dec_max', dmax, ...
                               'soft', ifs(sf, nok, 0), 'hard', 0);
            tx = sprintf('g N %d (%s A %.3f rmin %d soft %d)', a.N, B.md, B.amp, s.rmin, s.soft);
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

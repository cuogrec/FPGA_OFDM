%% ======================================================================
%  test_ltf.m -- LAP LTF TREN PL (bitstream rev 4 + app rev 3.9), docs/build_rev4/TEST_REV4.md muc 3
%  Cac luot (TX S.ltf_rep / board lenh f), moi luot T.frames khung FEC thuong:
%    3a  0 / 0   khung cu (360 ms)           ky vong ~ 60/60
%    3b  4 / 4   LTF sau moi 4 symbol (420 ms) ky vong ~ 60/60 (hong het -> PL chua co ltf_rep)
%    3c  8 / 8   LTF sau moi 8 symbol (380 ms) ky vong ~ 60/60
%    3d  4 / 0   CO Y LECH                    ky vong hong gan het: chung minh PL that su dung ltf_rep
%  AGC TAT, gain_shift va rmin co dinh (T.gain, T.rmin) cho moi luot; khung FEC (e quay vong
%  off -> FEC -> REP2: script bam e va doc lai s den khi fec 1). Tuy chon: T.conds = {'yen', 'dichuyen'}
%  de lap lai khi di chuyen dau thu ~10 cm/s.
%  Log: matlab/data/rev4_<yyyymmdd>/ (CSV/log tung luot g, runs.csv, LTF_results_*.txt).
%  Truoc khi chay: DONG TERA TERM; da nap bitstream rev 4 + app rev 3.9. ~10 phut moi dieu kien.
%  ======================================================================
clear; clc;
T.port   = 'COM6';
T.device = 'Scarlett';
T.out_ch = 1;
T.note   = 'be rev4';
T.thr    = 180;
T.amp    = 0.3;
T.gain   = 4;
T.rmin   = 1200;
T.frames = 60;
T.preroll_s = 2.0;
T.runs   = [0 0; 4 4; 8 8; 4 0];        % [TX ltf_rep, board ltf] tung luot
T.names  = {'3a', '3b', '3c', '3d_lech'};
T.conds  = {'yen'};                     % them 'dichuyen' neu con thoi gian
T.dir    = fullfile(fileparts(mfilename('fullpath')), 'data', ['rev4_' datestr(now, 'yyyymmdd')]);
if ~exist(T.dir, 'dir'), mkdir(T.dir); end

st = board_status(T.port);
if isnan(st.ltf) || isnan(st.nb), error('App chua co lenh f / p: nap app rev 3.9.'); end
ensure(T.port, 'agc', 'a', 0);
st = board_status(T.port);
set_gain(T.port, st.gain, T.gain);
rx_log('t', 'value', T.thr, 'port', T.port);
rx_log('r', 'value', T.rmin, 'port', T.port);
set_fec(T.port, 1);
ensure(T.port, 'test', 'k', 1);
ensure(T.port, 'nb',   'p', 1);
st = board_status(T.port);
if st.agc ~= 0 || st.gain ~= T.gain || st.rmin ~= T.rmin || st.fec ~= 1
    error('Board khong dung thiet lap (agc %g, gain %g, rmin %g, fec %g).', st.agc, st.gain, st.rmin, st.fec);
end
devid = find_device(T.device);
R = {sprintf('Thiet lap: AGC tat, gain_shift %d, rmin %d, thr %d, FEC, nb bat, amp %.2f, %d khung/luot', ...
             T.gain, T.rmin, T.thr, T.amp, T.frames)};
res = [];

for c = 1:numel(T.conds)
    if strcmp(T.conds{c}, 'yen')
        input('De nuoc YEN, khong cham vao be. Bam Enter de bat dau... ', 's');
    else
        input('Di chuyen dau thu deu ~10 cm/s suot cac luot, roi bam Enter... ', 's');
    end
    for k = 1:size(T.runs, 1)
        Mtx = T.runs(k, 1);  Mrx = T.runs(k, 2);
        P   = ofdm_params(Mtx);
        PER = (P.N + P.CP) * P.frame_syms / P.fsb + 0.150;
        pl  = ofdm_fec_payloads('test', 50, P);
        S   = struct('fc', P.fc, 'amp', T.amp, 'gap_ms', 150, 'preroll_ms', T.preroll_s * 1000, ...
                     'papr_clip_db', Inf, 'repeat', ceil((T.frames + 10) / 50));
        y   = ofdm_tx_signal(pl, P, S);
        y2  = zeros(numel(y), 2);  y2(:, T.out_ch) = y;
        rx_log('f', 'value', Mrx, 'port', T.port);
        st = board_status(T.port);
        if st.ltf ~= Mrx, error('Board khong nhan ltf %d (doc lai %g).', Mrx, st.ltf); end
        tag = sprintf('LTF_%s_tx%d_rx%d_%s', T.names{k}, Mtx, Mrx, T.conds{c});
        fprintf('\n===== %s =====\n', tag);
        po = audioplayer(y2, P.fs, 24, devid);  play(po);  pause(0.3);
        out = rx_log('g', 'N', T.frames, 'secs', (T.frames + 8) * PER + T.preroll_s + 5, 'idle', 12, ...
                     'tag', tag, 'port', T.port, 'note', T.note, 'dir', T.dir);
        stop(po);  pause(1.0);
        rows = [];  if isfield(out, 'rows'), rows = out.rows; end
        r = classify_p(rows, PER * 1000);
        r.tx = Mtx;  r.rx = Mrx;  r.cond = T.conds{c};
        res = [res; r]; %#ok<AGROW>
        R{end+1} = sprintf('%-8s %-8s TX %d / board %d: %3d/%3d khung dung (%5.1f%%), nhan %d dong, bat nham %d, bit kenh sai TB %.1f, max %g', ...
            T.conds{c}, T.names{k}, Mtx, Mrx, r.ok, r.expected, r.ok_pct, size(rows, 1), r.junk, r.raw_mean, r.raw_max); %#ok<SAGROW>
        fprintf('-> %s\n', R{end});
    end
end
rx_log('f', 'value', 0, 'port', T.port);         % tra board ve khung cu

% ket luan tu dong (nuoc yen)
pick = @(tx, rx) find(strcmp({res.cond}, 'yen') & [res.tx] == tx & [res.rx] == rx, 1);
i00 = pick(0, 0);  i44 = pick(4, 4);  i40 = pick(4, 0);
if ~isempty(i00) && ~isempty(i44) && res(i00).ok_pct > 80
    if res(i44).ok_pct < 20
        R{end+1} = 'CANH BAO: ltf 0 tot nhung TX 4 / board 4 hong het -> PL CHUA co ltf_rep (kiem bitstream rev 4 da nap chua).';
    elseif ~isempty(i40) && res(i40).ok_pct > 50
        R{end+1} = 'CANH BAO: TX 4 / board 0 van giai duoc -> PL bo qua ltf_rep? Kiem lai.';
    elseif ~isempty(i40)
        R{end+1} = sprintf('KET LUAN: PL dung ltf_rep (TX 4 / board 4: %.0f%%, lech TX 4 / board 0: %.0f%%).', ...
                           res(i44).ok_pct, res(i40).ok_pct);
    end
end

fprintf('\n================ TOM TAT LAP LTF (rev 4) ================\n');
f = fullfile(T.dir, sprintf('LTF_results_%s.txt', datestr(now, 'yyyymmdd_HHMMSS')));
fid = fopen(f, 'w');
for k = 1:numel(R), fprintf('%s\n', R{k}); if fid > 0, fprintf(fid, '%s\n', R{k}); end, end
if fid > 0, fclose(fid); fprintf('Da luu %s\n', f); end

%% ======================================================================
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

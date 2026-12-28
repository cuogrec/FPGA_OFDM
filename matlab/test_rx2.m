%% ======================================================================
%  test_rx2.m -- BO THU THU HAI (RX2) O BE (bitstream rev 5 + app rev 4.4), docs/TEST_RX2.md
%  Muc dich: so PL mem (duong cu: bo do + giai dieu che tren FPGA, soft 1) voi RX2 (giai tu baseband tho tren A53).
%  Ca hai giai CUNG cac khung cua CUNG mot luot g -> so theo cap, moi bien do chi mot luot.
%  Bien do A trong khoi T.* va trong bang la THANG 22/12: SNR = 7 + 20 log10(A / 0,025) dB (docs/MEAS_20261224_RX2.md: 24/12
%    cung A cho SNR thap hon 7 dB). T.auto_level = true: truoc bang chay mot luot g REP2 30 khung o T.level_amp, doc SNR tu
%    dong X -> att = SNR phai co - SNR do duoc; moi bien do phat that = A * 10^(att/20), toi da 0,9. Vay cung mot A la cung
%    mot SNR o moi buoi do, khong phai tu doi dai bien do.
%  Cau hinh: khong ampli, Focusrite max, cat dinh 7 dB, gain_shift 7 (AGC tat), thr 180, nb bat, ltf 0, soft 1, kep bat,
%    che do test (lenh k), T.frames khung / luot, khoang nghi 150 ms. rmin 6000 chi anh huong PL (RX2 khong dung rmin).
%  g dung theo THOI GIAN (het tin hieu + T.tail_s), khong theo so dong F: o tin hieu yeu PL gan nhu khong ra khung nao.
%  Dem khung (rx2_slot_count.m): o nhip dung tu dong X, o k o t0 + k T, dong X thuoc o neu lech <= 15 ms;
%    phat = tu o dau toi o cuoi co dong X (cac khung sau dong X cuoi KHONG tinh: RX2 ra cham hon PL toi khoang 1 s);
%    dong F thuoc o neu t_F - t_o trong -60 ... +250 ms, ngoai moi o = bat nham;
%    "PL>RX2" = so khung PL dung ma RX2 sai hoac khong thay (mong doi 0).
%  Phan toc do (sau bang bien do): REP2 o T.speed_rep2, FEC o T.speed_fec, moi toc do T.speeds (m/s, > 0 = lai gan) mot
%    luot g. Hai dau do VAN DUNG YEN: chuyen dong gia lap bang cach co gian tin hieu phat, y = resample(y, 1500, 1500 + v)
%    -> lech tan 22 Hz moi m/s va chu ky khung PER * 1500 / (1500 + v). Can app rev 4.2 tro len (4.1 chi do +-12 Hz).
%  Phan di chuyen dau thu THAT (sau phan toc do): danh sach luot T.move_be (be) hoac T.move_xo (xo), chon bang T.place.
%    Moi luot g T.move_frames khung, script in huong dan roi cho Enter. Kieu 'yen': giu yen; 'di': dua dau THU ra xa roi lai gan
%    dau phat, quang 20 cm (xo 10 cm), theo may dem nhip; 'khuay': khuay nuoc. Muc phat thap la co y: o be, tin hieu manh
%    thi cac buoc cu da dung gan het, khong thay duoc tac dung cua bam kenh.
%    Dem tu dong X co ok = 1: how 0..5 = cac buoc cu (bang app 4.3), how >= 6 = nho bam kenh (app 4.4). Cot CFO sd kiem toc do
%    tay: 5 / 10 / 20 cm/s cho khoang 1,1 / 2,2 / 4,5 Hz. Khong co tieu chi dat / khong dat, vi toc do tay moi lan mot khac.
%    T.rec_move = true: them 2 file tho 32,8 s (FEC o T.rec_move_amp) khi dang di chuyen / khuay.
%  T.place = 'xo': chi chay phan di chuyen (nhu T.only_move = true). Trong xo tin hieu manh hon be khoang 25 dB nen do muc o
%    bien do 0,003 (cao hon thi SNR bi vang cua xo chan tren, tu chinh muc sai); att khoang -25 dB la dung.
%  Tieu chi (docs/TEST_RX2.md): RX2 khong kem PL o moi bien do; loi >= T.gain_db o muc 90 % khung dung cho ca REP2 va
%    FEC (A90 PL / A90 RX2, noi suy theo dB nhu test_soft.m, tinh theo A thang 22/12); RX2 dung >= T.speed_pct % o moi toc do;
%    thoi gian RX2 lon nhat moi goi < T.ms_max; I2S drops 0.
%  Luu: T.dir = matlab/data/rx2_<yyyymmdd>/ (CSV / log / _x.csv tung luot g, runs.csv, RX2_results_*.txt / .csv).
%  T.rec = true: ghi them 3 file tho 32,8 s (lenh D + XSCT, can cap JTAG): im lang, REP2 o T.rec_rep2, FEC o T.rec_fec;
%    giai lai tren PC bang rx2_offline(file, type) (script tu goi thu mot lan).
%  T.dry_run = true: KHONG can board / am thanh: moi luot chay nguyen app 4.4 tren bo gia lap (app_sim_build.m,
%    app_sim -run), UART cua no di qua cung parser va cach dem. T.rec khong co tac dung.
%    Phan di chuyen khi chay kho: khong cho Enter, khong ghi file tho; luot 'di' va 'khuay' co tia thu hai 0,7, tre 12 mau,
%    quay 2 Hz. T.place = 'xo' tu dat T.dry_att_db = -25.
%    T.dry_att_db: gia lap duong truyen yeu hon 22/12 bay nhieu dB (de thu tu chinh muc); T.dry_tone: tone nhieu 30 kHz (LSB).
%  T.rep2_amps hoac T.fec_amps = [] -> bo loai do;  T.speeds = [] -> bo phan toc do (T.speed_rep2 / T.speed_fec = [] -> bo
%    loai do trong phan toc do);  T.move_be / T.move_xo = {} -> bo cac luot di chuyen;
%    T.only_move = true -> bo ca bang bien do va phan toc do.
%  Truoc khi chay: DONG TERA TERM va ofdm33_gui; nap bitstream rev 5 + app rev 4.4 (docs/TEST_RX2.md muc 1). ~32 phut o be,
%    ~8 phut voi T.place = 'xo'.
%  ======================================================================
clear; clc;

T.port     = 'COM6';
T.device   = 'Scarlett';
T.place    = 'be';               % 'be' | 'xo': chon T.move_be hay T.move_xo ('xo': chi chay phan di chuyen)
T.only_move = false;             % true = bo bang bien do va phan toc do (van tu chinh muc)
T.note     = 'rx2';              % ghi chu trong runs.csv, tu them T.place o dau
T.gain     = 7;
T.thr      = 180;
T.rmin     = 6000;               % chi anh huong PL
T.clip_db  = 7;
T.gap_ms   = 150;
T.frames   = 100;                % boi cua 50 (50 khung thu seq 0..49 lap lai)
T.auto_level = true;             % do muc truoc bang roi bu bien do phat (false = phat dung A)
T.level_amp = 0.06;              % bien do phat cua luot do muc (thu lai mot lan o x4 neu RX2 thay < 20 / 30 khung)
T.rep2_amps = [0.036 0.029 0.025 0.0145 0.0125 0.011 0.01];      % A thang 22/12
T.fec_amps  = [0.05 0.04 0.034 0.029 0.02 0.018 0.016];
T.speeds   = [1 2 -2];           % phan toc do (m/s, > 0 = lai gan nhau); [] = bo
T.speed_rep2 = 0.0145;  T.speed_fec = 0.023;                     % A (thang 22/12) o phan toc do
% di chuyen dau thu that: {loai, A thang 22/12, toc do cm/s, kieu 'yen' | 'di' | 'khuay'}; {} = bo
T.move_be = {'fec', 0.022, 0, 'yen'; 'fec', 0.022, 5, 'di'; 'fec', 0.022, 10, 'di'; 'fec', 0.022, 20, 'di'; 'rep2', 0.014, 10, 'di'};
T.move_xo = {'fec', 0.07, 0, 'yen'; 'fec', 0.07, 10, 'di'; 'fec', 0.1, 0, 'khuay'};
T.move_frames = 100;             % so khung moi luot di chuyen (boi cua 50)
T.rec_move = true;  T.rec_move_amp = 0.2;                        % ghi them 2 file tho khi dang di chuyen (FEC; D + XSCT)
T.speed_pct = 95;                % tieu chi: RX2 dung (%) o moi toc do
T.gain_db  = 4;                  % tieu chi: loi cua RX2 so voi PL o muc 90 % (dB)
T.ms_max   = 300;                % tieu chi: thoi gian RX2 lon nhat moi goi (ms)
T.preroll_s = 3.0;               % im lang truoc khung dau (du cho g bat dau)
T.tail_s   = 4.0;                % g chay them sau khi het tin hieu (RX2 ra cham ~1 s)
T.rec      = false;              % ghi them 3 file tho (D + XSCT)
T.rec_rep2 = 0.0125;  T.rec_fec = 0.018;  T.rec_npkt = 64;       % 64 goi = 32,8 s
T.dry_run  = false;
T.dry_seed = 1;
T.dry_att_db = 0;                % chay kho: duong truyen yeu hon 22/12 (dB)
T.dry_tone = 0;                  % chay kho: tone nhieu 30 kHz (LSB o gain 7; be 24/12: toi khoang 10)
T.dir      = fullfile(fileparts(mfilename('fullpath')), 'data', ['rx2_' datestr(now, 'yyyymmdd')]);

P   = ofdm_params();
PER = (P.N + P.CP) * P.frame_syms / P.fsb + T.gap_ms / 1000;          % chu ky khung (s)
T.frames = 50 * ceil(T.frames / 50);  T.move_frames = 50 * ceil(T.move_frames / 50);
assert(ismember(T.place, {'be', 'xo'}), 'T.place: ''be'' hoac ''xo''');
xo = strcmp(T.place, 'xo');  T.note = strtrim([T.place ' ' T.note]);
MV = ifs(xo, T.move_xo, T.move_be);  hand = ifs(xo, 10, 20);            % luot di chuyen; quang dua tay (cm)
RM = ifs(xo, {'di', 10; 'khuay', 0}, {'di', 10; 'di', 20});            % file tho khi di chuyen: {kieu, cm/s}
for k = 1:size(MV, 1)
    assert(size(MV, 2) == 4 && ismember(MV{k, 1}, {'fec', 'rep2'}) && ismember(MV{k, 4}, {'yen', 'di', 'khuay'}) && ...
           (~strcmp(MV{k, 4}, 'di') || MV{k, 3} > 0), 'T.move_%s dong %d: {''fec'' | ''rep2'', A, cm/s, ''yen'' | ''di'' | ''khuay''}', T.place, k);
end
if xo, T.only_move = true;  T.level_amp = 0.003;  if T.dry_run, T.dry_att_db = -25; end, end
if T.only_move, T.rep2_amps = [];  T.fec_amps = [];  T.speeds = []; end
if T.dry_run, T.dir = fullfile(tempdir, 'test_rx2_dry'); end
guard_datadir(T.dir);
if ~exist(T.dir, 'dir'), mkdir(T.dir); end
stamp = datestr(now, 'yyyymmdd_HHMMSS');

%% ---------------- thiet lap board ----------------
H = struct('P', P, 'devid', [], 'exe', '', 'pre', '');                  % dung chung cho moi luot phat (one_g)
if T.dry_run
    fprintf('CHAY KHO: dich app 4.4 voi bo gia lap ...\n');
    [H.exe, B] = app_sim_build();  H.pre = B.pre;
else
    st = board_status(T.port, 'dir', T.dir);
    if isnan(st.rx2), error('App tren board khong co RX2 (dong s khong co "rx2"): nap app rev 4.4 tu C:\\vitis_ws5.'); end
    if st.pl ~= 5, error('Bitstream tren board khong co ngo ra mem (pl %g): nap build_soft/ofdm33_rx_rev5.bit.', st.pl); end
    board_ensure(T.port, 'agc', 'a', 0, 'dir', T.dir);
    for k = 1:12
        st = board_status(T.port, 'dir', T.dir);
        if st.gain == T.gain, break; end
        rx_log(ifs(st.gain < T.gain, '+', '-'), 'port', T.port, 'dir', T.dir);
    end
    if st.gain ~= T.gain, error('Khong dat duoc gain_shift %d (board: %g).', T.gain, st.gain); end
    rx_log('t', 'value', T.thr, 'port', T.port, 'dir', T.dir);
    rx_log('f', 'value', 0, 'port', T.port, 'dir', T.dir);             % RX2 can ltf 0
    rx_log('r', 'value', T.rmin, 'port', T.port, 'dir', T.dir);        % sau +/- (gain doi rmin x4 / :4)
    want = {'test', 'k', 1; 'soft', 'S', 1; 'clamp', 'K', 1; 'rx2', 'R', 1; 'comb', 'C', 1};
    for k = 1:size(want, 1), board_ensure(T.port, want{k, :}, 'dir', T.dir); end
    st = board_status(T.port, 'dir', T.dir);
    if st.agc ~= 0 || st.rmin ~= T.rmin || st.ltf ~= 0
        error('Thiet lap board khong dung: agc %g, rmin %g (can %d), ltf %g.', st.agc, st.rmin, T.rmin, st.ltf);
    end
    H.devid = find_device(T.device);
end
R = {sprintf(['Thiet lap: bitstream rev 5 + app 4.4%s, AGC tat, gain_shift %d, thr %d, rmin %d, nb bat, ltf 0, soft 1, rx2 1, ' ...
              'cat dinh %g dB, %d khung/luot, chu ky %.0f ms'], ifs(T.dry_run, sprintf(' (BO GIA LAP, khong phai so do; yeu di %g dB, tone 30 kHz %g LSB)', T.dry_att_db, T.dry_tone), ''), T.gain, ...
              T.thr, T.rmin, T.clip_db, T.frames, 1000 * PER)};
if xo, R{end + 1} = 'Noi do: XO (T.place = ''xo''): chi do phan di chuyen';
elseif T.only_move, R{end + 1} = 'Noi do: be, chi do phan di chuyen (T.only_move = true)'; end
fprintf('-> %s\n', R{:});

%% ---------------- do muc: bien do phat ung voi thang 22/12 ----------------
SNR0 = @(a) 7 + 20 * log10(a / 0.025);                 % SNR (dB) cua bien do phat a theo so do 22/12
att = 0;  W = {};  md0 = '';                           % W: canh bao, in ngay, in lai cuoi bang
if T.auto_level
    if ~T.dry_run, board_ensure(T.port, 'fec', 'e', 2, 'dir', T.dir); end
    md0 = 'rep2';  nl = 30;
    for m = [1 4]
        a = min(0.9, T.level_amp * m);
        fprintf('\n===== do muc: REP2, phat %.4f, %d khung =====\n', a, nl);
        o = one_g('rep2', a, 0, nl, ['RX2_muc' ifs(m > 1, '_lan2', '')], T, H, '');
        r = rx2_slot_count(o.rows, o.xrows, 1000 * PER, struct('frames', nl));
        nx = r.rx_seen;
        fprintf('-> RX2 thay %d / %d khung, SNR trung vi %.1f dB\n', nx, nl, r.snr);
        if nx >= 20, break; end
    end
    if nx < 20
        error(['Do muc: RX2 chi thay %d / %d khung ke ca khi phat %.2f. Kiem DAY DAU DO THU (ca day mass), NUM FOCUSRITE ' ...
               '(max), am luong Windows roi chay lai.'], nx, nl, a);
    end
    att = SNR0(a) - r.snr;
    R{end + 1} = sprintf('Tu chinh muc: phat %.4f do duoc SNR %.1f dB, theo 22/12 phai la %.1f dB -> att %+.1f dB: bien do phat = A x %.3f', ...
                         a, r.snr, SNR0(a), att, 10^(att / 20));
    fprintf('-> %s\n', R{end});
    if abs(att) > 4 && ~(xo && att < 0)                % trong xo manh hon 22/12 khoang 25 dB la dung
        W = warn_big(W, sprintf(['tin hieu %s 22/12 %.1f dB (da bu bang bien do phat, van do tiep): nen kiem day dau do thu, num ' ...
                                 'Focusrite, am luong Windows, vi tri dau do'], ifs(att > 0, 'yeu hon', 'manh hon'), abs(att)));
    end
    T.note = sprintf('%s att %+.1f dB', T.note, att);
else
    R{end + 1} = 'Tu chinh muc: TAT (T.auto_level = false), phat dung A; cot SNRdat chi dung neu duong truyen nhu 22/12';
end
atx = @(A) min(0.9, A * 10^(att / 20));                % A thang 22/12 -> bien do phat that

%% ---------------- cac luot do ----------------
Q = cell(0, 5);                                        % {loai, A, v, cm/s, kieu}: bang bien do, toc do, di chuyen dau thu (kieu ~= '')
for A = T.rep2_amps(:).', Q(end + 1, :) = {'rep2', A, 0, NaN, ''}; end %#ok<SAGROW>
for A = T.fec_amps(:).',  Q(end + 1, :) = {'fec', A, 0, NaN, ''}; end %#ok<SAGROW>
nA = size(Q, 1);
for v = T.speeds(:).', for A = T.speed_rep2(:).', Q(end + 1, :) = {'rep2', A, v, NaN, ''}; end, end %#ok<SAGROW>
for v = T.speeds(:).', for A = T.speed_fec(:).',  Q(end + 1, :) = {'fec', A, v, NaN, ''}; end, end %#ok<SAGROW>
nS = size(Q, 1);
for k = 1:size(MV, 1), Q(end + 1, :) = {MV{k, 1}, MV{k, 2}, 0, MV{k, 3}, MV{k, 4}}; end %#ok<SAGROW>
RES = struct([]);
for iq = 1:size(Q, 1)
    [md, A, v, cms, kd] = Q{iq, :};  mv = ~isempty(kd);  nf = ifs(mv, T.move_frames, T.frames);
    if ~T.dry_run && ~strcmp(md, md0)
        board_ensure(T.port, 'fec', 'e', ifs(strcmp(md, 'rep2'), 2, 1), 'dir', T.dir);           % loai thu truoc = loai dang phat
    end
    md0 = md;
    tag = sprintf('RX2_%s_A%04d', md, round(A * 10000));  nm = sprintf('%s A %.4f', upper(md), A);
    if mv
        tag = [tag '_' kd_tag(kd, cms)];  nm = [nm ', ' kd_str(kd, cms)]; %#ok<AGROW>
    elseif iq > nA                                     % vd RX2_rep2_A0145_vm2 = -2 m/s
        tag = [tag '_v' strrep(strrep(strrep(sprintf('%+g', v), '+', 'p'), '-', 'm'), '.', '_')]; %#ok<AGROW>
        nm = sprintf('%s, %+g m/s', nm, v);
    end
    fprintf('\n===== %s (phat %.4f) =====\n', nm, atx(A));
    if mv && ~T.dry_run, ask_move(kd, cms, hand, nf * PER + T.preroll_s + T.tail_s, ''); end
    o = one_g(md, atx(A), v, nf, tag, T, H, kd);
    if mv && ~T.dry_run, fprintf('\n===== XONG: co the dung tay =====\n'); end
    [x, wn] = result(o, md, A, v, nf, PER * 1500 / (1500 + v));
    if mv
        x.speed_mps = NaN;  x.move_cms = cms;  x.kind = kd;                % toc do tay (cm/s) chi la muc dinh dua; xem cfo_sd
        if x.ms_max >= T.ms_max, wn{end + 1} = sprintf('ms max %g: qua %g ms moi goi', x.ms_max, T.ms_max); end %#ok<SAGROW>
        if isnan(x.i2s_drops), wn{end + 1} = 'khong doc duoc I2S drops'; end %#ok<SAGROW>
    end
    x.amp_tx = atx(A);  x.snr_set = SNR0(x.amp_tx) - att;
    if A * 10^(att / 20) > 0.9
        wn{end + 1} = sprintf('bien do phat bi chan o 0,9: SNR dat chi %.1f dB thay vi %.1f dB', x.snr_set, SNR0(A)); %#ok<SAGROW>
    end
    RES = [RES, x]; %#ok<AGROW>
    if mv, fprintf('-> %s\n', move_str(x)); else, fprintf('-> %s\n', row_str(x)); end
    for k = 1:numel(wn), W = warn_big(W, sprintf('%s: %s', nm, wn{k})); end
end
AMP = RES(1:nA);  SPD = RES(nA + 1:nS);  MOV = RES(nS + 1:end);

%% ---------------- file tho ----------------
if (T.rec || T.rec_move) && T.dry_run, fprintf('\nT.rec, T.rec_move: bo qua khi chay kho (can board + JTAG).\n'); end
if T.rec_move && ~T.dry_run
    R{end + 1} = '';
    if T.rec_move_amp * 10^(att / 20) > 0.9, W = warn_big(W, 'file tho khi di chuyen: bien do phat bi chan o 0,9'); end
    for k = 1:size(RM, 1)
        [kd, cms] = RM{k, :};
        ask_move(kd, cms, hand, T.preroll_s + 0.512 * T.rec_npkt + 5, ' + thoi gian tai file qua JTAG');
        [L, w] = rec_raw(['FEC, ' kd_str(kd, cms)], kd_tag(kd, cms), 'fec', T.rec_move_amp, atx(T.rec_move_amp), T, H, PER, true);
        fprintf('\n===== XONG: co the dung tay =====\n');
        R = [R, L]; %#ok<AGROW>
        for j = 1:numel(w), W = warn_big(W, w{j}); end
    end
end
if T.rec && ~T.dry_run
    R{end + 1} = '';
    recs = {'im lang', 'imlang', 'rep2', 0; 'REP2', 'rep2', 'rep2', T.rec_rep2; 'FEC', 'fec', 'fec', T.rec_fec};
    for k = 1:size(recs, 1)
        [L, w] = rec_raw(recs{k, 1:4}, atx(recs{k, 4}), T, H, PER, false);
        R = [R, L]; %#ok<AGROW>
        for j = 1:numel(w), W = warn_big(W, w{j}); end
    end
end

%% ---------------- bang + danh gia ----------------
if ~isempty(AMP)
    R{end + 1} = '';
    R{end + 1} = sprintf('%-5s %6s %6s %6s %5s | %11s %11s %7s | %11s %11s | %6s %6s | %9s %6s | %8s %5s %6s', 'loai', 'A', 'A phat', 'SNRdat', 'phat', ...
                         'PL thay', 'PL dung', 'batnham', 'RX2 thay', 'RX2 dung', 'PL>RX2', 'RX2>PL', 'BER kenh', 'SNR', 'ms max', ...
                         'tran', 'I2Smat');
    for k = 1:numel(AMP), R{end + 1} = row_str(AMP(k)); end %#ok<SAGROW>
    R = [R, { ...
        '  A: thang 22/12; A phat: bien do phat that; SNRdat = 7 + 20 log10(A / 0,025) dB (thap hon neu A phat bi chan 0,9)', ...
        '  phat: so o nhip tu dong X dau toi dong X cuoi cua luot; dung % = so o co khung dung / phat', ...
        '  bat nham: dong F nam ngoai moi o nhip (-60 ... +250 ms); PL>RX2: khung PL dung ma RX2 sai; RX2>PL: nguoc lai', ...
        '  BER kenh: tren khung RX2 dung (truoc giai ma); SNR: trung vi theo RX2 (dB, moi song mang, moi khung RX2 thay)', ...
        '  ms max: thoi gian RX2 lon nhat cho mot goi 512 ms; tran: goi baseband bi bo vi RX2 khong kip; I2Smat: I2S drops'}];
end
if ~isempty(SPD)
    R = [R, {'', 'TOC DO (gia lap bang co gian tin hieu phat, hai dau do dung yen; 22 Hz moi m/s; PL o hai bien do nay gan 0 la binh thuong):', ...
         sprintf('%-5s %6s %6s %6s %5s %5s | %11s %11s | %11s %11s | %8s %6s | %6s %5s %6s', 'loai', 'A', 'A phat', 'SNRdat', 'm/s', 'phat', 'PL thay', 'PL dung', ...
                 'RX2 thay', 'RX2 dung', 'lech Hz', 'SNR', 'ms max', 'tran', 'I2Smat')}];
    for k = 1:numel(SPD), R{end + 1} = speed_str(SPD(k)); end %#ok<SAGROW>
end
if ~isempty(MOV)
    R = [R, {'', ['DI CHUYEN DAU THU, ' ifs(xo, 'XO', 'BE') ifs(T.dry_run, ' (bo gia lap: di / khuay = tia thu hai 0,7, tre 1,5 ms, quay 2 Hz; khong co tieu chi dat):', ...
                     ' (that, dua bang tay; khong co tieu chi dat vi toc do tay moi lan mot khac):')], ...
         sprintf('%-5s %6s %6s %6s %5s | %11s | %11s %12s | %6s %6s | %6s %5s', 'loai', 'A', 'A phat', 'cm/s', 'phat', 'PL dung', 'RX2 buoc cu', ...
                 'co bam kenh', 'SNR', 'CFO sd', 'ms max', 'tran')}];
    for k = 1:numel(MOV), R{end + 1} = move_str(MOV(k)); end %#ok<SAGROW>
    R = [R, {'  A: thang 22/12; RX2 buoc cu: khung dung o how 0..5 (= app 4.3); co bam kenh: them cac khung chi dung nho bam kenh (how >= 6)', ...
             '  CFO sd: do lech chuan cua cfo_hz o cac khung RX2 dung (Hz), de kiem toc do tay: 5 / 10 / 20 cm/s cho khoang 1,1 / 2,2 / 4,5 Hz', ...
             '    (dung yen da co san do nhieu: khoang 0,7 Hz o FEC A 0,022, 1,2 Hz o REP2 A 0,014, 0,2 Hz o xo)'}];
end
R = [R, verdict(AMP, SPD, T)];
if ~isempty(W)
    R = [R, {'', '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!! CANH BAO !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!'}, strcat({'!!! '}, W), ...
         {'!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!'}];
end
fprintf('\n================ TOM TAT BO THU THU HAI RX2 (rev 5 + app 4.4) ================\n');
f = fullfile(T.dir, sprintf('RX2_results_%s.txt', stamp));
fid = fopen(f, 'w');
for k = 1:numel(R), fprintf('%s\n', R{k}); if fid > 0, fprintf(fid, '%s\n', R{k}); end, end
if fid > 0, fclose(fid); fprintf('Da luu %s\n', f); end
fc = fullfile(T.dir, sprintf('RX2_results_%s.csv', stamp));
fid = fopen(fc, 'w');
if fid > 0
    c = {'mode', 'amp', 'amp_tx', 'snr_set', 'speed_mps', 'sent', 'pl_seen', 'pl_ok', 'pl_pct', 'junk', 'rx_seen', 'rx_ok', 'rx_pct', 'pl_only', 'rx_only', 'chber', ...
         'snr_db', 'cfo_hz', 'ms_avg', 'ms_max', 'overrun', 'i2s_drops', 'f_before', 'f_after', 'x_junk', 'file', 'rx_old', 'rx_track', 'move_cms', 'cfo_sd'};
    fprintf(fid, '%s\n', strjoin(c, ','));
    for k = 1:numel(RES)
        v = cellfun(@(n) RES(k).(n), c, 'UniformOutput', false);
        for j = find(cellfun(@isnumeric, v)), v{j} = sprintf('%.5g', v{j}); end
        fprintf(fid, '%s\n', strjoin(v, ','));
    end
    fclose(fid);  fprintf('Da luu %s\n', fc);
end

%% ======================================================================
function pl = payloads(md, P)
if strcmp(md, 'rep2'), pl = ofdm_rep2_payloads('test', 50, P); else, pl = ofdm_fec_payloads('test', 50, P); end
end

function S = tx_set(P, T, A, rep)
S = struct('fc', P.fc, 'amp', A, 'gap_ms', T.gap_ms, 'preroll_ms', T.preroll_s * 1000, 'papr_clip_db', T.clip_db, 'repeat', rep);
end

function y = move(y, v)
% tin hieu nhan duoc khi hai dau do lai gan nhau v m/s (c = 1500 m/s): thoi gian co lai 1500 / (1500 + v), tan so tang theo
if v == 0, return; end
[p, q] = rat(1500 / (1500 + v), 1e-12);               % = resample(y, 1500, 1500 + v), v khong nguyen cung duoc
y = resample(y, p, q);
end

function s = kd_tag(kd, cms)                              % duoi ten luot: yen, di5, di10, khuay
s = kd;  if strcmp(kd, 'di'), s = ['di' strrep(sprintf('%g', cms), '.', '_')]; end
end
function s = kd_str(kd, cms)
switch kd
    case 'yen', s = 'dung yen';
    case 'di',  s = sprintf('dua dau thu %g cm/s', cms);
    otherwise,  s = 'khuay nuoc';
end
end

function ask_move(kd, cms, hand, secs, more)
% huong dan cho nguoi do roi cho Enter; hand: quang dua tay (cm)
switch kd
    case 'yen'
        L = {'GIU HAI DAU DO DUNG YEN, khong cham vao day.'};
    case 'di'
        L = {sprintf('DUA DAU THU ra xa roi lai gan dau phat: quang %g cm, moi chieu %.3g nhip cua may dem nhip 60 / phut (%g cm/s).', hand, hand / cms, cms), ...
             'Bam Enter roi dua NGAY (co 3 giay im lang truoc khung dau), deu tay toi khi in XONG. Khong cham thanh.'};
    otherwise
        L = {'KHUAY NUOC deu bang que, khong cham dau do.', 'Bam Enter roi khuay NGAY, deu tay toi khi in XONG.'};
end
fprintf('\n  Trong khoang %.0f giay%s:\n', secs, more);
fprintf('   - %s\n', L{:});
input('  San sang thi bam Enter: ', 's');
end

function [L, w] = rec_raw(lbl, sfx, md, A, a, T, H, PER, split)
% mot file tho T.rec_npkt goi (lenh D + XSCT) khi dang phat loai md o bien do that a (0 = im lang); A: thang 22/12.
% L: dong ket qua, w: canh bao (loi thi bao roi chay tiep); split: tach so khung dung theo how <= 5 / moi how
L = {};  w = {};  po = [];
fprintf('\n===== file tho: %s A %.4f (phat %.4f) =====\n', lbl, A, a);
try
    if a > 0                                           % phat du lau hon doan chup
        y = ofdm_tx_signal(payloads(md, H.P), H.P, tx_set(H.P, T, a, ceil((0.512 * T.rec_npkt + 10) / (50 * PER))));
        po = audioplayer(y, H.P.fs, 24, H.devid);  play(po);  pause(T.preroll_s);
    end
    od = rx_log('d', 'port', T.port, 'dir', T.dir, 'note', T.note, 'tag', sprintf('RX2_tho_%s_A%04d', sfx, round(A * 10000)), ...
                'npkt', T.rec_npkt, 'xsct', true, 'analyze', false);
    if ~isempty(po), stop(po); end
    f = od.files{1};
    L{end + 1} = sprintf('File tho %s A %.4f (phat %.4f): %s', lbl, A, a, f);
    Z = rx2_offline(f, ifs(strcmp(md, 'rep2'), 2, 1));
    L{end + 1} = sprintf('  rx2_offline: %d khung tim duoc, %d dung', height(Z), sum(Z.ok));
    if split, L{end} = sprintf('%s (buoc cu, how <= 5: %d; co bam kenh, moi how: %d)', L{end}, sum(Z.ok & Z.how <= 5), sum(Z.ok)); end
catch err
    if ~isempty(po), stop(po); end
    w{end + 1} = sprintf('file tho %s: %s', lbl, strtok(err.message, newline));
end
end

function o = one_g(md, a, v, n, tag, T, H, kd)
% mot luot g: n khung loai md o bien do phat that a, co gian theo toc do v (m/s); kd: kieu luot di chuyen (chi doi khi chay kho)
if T.dry_run, o = dry_g(H, md, a / 10^(T.dry_att_db / 20), v, n, T, tag, kd); return; end
pl = payloads(md, H.P);
if n < 50, pl = pl(1:n, :); end
y = move(ofdm_tx_signal(pl, H.P, tx_set(H.P, T, a, ceil(n / 50))), v);
po = audioplayer(y, H.P.fs, 24, H.devid);  play(po);
secs = numel(y) / H.P.fs + T.tail_s;                   % g bat dau sau play ~1 s -> dung sau het tin hieu
o = rx_log('g', 'port', T.port, 'dir', T.dir, 'note', T.note, 'tag', tag, 'N', 1e6, 'secs', secs, 'idle', secs + 10);
stop(po);  pause(0.5);
end

function o = dry_g(H, md, a, v, n, T, tag, kd)
% mot luot g cua app 4.4 tren bo gia lap; phim nhu khi do that (gain mac dinh cua app la 7)
keys = ['a' repmat(ifs(T.gain > 7, '+', '-'), 1, abs(T.gain - 7)) sprintf('t%d~r%d~k', T.thr, T.rmin) ifs(strcmp(md, 'rep2'), 'e', '') 'g'];
[st, txt] = system(sprintf('%s"%s" -run %s test %s %.6g %d %g %d %g %g%s', H.pre, H.exe, keys, md, a, n, T.gap_ms, T.dry_seed, v, T.dry_tone, ...
                           ifs(any(strcmp(kd, {'di', 'khuay'})), ' 0.7 2 12', '')));     % tia thu hai a2, dop (Hz), d2 (mau)
assert(st == 0, 'app_sim loi (%d): %s', st, txt(1:min(end, 300)));
G = parse_g_uart(txt);
f = fullfile(T.dir, [tag '.log']);
fid = fopen(f, 'w');  fwrite(fid, txt, 'char');  fclose(fid);
o = struct('rows', G.rows, 'xrows', G.xrows, 'summary', G.summary, 'raw', txt, 'files', {{f}});
end

function [x, wn] = result(o, md, A, v, nf, PER)
r = rx2_slot_count(o.rows, o.xrows, 1000 * PER, struct('frames', nf));
sm = o.summary;  wn = r.warn;
G = parse_g_uart(o.raw);
dr = sm.drops;  if isempty(dr), dr = NaN; end
[~, nm] = fileparts(o.files{1});
cfo = NaN;  csd = NaN;  how = [];                      % tren khung RX2 dung
if ~isempty(o.xrows), X = o.xrows(o.xrows(:, 3) == 1, :);  cfo = median(X(:, 4));  csd = std(X(:, 4));  how = X(:, 10); end
x = struct('mode', md, 'amp', A, 'amp_tx', NaN, 'snr_set', NaN, 'speed_mps', v, 'sent', r.sent, 'pl_seen', r.pl_seen, 'pl_ok', r.pl_ok, 'pl_pct', r.pl_pct, 'junk', r.junk, ...
           'rx_seen', r.rx_seen, 'rx_ok', r.rx_ok, 'rx_pct', r.rx_pct, 'pl_only', r.pl_only, 'rx_only', r.rx_only, ...
           'chber', r.chber, 'snr_db', r.snr, 'cfo_hz', cfo, 'ms_avg', sm.rx2_avg, 'ms_max', sm.rx2_max, 'overrun', sm.rx2_overrun, ...
           'i2s_drops', dr, 'f_before', r.f_before, 'f_after', r.f_after, 'x_junk', r.x_junk, 'file', nm, ...
           'rx_old', sum(how <= 5), 'rx_track', sum(how >= 6), ...              % buoc cu (app 4.3) / nho bam kenh
           'move_cms', NaN, 'cfo_sd', csd, 'kind', '');                         % phan di chuyen: dat lai sau
if isnan(sm.rx2_n), wn{end + 1} = 'khong co dong "rx2: ..." khi dung g (mat dong UART? RX2 tat?)'; end
if ~isempty(G.rx2_note), wn = [wn, G.rx2_note]; end
if x.overrun > 0, wn{end + 1} = sprintf('RX2 khong kip: bo %d goi baseband', x.overrun); end
if dr > 0, wn{end + 1} = sprintf('I2S drops %d', dr); end
end

function s = row_str(x)
s = sprintf('%-5s %6.4f %6.4f %6.1f %5s | %11s %11s %7s | %11s %11s | %6d %6d | %9s %6s | %8s %5s %6s', upper(x.mode), x.amp, x.amp_tx, x.snr_set, n2s(x.sent), ...
            cnt(x.pl_seen, x.sent), cnt(x.pl_ok, x.sent), n2s(x.junk), cnt(x.rx_seen, x.sent), cnt(x.rx_ok, x.sent), x.pl_only, ...
            x.rx_only, ifs(isnan(x.chber), '-', sprintf('%.1f %%', 100 * x.chber)), ...
            ifs(isnan(x.snr_db), '-', sprintf('%.1f', x.snr_db)), n2s(x.ms_max), n2s(x.overrun), n2s(x.i2s_drops));
end
function s = speed_str(x)
s = sprintf('%-5s %6.4f %6.4f %6.1f %+5g %5s | %11s %11s | %11s %11s | %8s %6s | %6s %5s %6s', upper(x.mode), x.amp, x.amp_tx, x.snr_set, x.speed_mps, n2s(x.sent), ...
            cnt(x.pl_seen, x.sent), cnt(x.pl_ok, x.sent), cnt(x.rx_seen, x.sent), cnt(x.rx_ok, x.sent), ...
            ifs(isnan(x.cfo_hz), '-', sprintf('%+.1f', x.cfo_hz)), ifs(isnan(x.snr_db), '-', sprintf('%.1f', x.snr_db)), ...
            n2s(x.ms_max), n2s(x.overrun), n2s(x.i2s_drops));
end
function s = move_str(x)
s = sprintf('%-5s %6.4f %6.4f %6s %5s | %11s | %11s %12s | %6s %6s | %6s %5s', upper(x.mode), x.amp, x.amp_tx, ifs(strcmp(x.kind, 'di'), sprintf('%g', x.move_cms), x.kind), ...
            n2s(x.sent), cnt(x.pl_ok, x.sent), cnt(x.rx_old, x.sent), cnt(x.rx_old + x.rx_track, x.sent), ifs(isnan(x.snr_db), '-', sprintf('%.1f', x.snr_db)), ...
            ifs(isnan(x.cfo_sd), '-', sprintf('%.2f', x.cfo_sd)), n2s(x.ms_max), n2s(x.overrun));
end
function s = cnt(k, n), s = sprintf('%d (%.0f %%)', k, 100 * k / max(n, 1)); end

function L = verdict(AMP, SPD, T)
L = {'', sprintf('DANH GIA (docs/TEST_RX2.md: RX2 khong kem PL; loi >= %g dB o muc 90 %%; toc do >= %g %%; < %g ms moi goi; I2S drops 0):', ...
                 T.gain_db, T.speed_pct, T.ms_max)};
RES = [AMP, SPD];
if isempty(RES), L{end + 1} = '  khong danh gia (chi do phan di chuyen)'; return; end
for md = {'rep2', 'fec'}
    if isempty(AMP), break; end
    X = AMP(strcmp({AMP.mode}, md{1}));
    if isempty(X), continue; end
    [~, i] = sort([X.amp]);  X = X(i);
    [ap, fp] = a_at([X.amp], [X.pl_pct], 90);  [ar, fr] = a_at([X.amp], [X.rx_pct], 90);
    [gs, gv, gk] = gain_str(ap, fp, ar, fr);
    switch gk
        case 0,  v = ifs(gv >= T.gain_db, 'DAT', 'CHUA DAT');
        case 1,  v = ifs(gv >= T.gain_db, 'DAT', 'chua ket luan (A90 nam ngoai dai do)');            % chi biet loi >= gv
        case -1, v = ifs(gv < T.gain_db, 'CHUA DAT', 'chua ket luan (A90 nam ngoai dai do)');        % chi biet loi <= gv
        otherwise, v = 'chua ket luan (A90 nam ngoai dai do)';
    end
    L{end + 1} = sprintf('  %-4s: A90 PL %s, RX2 %s -> loi %s : %s', upper(md{1}), a_str(ap, fp), a_str(ar, fr), gs, v); %#ok<AGROW>
end
if ~isempty(AMP)
    bad = AMP([AMP.rx_ok] < [AMP.pl_ok]);
    if isempty(bad), L{end + 1} = '  RX2 khong kem PL o moi bien do: DAT';
    else
        L{end + 1} = ['  RX2 KEM PL o: ' strjoin(arrayfun(@(x) sprintf('%s A %.4f (%d < %d)', upper(x.mode), x.amp, x.rx_ok, x.pl_ok), ...
                      bad, 'UniformOutput', false), ', ') ' : CHUA DAT'];
    end
end
if ~isempty(SPD)
    bad = SPD(~([SPD.rx_pct] >= T.speed_pct));
    if isempty(bad), L{end + 1} = sprintf('  RX2 dung >= %g %% o moi toc do: DAT', T.speed_pct);
    else
        L{end + 1} = ['  RX2 dung < ' sprintf('%g %% o: ', T.speed_pct) strjoin(arrayfun(@(x) sprintf('%s %+g m/s (%.0f %%)', ...
                      upper(x.mode), x.speed_mps, x.rx_pct), bad, 'UniformOutput', false), ', ') ' : CHUA DAT'];
        if all([bad.rx_seen] == 0), L{end + 1} = '    (RX2 khong thay khung nao: xem lai banner, can app 4.2 tro len)'; end
    end
end
L{end + 1} = sprintf('  Khung PL dung ma RX2 sai: %d (ca bang)', sum([RES.pl_only]));
m = max([RES.ms_max]);
L{end + 1} = sprintf('  Thoi gian RX2 lon nhat moi goi: %s ms : %s', n2s(m), ifs(isnan(m), 'khong doc duoc', ifs(m < T.ms_max, 'DAT', 'CHUA DAT')));
d = [RES.i2s_drops];  ov = [RES.overrun];
L{end + 1} = sprintf('  I2S drops: %s : %s;  goi bi bo (overrun): %s', n2s(sum(d)), ifs(any(isnan(d)), 'khong doc duoc', ...
                     ifs(all(d == 0), 'DAT', 'CHUA DAT')), n2s(sum(ov)));
end

function [a, f] = a_at(A, p, pct)
% bien do dat pct % khung dung, A tang (nhu test_soft.m). Cat tu duoi: tren bien do cuoi cung con < pct.
% f = 0 noi suy (theo dB); -1: moi bien do da >= pct -> A90 <= A(1); +1: bien do lon nhat van < pct -> A90 > A(end)
j = find(~(p >= pct), 1, 'last');
if isempty(j), a = A(1);  f = -1;  return; end
if j == numel(A), a = A(end);  f = 1;  return; end
t = (pct - p(j)) / (p(j + 1) - p(j));
if isnan(t), t = 1; end
a = 10^(log10(A(j)) * (1 - t) + log10(A(j + 1)) * t);  f = 0;
end

function s = a_str(a, f)
switch f
    case 0,  s = sprintf('%.4f', a);
    case -1, s = sprintf('<= %.4f', a);
    otherwise, s = sprintf('> %.4f', a);
end
end

function [s, g, k] = gain_str(ap, fp, ar, fr)
% loi = 20 log10(A90 PL / A90 RX2); k = 0 chinh xac, 1 can duoi (>=), -1 can tren (<=), NaN khong xac dinh
g = 20 * log10(ap / ar);
if fp == 0 && fr == 0, k = 0;  s = sprintf('%.1f dB', g);
elseif fp >= 0 && fr <= 0, k = 1;  s = sprintf('>= %.1f dB', g);
elseif fp <= 0 && fr >= 0, k = -1; s = sprintf('<= %.1f dB', g);
else, k = NaN;  s = 'chua xac dinh';
end
end

function W = warn_big(W, msg)
W{end + 1} = msg;
fprintf(2, '\n!!!!!!!!!!!!!!!!!!!!!!!!!!!!!! CANH BAO !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n!!! %s\n', msg);
fprintf(2, '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n\n');
end

function s = n2s(v), if isempty(v) || isnan(v), s = '-'; else, s = sprintf('%d', round(v)); end, end
function y = ifs(c, a, b), if c, y = a; else, y = b; end, end

function id = find_device(name)
info = audiodevinfo;
names = {info.output.Name};
k = find(~cellfun(@isempty, regexpi(names, name)), 1);
if isempty(k), error('Khong thay thiet bi "%s". Co: %s', name, strjoin(names, ' | ')); end
id = info.output(k).ID;
fprintf('Phat qua: %s\n', names{k});
end

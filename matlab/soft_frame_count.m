function r = soft_frame_count(rows, sm, per_ms, opt)
% SOFT_FRAME_COUNT  Dem khung mot luot g cho test_soft.m: phat / phat hien / dung / mat / bat nham, BER kenh.
%   r = soft_frame_count(rows, sm, per_ms)
%   r = soft_frame_count(rows, sm, per_ms, struct('late_ms', 0))      % cua so nhip doi xung +/-5 ms
%   rows   : out.rows cua rx_log('g')  [t_ms seq crc_ok cfo_hz bit_err bytes raw_err erased]
%   sm     : out.summary cua rx_log('g') (dong dung g): .detected = bo dem phat hien cua BOARD (gom ca bat nham),
%            .dec_max (ms, app rev 4.0; NaN / thieu voi app cu). [] / thieu truong -> NaN.
%   per_ms : chu ky khung (ms) = thoi gian khung + khoang nghi (test_soft: 360 + 150; run_tx mac dinh: 360 + 50)
%
%   Nhip khung: khop t = a + b k (k nguyen) tren cac khung CRC dung; lech nhip ph = t - (a + b k).
%   Khung dung nhip: -5 <= ph <= 5 + late (ms). Khung CRC dung luon tinh la khung that.
%     t_ms cua app lay SAU khi giai ma (sw/ofdm33_app.c, cmd_run: tf = now_ms() - t0 sau frame_decode*):
%     khung giai hong thu het cac bo giai nen den tre hon khung dung. Log 09/12 (app 3.9, gui_20261209_163859):
%     263/271 khung CRC sai tre 9..12 ms -> cua so doi xung +/-5 ms se goi gan het khung giai hong la bat nham.
%     late = opt.late_ms neu co; khong thi max(15, sm.dec_max) (app 4.0: tre toi da = thoi gian giai lon nhat).
%   Bat nham = CRC sai VA lech nhip. Khong co khung CRC dung -> khong co moc nhip: junk = NaN, moi dong F coi
%     nhu dung nhip (phat = theo thoi gian cua moi dong F, chu ky danh nghia).
%   phat = round((t cuoi - t dau) / b) + 1 tren khung dung nhip;  mat = phat - so o nhip co dong F (>= 0).
%   ok = so dong F CRC dung;  ok_pct = 100 ok / phat;  det_pct = 100 (phat - mat) / phat.
%     det_pct KHONG dung detected: bo dem board gom ca bat nham nen che khung mat (09/12 REP2 A 0,2: 150 / 147 = 102 %
%     du mat 3 khung; dung ra 98,0 %). Khong co khung CRC dung (junk = NaN): van tinh, tren moi dong F.
%   Mat dau luot (opt.seq_len = 50, CHI khi biet chac tin hieu phat tu seq 0, seq 0..49 lap lai, nhu test_soft): khung CRC
%     dung dau tien co seq s o o nhip k_ok, o dung nhip dau tien k_dau -> mat_dau = mod(s - (k_ok - k_dau), 50), cong vao ca
%     mat va phat truoc khi tinh ok_pct / det_pct. Khong truyen seq_len: bo qua. Khong co khung dung: mat_dau = NaN,
%     khong cong. (mat_dau lon, > ~18: co the g bat dau tre hon luc phat -> test_soft canh bao rieng.)
%   Dung duoc de tinh dB (r.use): r.short = so dong F < opt.frames (neu truyen) -> luot thieu (mat cuoi luot / rat nhieu
%     khung: test_soft phat du ~168 khung trong thoi gian cho); use = ~short va det_pct >= opt.det_min (mac dinh 95).
%   BER kenh: luot cung (224 byte) = sum raw_err / (1792 x so dong F), moi dong F (nhu classify cu, chber_on 'all');
%     luot mem (1792 byte) CHI tren khung CRC dung (chber_on 'ok'): raw_err khung mem = so bit dau khac tu ma ma hoa
%     lai tu ban tin giai duoc -> chi bang so bit kenh sai khi giai dung.
if nargin < 4, opt = struct(); end
if nargin < 2 || isempty(sm), sm = struct(); end
r = struct('rows', size(rows, 1), 'detected', NaN, 'ok', 0, 'phat', NaN, 'mat', NaN, 'junk', NaN, ...
           'ok_pct', NaN, 'det_pct', NaN, 'real', 0, 'late_ms', NaN, 'per_fit', NaN, 'soft', false, ...
           'chber', NaN, 'chber_on', 'all', 'chber_n', 0, 'erased', NaN, 'warn', '', ...
           'mat_dau', NaN, 'short', false, 'use', false);
if isfield(opt, 'frames') && ~isempty(opt.frames), r.short = r.rows < opt.frames; end
det_min = 95;  if isfield(opt, 'det_min') && ~isempty(opt.det_min), det_min = opt.det_min; end
if isfield(sm, 'detected') && ~isempty(sm.detected), r.detected = sm.detected; end
dm = NaN;  if isfield(sm, 'dec_max') && ~isempty(sm.dec_max), dm = sm.dec_max; end
if isfield(opt, 'late_ms') && ~isempty(opt.late_ms), r.late_ms = opt.late_ms;
else, r.late_ms = max(15, dm); end                       % max(15, NaN) = 15
if isempty(rows)
    r.ok_pct = 0;  return;
end
t  = rows(:, 1);  ok = rows(:, 3) == 1;  n = numel(t);
r.ok = sum(ok);
r.soft = any(rows(:, 6) == 1792);
if isfield(opt, 'soft') && ~isempty(opt.soft), r.soft = logical(opt.soft); end

% ---- nhip khung ----
if any(ok)
    to = t(ok);
    if numel(to) >= 2
        k = round((to - to(1)) / per_ms);
        p = polyfit(k, to, 1);
        res = to - polyval(p, k);
        g = abs(res - median(res)) <= 5;                 % bo khung dung den tre (vd qua duong du phong cung)
        if sum(g) >= 2 && numel(unique(k(g))) >= 2, p = polyfit(k(g), to(g), 1); res = to - polyval(p, k); end
        b = p(1);  a = p(2) + median(res(g));
    else
        b = per_ms;  a = to(1);
    end
    if abs(b / per_ms - 1) > 0.01
        r.warn = sprintf('chu ky khop %.1f ms khac per_ms %.1f ms (khoang nghi phat khac?)', b, per_ms);
    end
    kk = round((t - a) / b);
    ph = t - (a + b * kk);
    inr = ok | (ph >= -5 & ph <= 5 + r.late_ms);
    r.junk = sum(~inr);
else
    b = per_ms;  a = t(1);  kk = round((t - a) / b);  inr = true(n, 1);
end
r.per_fit = b;
ks = unique(kk(inr));
r.real = sum(inr);
r.phat = max(ks) - min(ks) + 1;
r.mat  = max(r.phat - numel(ks), 0);
if isfield(opt, 'seq_len') && ~isempty(opt.seq_len) && any(ok)
    i1 = find(ok, 1);
    r.mat_dau = mod(rows(i1, 2) - (kk(i1) - min(ks)), opt.seq_len);
    r.mat = r.mat + r.mat_dau;  r.phat = r.phat + r.mat_dau;
end
r.ok_pct  = 100 * r.ok / r.phat;
r.det_pct = 100 * (r.phat - r.mat) / r.phat;
r.use = ~r.short && r.det_pct >= det_min;

% ---- BER kenh / bit xoa ----
if r.soft, use = ok; r.chber_on = 'ok'; else, use = true(n, 1); end
x = rows(use, 7);  x = x(~isnan(x));
r.chber_n = numel(x);
if ~isempty(x), r.chber = sum(x) / (1792 * numel(x)); end
if size(rows, 2) >= 8
    e = rows(:, 8);  e = e(~isnan(e));
    if ~isempty(e), r.erased = mean(e); end
end
end

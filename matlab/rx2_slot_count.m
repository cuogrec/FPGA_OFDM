function r = rx2_slot_count(rows, xrows, per_ms, opt)
% RX2_SLOT_COUNT  Dem khung mot luot g cua test_rx2.m: PL va RX2 (app rev 4.1) giai CUNG cac khung -> so theo cap.
%   r = rx2_slot_count(rows, xrows, per_ms)
%   rows, xrows : out.rows / out.xrows cua rx_log('g') hoac G.rows / G.xrows cua parse_g_uart (che do test, lenh k)
%   per_ms      : chu ky khung (ms) = thoi gian khung + khoang nghi (360 + 150)
%   opt.frames  : so khung that su da phat (NaN = khong biet), chi de canh bao va khi khong co dong X nao
%
%   O nhip dung tu dong X: o k o t0 + k T; dong X thuoc o neu lech <= 15 ms. (t0 = moc duoc nhieu dong X dung nhat,
%   T = per_ms, tinh chinh theo cac dong X do neu lech < 0,2 ms de theo sai so dong ho phat / thu.)
%   sent    = tu o dau toi o cuoi co dong X. KHONG tinh cac khung sau dong X cuoi: RX2 ra cham hon PL toi khoang 1 s
%             nen khi dung g, vai khung cuoi co the chi co dong F (dem trong r.f_after).
%   Dong F thuoc o neu -60 <= t_F - t_o <= 250 ms (t_ms cua PL lay sau khi giai ma); ngoai moi o = bat nham (junk).
%   Dong F truoc o dau tien: CRC dung -> r.f_before (khung that ma RX2 khong thay, co canh bao), CRC sai -> junk.
%   Ket qua: sent, pl_seen, pl_ok, rx_seen, rx_ok (so o), junk, x_junk (dong X lech nhip),
%     pl_only (o PL dung ma RX2 sai / khong co), rx_only (nguoc lai), pl_pct, rx_pct (dung / sent, %),
%     chber (bit kenh sai / 1792 tren khung RX2 dung), snr (dB, trung vi moi dong X trong o), t0, T,
%     slots = bang [k, PL (NaN khong co dong F / 0 sai / 1 dung), RX2 (nhu vay)], warn = cell canh bao
if nargin < 4, opt = struct(); end
if ~isfield(opt, 'frames') || isempty(opt.frames), opt.frames = NaN; end
r = struct('sent', opt.frames, 'pl_seen', size(rows, 1), 'pl_ok', 0, 'rx_seen', 0, 'rx_ok', 0, 'junk', NaN, 'x_junk', 0, ...
           'pl_only', 0, 'rx_only', 0, 'pl_pct', NaN, 'rx_pct', NaN, 'chber', NaN, 'snr', NaN, 't0', NaN, 'T', per_ms, ...
           'f_before', 0, 'f_after', 0, 'slots', zeros(0, 3), 'warn', {{}});
if ~isempty(rows), r.pl_ok = sum(rows(:, 3) == 1); end
if isempty(xrows)                                        % khong co moc nhip: chi dem dong F tren so khung da phat
    r.pl_only = r.pl_ok;
    if r.sent > 0, r.pl_pct = 100 * r.pl_ok / r.sent;  r.rx_pct = 0; end
    r.warn{end + 1} = 'RX2 khong thay khung nao (khong co dong X): phat = so khung da phat, khong dem duoc bat nham';
    return;
end

%% o nhip tu dong X
t = xrows(:, 1);  okx = xrows(:, 3) == 1;
c = t(okx);  if isempty(c), c = t; end                    % moc: uu tien khung RX2 dung
in = @(t0) abs(mod(t - t0 + per_ms / 2, per_ms) - per_ms / 2) <= 15;
[~, j] = max(arrayfun(@(t0) sum(in(t0)), c));
t0 = c(j);  T = per_ms;  g = in(t0);
k = round((t - t0) / T);
if numel(unique(k(g))) >= 5
    p = polyfit(k(g), t(g), 1);
    if abs(p(1) - per_ms) < 0.2, T = p(1); end
end
t0 = t0 + median(t(g) - t0 - T * k(g));
k = round((t - t0) / T);  g = abs(t - t0 - T * k) <= 15;
r.x_junk = sum(~g);
k0 = min(k(g));  n = max(k(g)) - k0 + 1;  t0 = t0 + T * k0;  k = k - k0;
r.sent = n;  r.t0 = t0;  r.T = T;
rx = NaN(n, 1);
for i = find(g).', rx(k(i) + 1) = max(rx(k(i) + 1), okx(i)); end

%% dong F -> o
pl = NaN(n, 1);  r.junk = 0;
for i = 1:size(rows, 1)
    d = rows(i, 1) - t0;  ok = rows(i, 3) == 1;
    kf = floor((d + 60) / T);                             % -60 <= d - kf T < T - 60
    if kf < 0
        if ok, r.f_before = r.f_before + 1; else, r.junk = r.junk + 1; end
    elseif kf >= n,        r.f_after = r.f_after + 1;
    elseif d - kf * T > 250, r.junk = r.junk + 1;
    else,                  pl(kf + 1) = max(pl(kf + 1), ok);
    end
end
r.slots = [(0:n - 1).', pl, rx];
r.pl_seen = sum(~isnan(pl));  r.pl_ok = sum(pl == 1);
r.rx_seen = sum(~isnan(rx));  r.rx_ok = sum(rx == 1);
r.pl_only = sum(pl == 1 & ~(rx == 1));  r.rx_only = sum(rx == 1 & ~(pl == 1));
r.pl_pct = 100 * r.pl_ok / n;  r.rx_pct = 100 * r.rx_ok / n;
if any(g & okx), r.chber = mean(xrows(g & okx, 7)) / 1792; end
r.snr = median(xrows(g, 8), 'omitnan');
if r.f_before, r.warn{end + 1} = sprintf('%d khung PL dung nam truoc dong X dau tien (RX2 khong thay)', r.f_before); end
if n > opt.frames
    r.warn{end + 1} = sprintf('%d o nhip > %d khung da phat: co dong X nham ngoai tin hieu', n, opt.frames);
elseif n < 0.95 * opt.frames
    r.warn{end + 1} = sprintf('chi %d o nhip / %d khung da phat (RX2 khong thay cac khung o dau / cuoi, hoac g bat dau tre)', n, opt.frames);
end
end

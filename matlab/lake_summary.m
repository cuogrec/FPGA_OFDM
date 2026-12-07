function S = lake_summary(csv, opt)
% LAKE_SUMMARY  Tong hop ket qua do kenh theo cu ly (tu cac dong lake_channel ghi vao lake_summary.csv).
%   S = lake_summary()                         doc matlab/data/lake_summary.csv
%   S = lake_summary(csv, opt)
%     opt.tag_filter ('')   regexp tren cot tag, vd '^ho_'
%     opt.plot (true)  opt.save (true: <csv>_by_dist.csv + .png)
%     opt.snr_ofdm (9)      SNR trong bang (dB) can cho OFDM
%     opt.snr_chirp ([-10 -20])  SNR trong bang (dB) ma chirp con thay: tung chirp / che do SNR thap
%                              (tu lake_selftest: -10 dB du moi chirp, -20 dB tim duoc pha vong ~90 %)
%     opt.ofdm_backoff_db (8) cong suat TB cua OFDM thap hon tone/chirp cung bien do dinh (PAPR; make_probe:
%                           8,4 dB khong cat dinh, it hon khi cat dinh) -> OFDM can snr_inband >= snr_ofdm + backoff
%     opt.amp_ref (0.9)     quy tone_dbfs ve cung bien do phat neu ghi chu co 'amp_probe=<so>'
%   Gop cac dump cung cu ly bang trung vi. Ve theo dist_m (truc log): tone_dbfs + duong khop
%   a - 10 n log10(R), noise_dbfs, SNR (ca hai cach), tau_rms / excess20 + CP 4 ms, bc50, cfo_std,
%   rho_04s, ti le khung OFDM. Uoc luong cu ly toi da cho OFDM va chirp tu duong khop (co canh bao
%   ngoai suy). Chay duoc tren Octave.
here = fileparts(mfilename('fullpath'));
if nargin < 1 || isempty(csv), csv = fullfile(here, 'data', 'lake_summary.csv'); end
if nargin < 2, opt = struct(); end
opt = defopt(opt, 'tag_filter', '');
opt = defopt(opt, 'plot', true);
opt = defopt(opt, 'save', true);
opt = defopt(opt, 'snr_ofdm', 9);
opt = defopt(opt, 'snr_chirp', [-10 -20]);
opt = defopt(opt, 'amp_ref', 0.9);
opt = defopt(opt, 'ofdm_backoff_db', 8);

D = read_csv(csv);
n0 = numel(D.tag);
keep = isfinite(D.dist_m) & D.dist_m > 0;
if ~isempty(opt.tag_filter)
    keep = keep & ~cellfun(@isempty, regexp(D.tag, opt.tag_filter, 'once'));
end
fprintf('lake_summary: %s, %d dong, dung %d (tag_filter ''%s'', co dist_m > 0)\n', csv, n0, nnz(keep), ...
        opt.tag_filter);
assert(any(keep), 'Khong co dong nao dung duoc (kiem tra tag_filter / dist_m).');
f = fieldnames(D);
for i = 1:numel(f), D.(f{i}) = D.(f{i})(keep); end

% quy bien do phat ve amp_ref neu ghi chu co amp_probe=
namp = 0;
for k = 1:numel(D.note)
    t = regexp(D.note{k}, 'amp_probe=([\d.]+)', 'tokens', 'once');
    if ~isempty(t)
        a = str2double(t{1});
        if a > 0 && isfinite(D.tone_dbfs(k))
            D.tone_dbfs(k) = D.tone_dbfs(k) + 20 * log10(opt.amp_ref / a);  namp = namp + 1;
        end
    end
end
if namp, fprintf('  da quy %d muc tone ve bien do phat %.2f (theo amp_probe= trong ghi chu)\n', namp, opt.amp_ref); end

% ---- gop theo cu ly ----
dist = unique(D.dist_m);
M = {'tone_dbfs','noise_dbfs','snr_inband_db','snr_corr_db','tau_rms_ms','excess10_ms','excess20_ms', ...
     'bc50_hz','bc90_hz','ripple_db','rho_04s','rho_4s','cfo_mean_hz','cfo_std_hz','amp_std_db', ...
     'ofdm_snr_db','n_chirp','gain'};
S = struct('dist_m', dist(:), 'n_dump', zeros(numel(dist), 1), 'ofdm_rate', nan(numel(dist), 1), ...
           'tags', {cell(numel(dist), 1)});
for i = 1:numel(M), S.(M{i}) = nan(numel(dist), 1); end
for g = 1:numel(dist)
    k = D.dist_m == dist(g);
    S.n_dump(g) = nnz(k);
    S.tags{g} = strjoin(unique(D.tag(k)), ' ');
    for i = 1:numel(M)
        v = D.(M{i})(k);  v = v(isfinite(v));
        if ~isempty(v), S.(M{i})(g) = median(v); end
    end
    nf = sum(D.ofdm_found(k));  nok = sum(D.ofdm_crc_ok(k));
    if nf > 0, S.ofdm_rate(g) = nok / nf;
    elseif any(D.n_chirp(k) > 0) || any(isfinite(D.tone_dbfs(k))), S.ofdm_rate(g) = 0; end
end
S.snr_in_corr_db = S.snr_corr_db - 10 * log10(400);        % SNR dau vao suy tu do loi chirp (B*T = 400)

% ---- duong khop suy hao ----
fit = struct('a', NaN, 'n', NaN, 'src', '', 'npt', 0);
x = log10(S.dist_m);
ok = isfinite(S.tone_dbfs);
if nnz(ok) >= 2
    p = polyfit(x(ok), S.tone_dbfs(ok), 1);
    fit = struct('a', p(2), 'n', -p(1) / 10, 'src', 'tone_dbfs - noise_dbfs', 'npt', nnz(ok));
    noise = median(S.noise_dbfs(isfinite(S.noise_dbfs)));
    snr_at = @(R) fit.a - 10 * fit.n * log10(R) - noise;
    fit.noise_dbfs = noise;
else
    ok = isfinite(S.snr_inband_db);
    if nnz(ok) >= 2
        p = polyfit(x(ok), S.snr_inband_db(ok), 1);
        fit = struct('a', p(2), 'n', -p(1) / 10, 'src', 'snr_inband_db', 'npt', nnz(ok));
        snr_at = @(R) fit.a - 10 * fit.n * log10(R);
    else
        snr_at = [];
    end
end
S.fit = fit;
S.r_ofdm_m = NaN;  S.r_chirp_m = nan(1, numel(opt.snr_chirp));
L = {};
if ~isempty(snr_at)
    L{end + 1} = sprintf('Suy hao: muc = %.1f - 10 x %.2f x log10(R) dB (khop tren %d cu ly, tu %s)', ...
                         fit.a, fit.n, fit.npt, fit.src);
    s1 = snr_at(1);                                         % SNR tai 1 m
    rr = @(snr) 10.^((s1 - snr) / (10 * fit.n));
    if fit.n > 0
        S.r_ofdm_m = rr(opt.snr_ofdm + opt.ofdm_backoff_db);
        for i = 1:numel(opt.snr_chirp), S.r_chirp_m(i) = rr(opt.snr_chirp(i)); end
        L{end + 1} = sprintf(['Cu ly toi da uoc luong (SNR trong bang cua tone/chirp): OFDM (SNR >= %g dB, ' ...
                              'tuc trong bang >= %g dB) ~%.0f m; chirp: tung chirp (%g dB) ~%.0f m, che do SNR thap (%g dB) ~%.0f m'], ...
                             opt.snr_ofdm, opt.snr_ofdm + opt.ofdm_backoff_db, S.r_ofdm_m, opt.snr_chirp(1), S.r_chirp_m(1), ...
                             opt.snr_chirp(end), S.r_chirp_m(end));
    end
    rmax = max(S.dist_m);
    if any([S.r_ofdm_m S.r_chirp_m] > 1.5 * rmax)
        L{end + 1} = sprintf(['!! NGOAI SUY: uoc luong vuot xa cu ly lon nhat da do (%.0f m); suy hao thuc ' ...
                              'thuong tang nhanh hon o xa (hap thu, bong toi, nhieu thay doi) -> chi de tham khao'], rmax);
    end
    if fit.n < 0.5 || fit.n > 3
        L{end + 1} = sprintf('!! He so n = %.2f nam ngoai 0,5..3: kiem tra gain / bien do phat / dist_m cac diem', fit.n);
    end
    if fit.npt < 3
        L{end + 1} = '!! Chi co < 3 cu ly: duong khop khong dang tin';
    end
else
    L{end + 1} = 'Chua du du lieu (can >= 2 cu ly co tone_dbfs hoac snr_inband_db) de khop suy hao';
end

% ---- in bang ----
fprintf('\n%7s %3s %8s %8s %7s %7s %7s %7s %7s %7s %7s %7s\n', 'dist_m', 'n', 'tone', 'noise', ...
        'SNRin', 'SNRcor', 'tauRMS', 'ex20', 'Bc50', 'CFOstd', 'rho04', 'OFDM%');
for g = 1:numel(dist)
    fprintf('%7.1f %3d %8.1f %8.1f %7.1f %7.1f %7.2f %7.2f %7.0f %7.2f %7.3f %7.0f\n', S.dist_m(g), ...
            S.n_dump(g), S.tone_dbfs(g), S.noise_dbfs(g), S.snr_inband_db(g), S.snr_in_corr_db(g), ...
            S.tau_rms_ms(g), S.excess20_ms(g), S.bc50_hz(g), S.cfo_std_hz(g), S.rho_04s(g), ...
            100 * S.ofdm_rate(g));
end
for k = 1:numel(L), fprintf('%s\n', L{k}); end
S.lines = L;

% ---- luu + ve ----
[d, nm] = fileparts(csv);
base = fullfile(d, [nm '_by_dist']);
if opt.save
    fid = fopen([base '.csv'], 'w');
    cols = [{'dist_m', 'n_dump'}, M, {'snr_in_corr_db', 'ofdm_rate'}];
    fprintf(fid, '%s,tags\n', strjoin(cols, ','));
    for g = 1:numel(dist)
        for i = 1:numel(cols), fprintf(fid, '%.6g,', S.(cols{i})(g)); end
        fprintf(fid, '"%s"\n', S.tags{g});
    end
    fclose(fid);
    fprintf('Da luu %s.csv\n', base);
end
if opt.plot
    fig = figure('Name', 'lake_summary', 'Color', 'w', 'Position', [40 40 1300 860]);
    R = S.dist_m;
    sp = @(k) subplot(3, 3, k);
    sp(1); semilogx(R, S.tone_dbfs, 'bo'); hold on; grid on;
    if ~isempty(snr_at) && strcmp(fit.src, 'tone_dbfs - noise_dbfs')
        rg = logspace(log10(min(R) / 1.5), log10(max(R) * 1.5), 50);
        semilogx(rg, fit.a - 10 * fit.n * log10(rg), 'r-');
        title(sprintf('Muc tone (dBFS), n = %.2f', fit.n));
    else
        title('Muc tone (dBFS)');
    end
    xlabel('cu ly (m)');
    sp(2); semilogx(R, S.noise_dbfs, 'ks'); grid on; title('Nhieu trong bang (dBFS)'); xlabel('cu ly (m)');
    sp(3); semilogx(R, S.snr_inband_db, 'bo', R, S.snr_in_corr_db, 'r^'); grid on; hold on;
    semilogx(R([1 end]), (opt.snr_ofdm + opt.ofdm_backoff_db) * [1 1], 'g--');
    legend('trong bang', 'tu tuong quan - 26 dB', 'OFDM can'); title('SNR (dB)'); xlabel('cu ly (m)');
    sp(4); semilogx(R, S.tau_rms_ms, 'bo', R, S.excess20_ms, 'r^'); grid on; hold on;
    semilogx(R([1 end]), [4 4], 'k--'); legend('tau_{rms}', 'excess -20 dB', 'CP 4 ms');
    title('Trai tre (ms)'); xlabel('cu ly (m)');
    sp(5); b = S.bc50_hz;  b(isinf(b)) = 4000;
    semilogx(R, b, 'bo'); grid on; title('Bc50 (Hz; 4000 = rong hon bang)'); xlabel('cu ly (m)');
    sp(6); semilogx(R, S.cfo_std_hz, 'bo'); grid on; title('Do lech CFO tone (Hz)'); xlabel('cu ly (m)');
    sp(7); semilogx(R, S.rho_04s, 'bo'); grid on; ylim([0 1.05]); title('rho CIR cach 0,4 s'); xlabel('cu ly (m)');
    sp(8); semilogx(R, 100 * S.ofdm_rate, 'bo-'); grid on; ylim([-5 105]); title('Khung OFDM dung (%)');
    xlabel('cu ly (m)');
    sp(9); axis off;
    W = {};  for k = 1:numel(L), W = [W, wrap_(L{k}, 58)]; end %#ok<AGROW>
    text(0, 0.5, strjoin(W, char(10)), 'FontSize', 8, 'Interpreter', 'none');
    if opt.save, print(fig, '-dpng', '-r100', [base '.png']); fprintf('Da luu %s.png\n', base); end
end
end

%% ======================================================================
function D = read_csv(f)
assert(exist(f, 'file') == 2, 'Khong thay %s', f);
t = fileread(f);
L = regexp(t, '\r?\n', 'split');
L = L(~cellfun(@isempty, strtrim(L)));
hdr = split_line(L{1});
txt = {'time', 'tag', 'file', 'note'};
D = struct();
for i = 1:numel(hdr)
    if any(strcmp(hdr{i}, txt)), D.(hdr{i}) = cell(numel(L) - 1, 1);
    else, D.(hdr{i}) = nan(numel(L) - 1, 1); end
end
for k = 2:numel(L)
    v = split_line(L{k});
    for i = 1:min(numel(hdr), numel(v))
        if iscell(D.(hdr{i})), D.(hdr{i}){k - 1} = v{i};
        else, D.(hdr{i})(k - 1) = str2double(v{i}); end
    end
end
for i = 1:numel(txt)
    if ~isfield(D, txt{i}), D.(txt{i}) = repmat({''}, numel(L) - 1, 1); end
    e = cellfun(@isempty, D.(txt{i}));  D.(txt{i})(e) = {''};
end
end

function v = split_line(s)
% tach theo dau phay, ton trong "..." (ghi chu co the chua dau phay)
v = {};  cur = '';  q = false;
for c = s
    if c == '"', q = ~q;
    elseif c == ',' && ~q, v{end + 1} = cur; cur = ''; %#ok<AGROW>
    else, cur(end + 1) = c; %#ok<AGROW>
    end
end
v{end + 1} = cur;
end

function c = wrap_(s, n)
% ngat dong tai khoang trang, moi dong <= n ky tu
c = {};  w = strsplit(s, ' ');  cur = '';
for i = 1:numel(w)
    if numel(cur) + numel(w{i}) + 1 > n && ~isempty(cur), c{end + 1} = cur; cur = w{i}; %#ok<AGROW>
    elseif isempty(cur), cur = w{i};
    else, cur = [cur ' ' w{i}]; end %#ok<AGROW>
end
if ~isempty(cur), c{end + 1} = cur; end
end

function o = defopt(o, f, d)
if ~isfield(o, f), o.(f) = d; end
end

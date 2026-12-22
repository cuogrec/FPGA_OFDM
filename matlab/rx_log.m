function out = rx_log(cmd, varargin)
% RX_LOG  Ghi so lieu tu board ZCU104 qua UART bang MATLAB (thay cho chup man hinh Tera Term).
%   DONG TERA TERM TRUOC: cong COM chi mo duoc boi mot chuong trinh.
%
%   rx_log('g', 'N', 200, 'tag', '2m', 'dist_m', 2)  chay g, dung sau 200 khung -> CSV tung khung
%   rx_log('d', 'npkt', 16, 'tag', '2m')              chup bang goc 16 x 0,51 s -> file dump
%                                                     + ofdm_channel_report (phan tich kenh)
%   rx_log('d', 'npkt', 64, 'xsct', true)             lenh D (app rev 3.8): chup vao DDR, tai qua JTAG
%                                                     (XSCT, sw/tools/get_raw.tcl) -> <base>_raw.bin
%   rx_log('d', ..., 'analyze_lake', true)            phan tich bang lake_channel (vong tham do make_probe)
%   rx_log('m', 'secs', 120, 'tag', 'quet')           giam sat tone (dung voi tone_forever.m)
%   rx_log('k')  rx_log('n')  rx_log('l')  rx_log('s')  rx_log('+')  ...   gui 1 lenh, in phan hoi
%   rx_log('t', 'value', 120)                          lenh can nhap so (t, o, b, r)
%
%   Tuy chon: 'port' ('COM6')  'baud' (115200)  'dir' (thu muc data canh rx_log.m)  'tag' ('')  'dist_m'  'depth_m'
%     'note'  'N' (200 khung)  'secs' (Inf; 60 cho 'm')  'idle' (15 s khong co du lieu thi dung)
%     'npkt' (16)  'analyze' (true)  'value' ([])
%     'xsct' (false)  'xsct_opt' (struct: .xsct .tcl .url cho xsct_get_raw)
%     'analyze_lake' (false)  'lake_opt' (struct them cho lake_channel; gain lay tu lenh s)
%   Moi lan chay g / d / m them 1 dong vao <dir>/runs.csv (kem gain_shift, rmin doc bang lenh s).
%   Che do khung thu (dem bit loi): tren board bat lenh k, MATLAB phat run_tx.m voi S.mode = 'test'.
%   App rev 4.0 (bitstream rev 5): lenh S = che do mem, K = kep; khung mem co bytes = 1792 trong CSV, raw_err = bit
%   kenh sai, cot erased (REP2) = bit ma |lambda1 + lambda2| <= 2. runs.csv: note them "[soft s clamp c]".
%   App rev 4.1: lenh R = bo thu thu hai (RX2), C = cong cac lan phat lai. Lenh g tra them out.xrows (khung RX2, 12 cot
%   nhu dong X; khung van ban do RX2 giai cung vao day, xem parse_g_uart.m) va luu <ten luot>_x.csv. 'N' chi dem khung
%   PL (dong F / [OK ] / [BAD]); khung RX2 chi dat lai dong ho 'idle'. Muon thu du khung RX2 o tin hieu yeu: dung theo
%   thoi gian ('N' lon + 'secs'), nhu test_rx2.m. runs.csv: n_frames / crc_ok la cua PL, note "[... rx2 r comb c]".
o = struct('port', 'COM6', 'baud', 115200, 'dir', '', 'tag', '', 'dist_m', NaN, ...
           'depth_m', NaN, 'note', '', 'N', 200, 'secs', Inf, 'idle', 15, 'npkt', 16, ...
           'analyze', true, 'value', [], 'xsct', false, 'xsct_opt', struct(), ...
           'analyze_lake', false, 'lake_opt', struct());
for i = 1:2:numel(varargin)
    assert(isfield(o, varargin{i}), 'Khong co tuy chon "%s"', varargin{i});
    o.(varargin{i}) = varargin{i + 1};
end
assert(ischar(cmd) && numel(cmd) == 1, 'cmd la 1 ky tu lenh cua app, vd ''g''');
if isempty(o.dir)                                   % mac dinh: thu muc data canh rx_log.m
    o.dir = fullfile(fileparts(mfilename('fullpath')), 'data');
end
guard_datadir(o.dir);                               % board gia tren path -> khong ghi vao matlab/data
if ~exist(o.dir, 'dir')
    [okd, msg] = mkdir(o.dir);
    if ~okd, error('Khong tao duoc thu muc %s: %s', o.dir, msg); end
end
tag = regexprep(o.tag, '[^\w\-]', '_');
base = fullfile(o.dir, sprintf('%s_%s', datestr(now, 'yyyymmdd_HHMMSS'), cmd));
if ~isempty(tag), base = [base '_' tag]; end

try
    s = serialport(o.port, o.baud);
catch err
    error('Khong mo duoc %s: %s\nDong Tera Term (hoac chuong trinh khac dang giu cong) roi chay lai.', ...
          o.port, err.message);
end
cleanupObj = onCleanup(@() close_port(s));
io = struct('s', s, 'buf', '', 'raw', '');
pause(0.2);  io = getlines(io);  io.buf = '';  io.raw = '';      % bo du lieu cu

out = struct('cmd', cmd, 'files', {{}});
if any(cmd == 'gdm')
    [io, st] = status(io);
    out.status = st;
    fprintf('Board: gain_shift %d, rmin %d, test %d', st.gain_shift, st.rmin, st.test);
    if ~isnan(st.soft), fprintf(', soft %d, clamp %d, pl %d', st.soft, st.clamp, st.pl); end
    if ~isnan(st.rx2), fprintf(', rx2 %d, comb %d', st.rx2, st.comb); end
    fprintf('\n');
end

switch cmd
    %% ------------------------------------------------------------------ g
    case 'g'
        if st.test == 0
            fprintf('(Che do test dang TAT: chi dem duoc khung OK/CRC. Muon dem bit loi: rx_log(''k''))\n');
        end
        io = send(io, 'g');
        G = parse_g_uart({});  t0 = tic;  tl = tic;      % dong F / X ... -> G.rows, G.xrows (dung chung voi chay kho)
        if o.N >= 1e6 && isfinite(o.secs), fprintf('Dang thu %.0f s ...\n', o.secs);
        else, fprintf('Dang thu %d khung ...\n', o.N); end
        while size(G.rows, 1) < o.N && toc(t0) < o.secs && toc(tl) < o.idle
            [io, L] = getlines(io);
            n = size(G.rows, 1);  nx = size(G.xrows, 1);
            G = parse_g_uart(L, G);
            for i = n + 1:size(G.rows, 1), print_frame(i, G.rows(i, :)); end
            for i = nx + 1:size(G.xrows, 1), print_xframe(i, G.xrows(i, :)); end
            if size(G.rows, 1) > n || size(G.xrows, 1) > nx, tl = tic; end
            pause(0.05);
        end
        if toc(tl) >= o.idle, fprintf('(%.0f s khong nhan duoc khung nao -> dung)\n', o.idle); end
        io = send(io, 'x');
        [io, L] = wait_prompt(io, 5);
        rows = G.rows;                                  % khung PL den sau khi da go phim dung: khong dem (nhu cu)
        G2 = parse_g_uart(L, setfield(G, 'rows', zeros(0, 8))); %#ok<SFLD>
        sm = G2.summary;  xrows = G2.xrows;             % khung RX2 ra cham hon PL toi ~1 s: lay ca sau phim dung
        out.rows = rows;  out.summary = sm;  out.xrows = xrows;
        out.raw = io.raw;                               % toan bo text tu board (vd dong '>>> message complete')
        csvf = [base '.csv'];
        % rev 3.9: cot 8 erased = bit ma bi xoa (khung REP2, NaN voi khung khac); raw_err = bit kenh sai
        write_rows(csvf, 't_ms,seq,crc_ok,cfo_hz,bit_err,bytes,raw_err,erased', rows, ...
                   '%.0f,%.0f,%.0f,%.2f,%.0f,%.0f,%.0f,%.0f');
        save_text([base '.log'], io.raw);
        out.files = {csvf, [base '.log']};
        if isequal(st.rx2, 1) || ~isempty(xrows)        % app rev 4.1
            xf = [base '_x.csv'];
            write_rows(xf, 't_ms,seq,ok,cfo_hz,bit_err,M,chan_err,snr_db,type,how,ncomb,ms', xrows, ...
                       '%.0f,%.0f,%.0f,%.2f,%.0f,%.2f,%.0f,%.1f,%.0f,%.0f,%.0f,%.0f');
            out.files{end + 1} = xf;
        end
        n = size(rows, 1);  nok = sum(rows(:, 3));
        ber = sm.ber;                                   % tu dong 'test:' cua app
        if isnan(ber) && n && all(~isnan(rows(:, 5))), ber = sum(rows(:, 5)) / (1768 * n); end
        fprintf('\n%d khung: %d OK, %d loi CRC (FER %.1f%%)', n, nok, n - nok, 100 * (1 - nok / max(n, 1)));
        if ~isnan(ber), fprintf(', BER sau giai ma %.2e', ber); end
        if ~isnan(sm.chber), fprintf(', BER kenh (truoc FEC) %.2e', sm.chber); end
        if n, fprintf(', CFO %+.2f +/- %.2f Hz', mean(rows(:, 4)), std(rows(:, 4))); end
        fprintf('\n');
        if ~isempty(sm.detected)
            fprintf('Board: detected %d, demapped %d, I2S drops %d\n', sm.detected, sm.demapped, sm.drops);
        end
        if ~isnan(sm.dec_avg)                           % app rev 4.0
            fprintf('Giai ma: %d khung dung qua mem, %d qua cung; thoi gian TB %.2f ms, max %.2f ms (%d/%d khung mem)\n', ...
                    sm.soft, sm.hard, sm.dec_avg, sm.dec_max, sum(rows(:, 6) == 1792), n);
        end
        if ~isnan(sm.rx2_n)                             % app rev 4.1
            fprintf(['RX2: %d khung, %d dung (%d khung PL khong co, %d nho cong cac lan phat); thoi gian moi goi TB %.0f ms, ' ...
                     'max %.0f ms; overrun %d\n'], sm.rx2_n, sm.rx2_ok, sm.rx2_only, sm.rx2_comb, sm.rx2_avg, sm.rx2_max, ...
                     sm.rx2_overrun);
        end
        if ~isempty(G2.rx2_note), fprintf('!!! %s\n', G2.rx2_note{:}); end
        if ~isnan(st.soft)
            sr = '';  if ~isnan(st.rx2), sr = sprintf(' rx2 %d comb %d', st.rx2, st.comb); end
            o.note = strtrim(sprintf('%s [soft %d clamp %d%s]', o.note, st.soft, st.clamp, sr));
        end
        add_run(o, cmd, st, n, nok, sm, ber, mean_or_nan(rows, 4), csvf);

    %% ------------------------------------------------------------------ d
    case 'd'
      if o.xsct
        % lenh D (app rev 3.8): chup vao DDR, khong in mau; tai qua JTAG bang XSCT
        t0 = tic;  iD = numel(io.raw);
        io = send(io, 'D');
        io = wait_text(io, 'packets', 3);
        if isempty(strfind(io.raw(iD + 1:end), 'packets'))
            error('Board khong hoi so goi sau lenh D: app tren board chua phai rev 3.8?');
        end
        io = send(io, sprintf('%d\r', o.npkt));
        fprintf('Dang chup %d goi (%.1f s) vao DDR (lenh D) ...\n', o.npkt, 0.512 * o.npkt);
        [io, ln] = wait_line(io, 'RAWMEM', 0.512 * o.npkt + 10);
        tk = regexp(ln, 'RAWMEM (0x[0-9a-fA-F]+) (\d+)', 'tokens', 'once');
        if isempty(tk)
            save_text([base '_D.log'], io.raw);
            error('Khong nhan duoc dong RAWMEM (DMA loi? xem %s_D.log)', base);
        end
        [io, ~] = wait_prompt(io, 3);
        logf = [base '_D.log'];
        save_text(logf, io.raw);
        % dong cong COM truoc khi dung JTAG: UART va JTAG la hai kenh rieng cua FTDI nen khong bat
        % buoc, nhung khong giu tai nguyen nao trong luc XSCT chay (sau day khong dung UART nua)
        close_port(s);
        dumpf = [base '_raw.bin'];
        nw = str2double(tk{2});
        [~, xs, xi] = xsct_get_raw(tk{1}, nw, dumpf, o.xsct_opt);
        out.xsct = xi;  out.xsct_secs = xs;  out.files = {dumpf, logf};
        fprintf('Da luu %s (%d mau), tong %.1f s (chup + XSCT)\n', dumpf, nw, toc(t0));
      else
        io = send(io, 'd');
        io = wait_text(io, 'packets', 3);
        io = send(io, sprintf('%d\r', o.npkt));
        i0 = numel(io.raw);
        fprintf('Dang chup %d goi (%.1f s) va nhan qua UART (khoang %.0f s) ...\n', ...
                o.npkt, 0.512 * o.npkt, 4.5 * o.npkt);
        tl = tic;  tp = tic;  nprev = 0;
        while isempty(strfind(io.raw(max(1, i0 - 10):end), 'RAW_END')) && toc(tl) < o.idle
            io = getlines(io);  io.buf = '';
            if numel(io.raw) > nprev, nprev = numel(io.raw); tl = tic; end
            if toc(tp) > 5, fprintf('  %.0f kB\n', numel(io.raw) / 1024); tp = tic; end
            pause(0.05);
        end
        assert(~isempty(strfind(io.raw, 'RAW_END')), 'Khong nhan du dump (khong thay RAW_END).');
        [io, ~] = wait_prompt(io, 3);
        dumpf = [base '_dump.txt'];
        save_text(dumpf, io.raw);
        out.files = {dumpf};
        fprintf('Da luu %s\n', dumpf);
      end
        nfr = NaN; nok = NaN; ber = NaN; cfo = NaN;
        if o.analyze
            if o.analyze_lake || o.xsct
                % vong tham do khong nhat thiet co khung OFDM -> loi o day khong lam hong phan sau
                try
                    R = ofdm_channel_report(dumpf, struct('tag', o.tag));
                    out.report = R;
                    nfr = R.n_frames; nok = R.crc_ok; ber = R.ber; cfo = R.cfo_mean_hz;
                catch err
                    fprintf('ofdm_channel_report: %s\n', err.message);
                end
            else
                R = ofdm_channel_report(dumpf, struct('tag', o.tag));
                out.report = R;
                nfr = R.n_frames; nok = R.crc_ok; ber = R.ber; cfo = R.cfo_mean_hz;
            end
        end
        if o.analyze_lake
            lo = o.lake_opt;
            lo.gain = st.gain_shift;
            if ~isfield(lo, 'tag'), lo.tag = o.tag; end
            if ~isfield(lo, 'dist_m'), lo.dist_m = o.dist_m; end
            if ~isfield(lo, 'note'), lo.note = o.note; end
            out.lake = lake_channel(dumpf, lo);
        end
        add_run(o, cmd, st, nfr, nok, getfield(parse_g_uart({}), 'summary'), ber, cfo, dumpf);

    %% ------------------------------------------------------------------ m
    case 'm'
        secs = o.secs;  if isinf(secs), secs = 60; end
        io = send(io, 'm');
        rows = zeros(0, 6);  t0 = tic;
        fprintf('Giam sat tone %.0f s ...\n', secs);
        while toc(t0) < secs
            [io, L] = getlines(io);
            for i = 1:numel(L)
                if strncmp(L{i}, 'M,', 2)
                    v = sscanf(L{i}(3:end), '%f,%f,%f,%f,%f,%f');
                    if numel(v) == 6
                        rows(end + 1, :) = v.'; %#ok<AGROW>
                        fprintf('%4d  %9.1f Hz  %6.1f dBFS  coh %.2f\n', v(1), v(2), v(3), v(6));
                    end
                end
            end
            pause(0.05);
        end
        io = send(io, 'x');
        [io, ~] = wait_prompt(io, 3);
        logf = [base '.log'];  csvf = [base '.csv'];
        save_text(logf, io.raw);
        write_rows(csvf, 'k,f_hz,dbfs,bb,peak,coh', rows, '%.0f,%.1f,%.1f,%.0f,%.0f,%.2f');
        out.rows = rows;  out.files = {csvf, logf};
        if o.analyze && size(rows, 1) > 2 && exist('read_tone_log', 'file')
            out.tone = read_tone_log(logf);
        end
        add_run(o, cmd, st, size(rows, 1), NaN, getfield(parse_g_uart({}), 'summary'), NaN, NaN, csvf);

    %% ------------------------------------------------- lenh 1 ky tu khac
    otherwise
        io = send(io, cmd);
        if ~isempty(o.value)
            io = wait_text(io, ']:', 3);
            io = send(io, sprintf('%g\r', o.value));
        end
        tmax = 4;  if cmd == 'n' || cmd == 'l', tmax = 8; end
        [io, L] = wait_prompt(io, tmax);
        fprintf('%s\n', L{:});
        out.lines = L;
        fid = fopen(fullfile(o.dir, 'session.log'), 'a');
        if fid > 0                                      % ghi log phien, khong bat buoc
            fprintf(fid, '--- %s  lenh %s ---\n%s\n', datestr(now, 'yyyy-mm-dd HH:MM:SS'), cmd, ...
                    strjoin(L, newline));
            fclose(fid);
        end
end
end

%% ======================================================================
function close_port(s)
try, delete(s); catch, end
end

function io = send(io, txt)
write(io.s, uint8(txt), 'uint8');
end

function [io, L] = getlines(io)
L = {};
n = io.s.NumBytesAvailable;
if n > 0
    d = char(read(io.s, n, 'uint8'));
    d = d(:).';
    io.raw = [io.raw d];
    io.buf = [io.buf d];
end
k = find(io.buf == char(10));
if ~isempty(k)
    chunk = io.buf(1:k(end));
    io.buf = io.buf(k(end) + 1:end);
    L = regexp(chunk, '\n', 'split');
    L = strrep(L(1:end - 1), char(13), '');
end
end

function [io, L] = wait_prompt(io, tmax)
% doc den khi app in lai dau nhac "> " (cuoi bo dem, chua xuong dong)
L = {};  t = tic;
while toc(t) < tmax
    [io, Li] = getlines(io);
    L = [L, Li]; %#ok<AGROW>
    if numel(io.buf) >= 2 && strcmp(io.buf(end - 1:end), '> '), break; end
    pause(0.05);
end
end

function [io, ln] = wait_line(io, key, tmax)
% doc den khi co mot dong (da xuong dong) chua key; ln = dong do ('' neu het gio)
ln = '';  t = tic;
while toc(t) < tmax
    [io, L] = getlines(io);
    for i = 1:numel(L)
        if ~isempty(strfind(L{i}, key)), ln = L{i}; return; end
    end
    pause(0.05);
end
end

function io = wait_text(io, txt, tmax)
t = tic;
while toc(t) < tmax
    io = getlines(io);
    if ~isempty(strfind(io.buf, txt)) || ~isempty(strfind(io.raw(max(1, end - 200):end), txt)), return; end
    pause(0.05);
end
warning('Khong thay "%s" tu board', txt);
end

function [io, st] = status(io)
io = send(io, 's');
[io, L] = wait_prompt(io, 3);
st = struct('gain_shift', NaN, 'rmin', NaN, 'test', 0, 'line', '', 'soft', NaN, 'clamp', NaN, 'pl', NaN, ...
            'rx2', NaN, 'comb', NaN);
for i = 1:numel(L)
    if ~isempty(strfind(L{i}, 'gain_shift'))
        st.line = L{i};
        [k, x] = app_parse_line(L{i});                  % rev 4.0: soft / clamp / pl, rev 4.1: rx2 / comb (NaN o app cu)
        if strcmp(k, 'status'), st.soft = x.soft;  st.clamp = x.clamp;  st.pl = x.pl;  st.rx2 = x.rx2;  st.comb = x.comb; end
        t = regexp(L{i}, 'gain_shift (\d+)', 'tokens', 'once');  if ~isempty(t), st.gain_shift = str2double(t{1}); end
        t = regexp(L{i}, 'rmin (\d+)', 'tokens', 'once');        if ~isempty(t), st.rmin = str2double(t{1}); end
        t = regexp(L{i}, 'test (\d)', 'tokens', 'once');         if ~isempty(t), st.test = str2double(t{1}); end
    end
end
end

function print_frame(n, v)
if isnan(v(5)), e = ''; else, e = sprintf('  bit loi %4d', v(5)); end
if ~isnan(v(7)) && v(7) ~= v(5), e = sprintf('%s  (kenh sai %d, da sua)', e, v(7)); end
if numel(v) >= 8 && ~isnan(v(8))
    if v(6) == 1792, e = sprintf('%s  [REP2 mem, |l|<=2: %d]', e, v(8)); else, e = sprintf('%s  [REP2 xoa %d]', e, v(8)); end
end
if v(6) == 1792 && (numel(v) < 8 || isnan(v(8))), e = [e '  [mem]']; end
ok = 'CRC';  if v(3), ok = 'OK '; end
fprintf('%4d  seq %3d  %s  CFO %+6.2f Hz%s\n', n, v(2), ok, v(4), e);
end

function print_xframe(n, v)
% khung RX2: [t_ms seq ok cfo bit_err M chan_err snr_db type how ncomb ms]
if ~v(3), fprintf('      RX2 %4d  ---  hong  CFO %+6.2f Hz  M %.2f  SNR %.1f dB\n', n, v(4), v(6), v(8)); return; end
e = '';  if ~isnan(v(8)), e = sprintf('  SNR %.1f dB', v(8)); end
if v(11) > 1, e = sprintf('%s  [cong %d lan phat]', e, v(11)); end
fprintf('      RX2 %4d  seq %3d  OK   CFO %+6.2f Hz  kenh sai %d%s\n', n, v(2), v(4), v(7), e);
end

function write_rows(f, hdr, rows, fmt)
fid = fopen_chk(f, 'w');
fprintf(fid, '%s\n', hdr);
fprintf(fid, [fmt '\n'], rows.');
fclose(fid);
fprintf('Da luu %s (%d dong)\n', f, size(rows, 1));
end

function save_text(f, txt)
% ghi dung tung byte nhan tu board (UTF-8 giu nguyen, khong ma hoa lai)
fid = fopen_chk(f, 'w');  fwrite(fid, uint8(double(txt)), 'uint8');  fclose(fid);
end

function m = mean_or_nan(rows, c)
if isempty(rows), m = NaN; else, m = mean(rows(:, c)); end
end

function add_run(o, cmd, st, n, nok, sm, ber, cfo, file)
runs_csv_append(o.dir, cmd, o, st, n, nok, sm, ber, cfo, file);     % dung chung voi ofdm33_gui
end

function s = num2s(x)
if isempty(x), s = ''; else, s = sprintf('%d', x); end
end

function fid = fopen_chk(f, mode)
[fid, msg] = fopen(f, mode);
if fid < 0
    error('Khong ghi duoc file %s (%s). File dang mo trong Excel? Thu muc chi doc?', f, msg);
end
end

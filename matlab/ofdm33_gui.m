function h = ofdm33_gui(varargin)
% OFDM33_GUI  Cua so dieu khien + hien thi cho board ZCU104 (app rev 3.9), thay Tera Term khi do.
%   ofdm33_gui                         ket noi board (chon COM, bam Ket noi). DONG TERA TERM TRUOC.
%   ofdm33_gui('replay', 'file.log')   phat lai log Tera Term / uart.log / log cua rx_log (khong can board)
%   ofdm33_gui(..., 'speed', 20)       toc do phat lai (1 = thoi gian that theo t_ms / M / UART 115200; Inf = nhanh nhat)
%   ofdm33_gui(..., 'port', 'COM6', 'tag', 'be_T1', 'datadir', '<thu muc>')
%   ofdm33_gui(..., 'rmin_answer', k)  tra loi san hop hoi sau lenh n (k = so thu tu nut, de kiem thu)
%   ofdm33_gui(..., 'xsct', 'xsct.bat', 'xsct_timeout', 60)   duong dan XSCT (mac dinh tu tim), timeout tai D (s)
%   h = ofdm33_gui(...)  -> h.fig, h.isDone() (phat lai xong + phan tich xong), h.tab('Khung'|'Tone'|'Dump'|'Phat'),
%                           h.export('a.png') (exportapp), h.state() (so lieu de kiem thu), h.sessdir
%
%   Doc UART bang timer 50 ms (NumBytesAvailable + read), khong co vong while cho trong callback.
%   Lenh can nhap so (r, t, f, d, D): gui phim, cho dau nhac "[mac dinh]: " roi gui so + CR (nhu rx_log).
%   Moi dong deu di qua app_parse_line.m (dinh dang tu printf cua sw/ofdm33_app.c rev 3.9; FEC: dropdown off / FEC / REP2
%   gui e den khi dung loai; bang khung co cot loai + bit xoa cua khung REP2).
%   App rev 4.0 (bitstream rev 5): o chon "mềm (S)" / "kẹp (K)" (gui S / K roi s); o trang thai FEC them "· mềm";
%   cot loai khung 'REP2 mềm' / 'FEC cứng' (tag soft / hard; dong F khung mem 1792 byte = 'mềm'); khung mem:
%   BER kenh = fixed / 1792 (khong cong erased), cot "|λ|≤2" thay "xóa"; dong dung g them so khung mem / cung va
%   thoi gian giai ma TB / max. Preset be KHONG doi soft (nhu loai khung).
%   App rev 4.1: hai o "RX2 (R)" / "gộp (C)" (gui R / C roi s); o trang thai FEC them "+ RX2"; khung do bo thu thu hai
%   giai co loai '... rx2' ('REP2 rx2 x2' = da cong 2 lan phat). Che do van ban: khung RX2 (chi in khi PL khong co) tinh
%   vao o "Khung đúng / tổng"; che do test: dong X vao bang va dong dem duoi cung ("RX2 n/m đúng"), KHONG vao cac o va
%   do thi (cua PL). runs.csv: chi dem khung PL (nhu rx_log); frames.csv: khung RX2 co bytes 0, ftype '... rx2'.
%   UART doc dang byte: giai ma UTF-8 (giu phan byte do dang cua ky tu nhieu byte sang lan doc sau);
%   uart.log = byte tho nhan tu board (phat lai: cac dong cua log, UTF-8). Phat lai log cu da bi ma hoa hai lan
%   ("Nguyá»n", do GUI truoc 07/12/2026 ghi) -> tu sua lai khi doc.
%   Luan phien g + dump (nut o cot dieu khien): g den N khung hoac T giay -> dung -> dump npkt goi (d / D)
%   -> g vong sau -> phan tich dump (sau khi da gui g); tab Khung cong don qua cac vong, tab Dump ve dump moi
%   nhat + SNR / CFO theo vong. Phat lai: nut nay chi bat che do cong don / ve theo vong (khong gui lenh).
%   Luu: <datadir>/gui_<yyyymmdd_HHMMSS>_<tag>/ uart.log, frames.csv, tone.csv, dump + .mat/.png phan tich;
%        moi lan g / d / m them 1 dong vao <datadir>/runs.csv (che do phat lai: runs.csv trong thu muc phien).
%   rmin sau lenh n: rmin_rule.m (sqrt(R_noise x R_signal) neu da co muc tin hieu, khong thi 8 x R_noise).

%% ---------------- PRESET BE (sua trong gui_preset_for.m) ----------------
% theo rev app: tu 4.1 gain 7, rmin 10500; cu hon hoac chua biet gain 4, rmin 1000. Cap nhat khi nhan ra rev (set_preset).
PRESET = gui_preset_for('');

%% ---------------- tuy chon ----------------
here = fileparts(mfilename('fullpath'));
o = struct('replay', '', 'speed', 1, 'port', '', 'tag', '', 'datadir', fullfile(here, 'data'), 'rmin_answer', [], ...
           'xsct', '', 'xsct_timeout', 60);
args = varargin;
if ~isempty(args) && ischar(args{1}) && strcmpi(args{1}, 'replay')
    o.replay = args{2};  args = args(3:end);
end
for ia = 1:2:numel(args)
    assert(isfield(o, args{ia}), 'Khong co tuy chon "%s"', args{ia});
    o.(args{ia}) = args{ia + 1};
end
REPLAY = ~isempty(o.replay);
if REPLAY && isempty(o.tag), [~, o.tag] = fileparts(o.replay); o.tag = ['replay_' o.tag]; end
% chan ghi nham vao du lieu that: phat lai / XSCT gia / board gia (serialport tren path khong phai cua MATLAB)
% phai ghi vao thu muc tam. Phat lai khong chi 'datadir' -> mac dinh tempdir.
if REPLAY && ~any(strcmpi(args(1:2:end), 'datadir')), o.datadir = fullfile(tempdir, 'ofdm33_replay'); end
why = '';
if REPLAY, why = 'phát lại';
elseif ~isempty(o.xsct)
    [~, xn] = fileparts(o.xsct);
    if ~strcmpi(xn, 'xsct'), why = sprintf('XSCT giả (%s)', o.xsct); end
end
guard_datadir(o.datadir, why);

P = ofdm_params();
PER_DEF = 1000 * ((P.N + P.CP) * P.frame_syms / P.fsb + 0.050);   % ms, khung + khoang nghi 50 ms (run_tx)
LSB_FS = @(g) 4096 * 2.^g * 0.5;                                    % |bb| LSB ung voi 0 dBFS ADC
NUART = 2000;

%% ---------------- trang thai (dung chung cho cac ham long) ----------------
S = struct('gain', NaN, 'ch', '', 'sync_en', NaN, 'thr', NaN, 'toffs', NaN, 'bb_shift', NaN, 'rmin', NaN, ...
           'test', NaN, 'fec', NaN, 'agc', NaN, 'nb', NaN, 'ltf', NaN, 'verbose', NaN, 'rev', '', ...
           'sync', NaN, 'demap', NaN, 'drops', NaN, 'cfo', NaN, 'soft', NaN, 'clamp', NaN, 'pl', NaN, ...
           'rx2', NaN, 'comb', NaN);              % soft/clamp/pl: rev 4.0; rx2/comb: rev 4.1
sp = [];  rxbuf = '';  rxpend = uint8([]);  idle = false;  t_idle = tic;  q = {};  pend_val = [];  busy = '';  t_rx = tic;
uart = cell(0, 1);  uart_dirty = false;
revst = app_rev_detect();                         % nhan dang rev: banner > dau hieu REP2 > bang help
run = new_run();  nrun = 0;
tone = struct('rows', zeros(0, 6), 'g', NaN, 'active', false);
dmp = struct('active', false, 'n', 0, 'k', 0, 'x', zeros(0, 2, 'int16'), 'kind', 'd');
D = struct('file', {}, 'label', {}, 'lk', {}, 'rep', {}, 'msg', {}, 'r', {});    % r: mau bang goc (de xem lai khong doc file)
xs = [];  xs_shown = 0;                    % XSCT dang chay nen; so ky tu stdout XSCT da dua ra cua so UART
ana_q = {};  ana_t = tic;                  % file dump cho phan tich; luc file dau hang doi duoc them
sig = struct('Rs', NaN, 'g', NaN, 'src', '');   % muc tin hieu gan nhat (R_signal o gain g) cho luat rmin sau n
% luan phien g + dump: on = dang chay (gui lenh); acc = cong don cac lan g (ca khi phat lai)
alt = struct('on', false, 'phase', '', 'k', 0, 't_g', tic, 't_ph', tic, 't0', tic, 'n0', 0);
acc = new_acc();
altr = struct('k', {}, 't', {}, 'n', {}, 'ok', {}, 'cfo_g', {}, 'file', {}, 't_d', {}, 'snr', {}, 'cfo_d', {});
player = [];  play_stop = true;
rp = struct('lines', {{}}, 't', [], 'pos', 1, 'vt', 0, 'tic', [], 'done', false);
dirty = struct('frames', false, 'tone', false, 'status', false);
last_draw = tic;
sessdir = '';  fid_uart = -1;  fid_fr = -1;  fid_tone = -1;
runs_dir = o.datadir;

%% ---------------- giao dien ----------------
U = struct();
build_ui();
start_session();
tmr = timer('ExecutionMode', 'fixedSpacing', 'Period', 0.05, 'BusyMode', 'drop', ...
            'TimerFcn', @(~, ~) tick(), 'Name', 'ofdm33_gui');
if REPLAY
    load_replay(o.replay);
    U.lampLbl.Text = sprintf('PHÁT LẠI x%g: %s', o.speed, o.replay);
    U.lamp.Color = [0.2 0.5 1];
end
start(tmr);

h = struct('fig', U.fig, 'isDone', @is_done, 'tab', @sel_tab, 'export', @(f) exportapp(U.fig, f), ...
           'state', @get_state, 'sessdir', sessdir);

%% ======================================================================
%%                               GIAO DIEN
%% ======================================================================
    function build_ui()
        U.fig = uifigure('Name', 'OFDM33 – điều khiển board ZCU104', 'Position', [40 40 1440 900], ...
                         'CloseRequestFcn', @(~, ~) on_close());
        g = uigridlayout(U.fig, [3 2]);
        g.RowHeight = {64, '1x', 175};  g.ColumnWidth = {225, '1x'};  g.Padding = [4 4 4 4];  g.RowSpacing = 4;

        % ---------- thanh trang thai ----------
        top = uigridlayout(g, [2 12]);  top.Layout.Row = 1;  top.Layout.Column = [1 2];
        top.Padding = [2 2 2 2];  top.RowSpacing = 2;  top.ColumnSpacing = 6;
        top.ColumnWidth = {90, 80, 18, 230, 70, 170, 95, 70, 70, 70, 70, '1x'};
        ports = {};
        try, ports = cellstr(serialportlist("available")); catch, end
        if ~isempty(o.port) && ~any(strcmp(ports, o.port)), ports = [{o.port}, ports]; end
        if isempty(ports), ports = {'(không có)'}; end
        U.port = uidropdown(top, 'Items', ports);  U.port.Layout.Row = 1;  U.port.Layout.Column = 1;
        if ~isempty(o.port), U.port.Value = o.port; end
        U.conn = uibutton(top, 'Text', 'Kết nối', 'ButtonPushedFcn', @(~, ~) on_connect());
        U.conn.Layout.Row = 1;  U.conn.Layout.Column = 2;
        U.lamp = uilamp(top, 'Color', [0.6 0.6 0.6]);  U.lamp.Layout.Row = 1;  U.lamp.Layout.Column = 3;
        U.lampLbl = uilabel(top, 'Text', 'chưa kết nối');  U.lampLbl.Layout.Row = 1;  U.lampLbl.Layout.Column = 4;
        names1 = {'rev', 'gain', 'rmin', 'thr', 'drops', 'cfo', 'sync'};
        for k = 1:numel(names1)
            U.(['st_' names1{k}]) = stlabel(top, 1, 4 + k);
        end
        U.note = uilabel(top, 'Text', '', 'FontColor', [0.7 0.3 0]);  U.note.Layout.Row = 1;  U.note.Layout.Column = 12;
        names2 = {'agc', 'fec', 'test', 'nb', 'ltf', 'ch', 'verbose'};
        for k = 1:numel(names2)
            U.(['st_' names2{k}]) = stlabel(top, 2, 4 + k);
        end
        U.mode = uilabel(top, 'Text', '', 'FontWeight', 'bold');  U.mode.Layout.Row = 2;  U.mode.Layout.Column = [1 4];
        U.preset = uibutton(top, 'Text', 'Preset bể', 'FontWeight', 'bold', 'ButtonPushedFcn', @(~, ~) on_preset(), ...
                            'Tooltip', preset_tip());
        U.preset.Layout.Row = 2;  U.preset.Layout.Column = 12;

        % ---------- cot dieu khien ----------
        pl = uipanel(g, 'Title', 'ĐIỀU KHIỂN');  pl.Layout.Row = 2;  pl.Layout.Column = 1;
        c = uigridlayout(pl, [20 3]);  c.RowHeight = repmat({24}, 1, 20);  c.ColumnWidth = {'1x', '1x', '1x'};
        c.Padding = [4 4 4 4];  c.RowSpacing = 4;  c.Scrollable = 'on';
        U.b_s = cbtn(c, 1, 1, 's', @() cmd_simple('s'), 'trạng thái');
        U.b_n = cbtn(c, 1, 2, 'n', @() cmd_simple('n'), 'đo nhiễu (tự đặt rmin = 8x nhiễu)');
        U.b_l = cbtn(c, 1, 3, 'l', @() cmd_simple('l'), 'mức tone 33 kHz');
        U.b_g = cbtn(c, 2, [1 2], '▶ g', @() cmd_simple('g'), 'thu khung');
        U.b_stop = cbtn(c, 2, 3, '■ dừng', @() on_stop(), 'dừng g / m');
        U.b_stop.FontColor = [0.8 0 0];
        lb = uilabel(c, 'Text', 'gain');  lb.Layout.Row = 3;  lb.Layout.Column = 1;
        U.b_minus = cbtn(c, 3, 2, '−', @() cmd_cfg('-'), 'gain_shift - 1 (rmin / 4, tắt AGC)');
        U.b_plus  = cbtn(c, 3, 3, '+', @() cmd_cfg('+'), 'gain_shift + 1 (rmin x 4, tắt AGC)');
        lb = uilabel(c, 'Text', 'rmin');  lb.Layout.Row = 4;  lb.Layout.Column = 1;
        % o rmin / thr luon hien gia tri THAT cua board (dong s, # rmin, +/-, level...); chu xam = chua doc tu board,
        % nen vang = da sua tay nhung chua bam Dat (hoac board chua xac nhan)
        U.e_rmin = uieditfield(c, 'numeric', 'Value', PRESET.rmin, 'Limits', [0 Inf], 'RoundFractionalValues', 'on', ...
                             'ValueDisplayFormat', '%.0f', 'FontColor', [0.6 0.6 0.6], ...
                             'ValueChangedFcn', @(e, ~) mark_edit(e, 'rmin'), ...
                             'Tooltip', 'Sau mỗi lần +/- (gain ×4/÷4) phải đặt lại rmin. Luôn kiểm g im lặng tại chỗ.');
        U.e_rmin.Layout.Row = 4;  U.e_rmin.Layout.Column = 2;
        U.b_rmin = cbtn(c, 4, 3, 'Đặt', @() cmd_num('r', U.e_rmin.Value), 'lệnh r — sau mỗi lần +/- (gain ×4/÷4) phải đặt lại rmin');
        lb = uilabel(c, 'Text', 'thr');  lb.Layout.Row = 5;  lb.Layout.Column = 1;
        U.e_thr = uieditfield(c, 'numeric', 'Value', 180, 'Limits', [1 255], 'RoundFractionalValues', 'on', ...
                              'FontColor', [0.6 0.6 0.6], 'ValueChangedFcn', @(e, ~) mark_edit(e, 'thr'));
        U.e_thr.Layout.Row = 5;  U.e_thr.Layout.Column = 2;
        U.b_thr = cbtn(c, 5, 3, 'Đặt', @() cmd_num('t', U.e_thr.Value), 'lệnh t (1/256)');
        U.cb_agc  = ccb(c, 6, 1, 'AGC',  @() cmd_toggle('a'));
        U.cb_fec  = uidropdown(c, 'Items', {'FEC off', 'FEC', 'REP2'}, 'ItemsData', [0 1 2], 'Value', 1, ...
                               'Tooltip', 'lệnh e (rev 3.9 quay vòng off -> FEC -> REP2)', ...
                               'ValueChangedFcn', @(s, ~) cmd_fec(s));
        U.cb_fec.Layout.Row = 6;  U.cb_fec.Layout.Column = 2;
        U.cb_test = ccb(c, 6, 3, 'test', @() cmd_toggle('k'));
        U.cb_nb   = ccb(c, 7, 1, 'nb',   @() cmd_toggle('p'));
        U.cb_v    = ccb(c, 7, [2 3], 'verbose (v)', @() cmd_toggle('v'));
        lb = uilabel(c, 'Text', 'ltf');  lb.Layout.Row = 8;  lb.Layout.Column = 1;
        U.dd_ltf = uidropdown(c, 'Items', {'0', '4', '8'}, 'ValueChangedFcn', @(s, ~) cmd_ltf(s));
        U.dd_ltf.Layout.Row = 8;  U.dd_ltf.Layout.Column = 2;
        U.cb_soft = ccb(c, 8, 3, 'mềm (S)', @() cmd_toggle('S'));       % rev 4.0 + bitstream rev 5
        U.cb_soft.Tooltip = 'lệnh S: quyết định mềm (λ 8 bit + Viterbi mềm), cần app rev 4.0 + bitstream rev 5';
        lb = uilabel(c, 'Text', 'kênh');  lb.Layout.Row = 9;  lb.Layout.Column = 1;
        U.dd_ch = uidropdown(c, 'Items', {'L', 'R'}, 'ValueChangedFcn', @(s, ~) cmd_ch(s));
        U.dd_ch.Layout.Row = 9;  U.dd_ch.Layout.Column = 2;
        U.cb_clamp = ccb(c, 9, 3, 'kẹp (K)', @() cmd_toggle('K'));
        U.cb_clamp.Tooltip = 'lệnh K: kẹp |λ| ở 4 × trung vị của khung trước Viterbi mềm (chống nhiễu xung)';
        U.cb_rx2 = ccb(c, 10, 1, 'RX2 (R)', @() cmd_toggle('R'));       % rev 4.1
        U.cb_rx2.Tooltip = 'lệnh R: bộ thu thứ hai trên A53 giải từ baseband thô (khung FEC / REP2, ltf 0), cần app rev 4.1';
        U.cb_comb = ccb(c, 10, [2 3], 'gộp lần phát (C)', @() cmd_toggle('C'));
        U.cb_comb.Tooltip = 'lệnh C: RX2 cộng các lần phát lại của khung văn bản bị hỏng';
        lb = uilabel(c, 'Text', 'dump (gói)');  lb.Layout.Row = 11;  lb.Layout.Column = [1 2];
        U.e_npkt = uispinner(c, 'Value', 16, 'Limits', [1 64], 'Step', 1);  U.e_npkt.Layout.Row = 11;  U.e_npkt.Layout.Column = 3;
        U.b_d  = cbtn(c, 12, [1 2], 'd UART', @() cmd_num('d', U.e_npkt.Value), 'chụp và nhận qua UART (~4,5 s/gói)');
        U.b_D  = cbtn(c, 12, 3, 'D XSCT', @() cmd_num('D', U.e_npkt.Value), 'chụp vào DDR, tải qua JTAG (app rev >= 3.8)');
        lb = uilabel(c, 'Text', 'tag');  lb.Layout.Row = 13;  lb.Layout.Column = 1;
        U.e_tag = uieditfield(c, 'text', 'Value', o.tag);  U.e_tag.Layout.Row = 13;  U.e_tag.Layout.Column = [2 3];
        lb = uilabel(c, 'Text', 'chu kỳ khung ms (0 = tự)');  lb.Layout.Row = 14;  lb.Layout.Column = [1 2];
        U.e_per = uieditfield(c, 'numeric', 'Value', 0, 'Limits', [0 5000]);  U.e_per.Layout.Row = 14;  U.e_per.Layout.Column = 3;
        % luan phien g + dump (khong nam trong U.ctl: phai bam duoc khi dang chay de tat)
        U.alt = uibutton(c, 'state', 'Text', '⟳ Luân phiên g + dump', 'FontWeight', 'bold', ...
                         'ValueChangedFcn', @(b, ~) on_alt(b), 'Tooltip', ...
                         'g đến N khung hoặc T giây -> dừng -> dump -> lặp lại; bấm lần nữa để tắt');
        U.alt.Layout.Row = 15;  U.alt.Layout.Column = [1 3];
        lb = uilabel(c, 'Text', 'N / T (s)', 'FontSize', 11);  lb.Layout.Row = 16;  lb.Layout.Column = 1;
        U.alt_N = uispinner(c, 'Value', 20, 'Limits', [1 1000], 'Step', 5, 'Tooltip', 'dừng g khi đủ N khung');
        U.alt_N.Layout.Row = 16;  U.alt_N.Layout.Column = 2;
        U.alt_T = uispinner(c, 'Value', 15, 'Limits', [1 600], 'Step', 5, 'Tooltip', 'hoặc sau T giây');
        U.alt_T.Layout.Row = 16;  U.alt_T.Layout.Column = 3;
        lb = uilabel(c, 'Text', 'gói / kiểu', 'FontSize', 11);  lb.Layout.Row = 17;  lb.Layout.Column = 1;
        U.alt_np = uispinner(c, 'Value', 4, 'Limits', [1 64], 'Step', 1, 'Tooltip', 'số gói dump mỗi vòng (0,512 s / gói)');
        U.alt_np.Layout.Row = 17;  U.alt_np.Layout.Column = 2;
        U.alt_kind = uidropdown(c, 'Items', {'UART', 'XSCT'}, 'ItemsData', {'d', 'D'}, 'Tooltip', ...
                                'd: nhận qua UART (~4,5 s/gói) | D: chụp vào DDR, tải qua JTAG');
        U.alt_kind.Layout.Row = 17;  U.alt_kind.Layout.Column = 3;
        U.sess = uilabel(c, 'Text', '', 'WordWrap', 'on', 'FontSize', 10, 'FontColor', [0.4 0.4 0.4]);
        U.sess.Layout.Row = [18 20];  U.sess.Layout.Column = [1 3];

        % ---------- tab ----------
        U.tg = uitabgroup(g);  U.tg.Layout.Row = 2;  U.tg.Layout.Column = 2;
        build_tab_frames();  build_tab_tone();  build_tab_dump();  build_tab_play();

        % ---------- cua so UART ----------
        pb = uipanel(g, 'Title', 'UART (dòng mới nhất ở trên cùng; toàn bộ trong uart.log của phiên)');  pb.Layout.Row = 3;  pb.Layout.Column = [1 2];
        b = uigridlayout(pb, [2 4]);  b.RowHeight = {'1x', 24};  b.ColumnWidth = {'1x', 220, 50, 60};
        b.Padding = [2 2 2 2];  b.RowSpacing = 2;
        % dong moi nhat o TREN CUNG: scroll() cua uitextarea / uilistbox khong tin cay o R2024b (o trong,
        % hoac lech vai dong khi vua doi noi dung), nen khong tu cuon
        U.uart = uilistbox(b, 'Items', {}, 'FontName', 'Consolas');
        U.uart.Layout.Row = 1;  U.uart.Layout.Column = [1 4];
        U.cmdinfo = uilabel(b, 'Text', 'Gõ phím bất kỳ (vd h, s, 120 khi có dấu nhắc số):', 'FontColor', [0.4 0.4 0.4]);
        U.cmdinfo.Layout.Row = 2;  U.cmdinfo.Layout.Column = 1;
        U.cmd = uieditfield(b, 'text', 'ValueChangedFcn', @(~, ~) on_free());  U.cmd.Layout.Row = 2;  U.cmd.Layout.Column = 2;
        U.cr = uicheckbox(b, 'Text', '+CR', 'Value', true);  U.cr.Layout.Row = 2;  U.cr.Layout.Column = 3;
        U.send = uibutton(b, 'Text', 'Gửi', 'ButtonPushedFcn', @(~, ~) on_free());  U.send.Layout.Row = 2;  U.send.Layout.Column = 4;
        U.ctl = [U.b_s U.b_n U.b_l U.b_g U.b_minus U.b_plus U.b_rmin U.b_thr U.cb_agc U.cb_fec U.cb_test ...
                 U.cb_nb U.cb_v U.dd_ltf U.dd_ch U.cb_soft U.cb_clamp U.cb_rx2 U.cb_comb U.b_d U.b_D U.preset U.t_start U.k_d U.k_D];
    end

    function build_tab_frames()
        t = uitab(U.tg, 'Title', 'Khung');  U.tabF = t;
        G = uigridlayout(t, [5 2]);  G.RowHeight = {78, '1x', 54, 150, 22};  G.ColumnWidth = {'1x', '1x'};
        G.Padding = [6 6 6 6];  G.RowSpacing = 6;
        tl = uigridlayout(G, [1 7]);  tl.Layout.Row = 1;  tl.Layout.Column = [1 2];  tl.Padding = [0 0 0 0];
        tl.ColumnWidth = {'1.6x', '0.7x', '0.8x', '1x', '1.1x', '1.2x', '0.9x'};
        U.f_ok   = tile(tl, 1, 'Khung đúng / tổng');
        U.f_miss = tile(tl, 2, 'Mất');
        U.f_junk = tile(tl, 3, 'Bắt nhầm');
        U.f_ber  = tile(tl, 4, 'BER kênh');
        U.f_fix  = tile(tl, 5, 'Bit sửa TB / max');
        U.f_cfo  = tile(tl, 6, 'CFO TB ± std');
        U.f_pk   = tile(tl, 7, 'Đỉnh ADC');
        U.axCfo = uiaxes(G);  U.axCfo.Layout.Row = 2;  U.axCfo.Layout.Column = 1;
        title(U.axCfo, 'CFO theo khung');  xlabel(U.axCfo, 'khung');  ylabel(U.axCfo, 'Hz');  grid(U.axCfo, 'on');
        hold(U.axCfo, 'on');
        U.lCfoOk  = plot(U.axCfo, NaN, NaN, '.', 'Color', [0 0.45 0.74], 'MarkerSize', 10);
        U.lCfoBad = plot(U.axCfo, NaN, NaN, 'x', 'Color', [0.85 0.1 0.1], 'MarkerSize', 7);
        U.axFix = uiaxes(G);  U.axFix.Layout.Row = 2;  U.axFix.Layout.Column = 2;
        title(U.axFix, 'Bit kênh đã sửa (FEC) theo khung');  xlabel(U.axFix, 'khung');  grid(U.axFix, 'on');
        hold(U.axFix, 'on');
        U.lFix = stem(U.axFix, NaN, NaN, 'filled', 'MarkerSize', 3, 'Color', [0.47 0.67 0.19]);
        U.lFixBad = plot(U.axFix, NaN, NaN, 'x', 'Color', [0.85 0.1 0.1]);
        U.axStrip = uiaxes(G);  U.axStrip.Layout.Row = 3;  U.axStrip.Layout.Column = [1 2];
        U.axStrip.YTick = [];  U.axStrip.Box = 'on';
        title(U.axStrip, 'Trạng thái khung theo thời gian (xanh OK / đỏ CRC sai / xám mất / cam bắt nhầm)', 'FontWeight', 'normal');
        U.imStrip = image(U.axStrip, zeros(1, 1, 3));  U.axStrip.XLim = [0.5 1.5];  U.axStrip.YLim = [0.5 1.5];
        U.tbl = uitable(G, 'ColumnName', {'giờ', 'seq', 'CRC', 'CFO (Hz)', 'loại', 'bit sửa', 'bytes', 'văn bản'}, ...
                        'ColumnWidth', {70, 45, 45, 70, 85, 90, 50, 'auto'}, 'RowName', {});
        U.tbl.Layout.Row = 4;  U.tbl.Layout.Column = [1 2];
        U.f_cnt = uilabel(G, 'Text', 'Bộ đếm khi dừng g: —', 'FontWeight', 'bold');
        U.f_cnt.Layout.Row = 5;  U.f_cnt.Layout.Column = [1 2];
    end

    function build_tab_tone()
        t = uitab(U.tg, 'Title', 'Tone');  U.tabT = t;
        G = uigridlayout(t, [5 2]);  G.RowHeight = {30, 78, '1x', '1x', '1x'};  G.ColumnWidth = {'1x', 330};
        G.Padding = [6 6 6 6];  G.RowSpacing = 6;
        bb = uigridlayout(G, [1 4]);  bb.Layout.Row = 1;  bb.Layout.Column = [1 2];  bb.Padding = [0 0 0 0];
        bb.ColumnWidth = {150, 150, '1x', 10};
        U.t_start = uibutton(bb, 'Text', '▶ bắt đầu m', 'ButtonPushedFcn', @(~, ~) cmd_simple('m'));
        U.t_stop  = uibutton(bb, 'Text', '■ dừng', 'FontColor', [0.8 0 0], 'ButtonPushedFcn', @(~, ~) on_stop());
        U.t_warn = uilabel(bb, 'Text', '', 'FontWeight', 'bold');
        tl = uigridlayout(G, [1 5]);  tl.Layout.Row = 2;  tl.Layout.Column = [1 2];  tl.Padding = [0 0 0 0];
        U.t_now = tile(tl, 1, 'Mức hiện tại');  U.t_mean = tile(tl, 2, 'Mức TB');
        U.t_cfo = tile(tl, 3, 'CFO TB');  U.t_cstd = tile(tl, 4, 'CFO độ lệch chuẩn');  U.t_coh = tile(tl, 5, 'coh');
        U.axLv = uiaxes(G);  U.axLv.Layout.Row = 3;  U.axLv.Layout.Column = 1;
        ylabel(U.axLv, 'dBFS');  grid(U.axLv, 'on');  title(U.axLv, 'Mức tone');
        U.lLv = plot(U.axLv, NaN, NaN, '.-');
        U.axDf = uiaxes(G);  U.axDf.Layout.Row = 4;  U.axDf.Layout.Column = 1;
        ylabel(U.axDf, 'Hz');  grid(U.axDf, 'on');  title(U.axDf, 'Lệch tần so với 33 kHz');
        U.lDf = plot(U.axDf, NaN, NaN, '.-', 'Color', [0.85 0.33 0.1]);
        U.axCoh = uiaxes(G);  U.axCoh.Layout.Row = 5;  U.axCoh.Layout.Column = 1;
        ylabel(U.axCoh, 'coh');  xlabel(U.axCoh, 'thời gian (s)');  grid(U.axCoh, 'on');  U.axCoh.YLim = [0 1.05];
        U.lCoh = plot(U.axCoh, NaN, NaN, '.-', 'Color', [0.47 0.67 0.19]);
        U.t_l = uitextarea(G, 'Editable', 'off', 'Value', {'Lệnh l (mức tone):', '—'}, 'FontName', 'Consolas');
        U.t_l.Layout.Row = [3 5];  U.t_l.Layout.Column = 2;
    end

    function build_tab_dump()
        t = uitab(U.tg, 'Title', 'Dump/Kênh');  U.tabD = t;
        G = uigridlayout(t, [5 4]);  G.RowHeight = {30, 78, '1x', '1x', '0.8x'};  G.ColumnWidth = {240, '1x', '1x', '1x'};
        G.Padding = [6 6 6 6];  G.RowSpacing = 6;
        bb = uigridlayout(G, [1 5]);  bb.Layout.Row = 1;  bb.Layout.Column = [1 4];  bb.Padding = [0 0 0 0];
        bb.ColumnWidth = {110, 110, 260, '1x', 10};
        U.k_d = uibutton(bb, 'Text', 'd (UART)', 'ButtonPushedFcn', @(~, ~) cmd_num('d', U.e_npkt.Value));
        U.k_D = uibutton(bb, 'Text', 'D + XSCT', 'ButtonPushedFcn', @(~, ~) cmd_num('D', U.e_npkt.Value));
        U.gauge = uigauge(bb, 'linear', 'Limits', [0 100], 'Value', 0);
        U.d_info = uilabel(bb, 'Text', '', 'FontWeight', 'bold');
        tl = uigridlayout(G, [1 6]);  tl.Layout.Row = 2;  tl.Layout.Column = [2 4];  tl.Padding = [0 0 0 0];
        U.d_snr = tile(tl, 1, 'SNR');  U.d_tau = tile(tl, 2, 'τ_rms');  U.d_ex = tile(tl, 3, 'excess20 (CP 4 ms)');
        U.d_cfo = tile(tl, 4, 'CFO');  U.d_crc = tile(tl, 5, 'Khung CRC đúng');  U.d_ch = tile(tl, 6, 'Chirp');
        U.d_list = uilistbox(G, 'Items', {}, 'ValueChangedFcn', @(s, ~) on_dump_sel(s));
        U.d_list.Layout.Row = [2 5];  U.d_list.Layout.Column = 1;
        ttl = {'|bb| theo thời gian', 'Phổ bảng gốc', '|H| theo tần số', 'PDP (dB)', 'Chòm sao', 'SNR theo sóng mang'};
        pos = [3 2; 3 3; 3 4; 4 2; 4 3; 4 4];
        for k = 1:6
            a = uiaxes(G);  a.Layout.Row = pos(k, 1);  a.Layout.Column = pos(k, 2);
            title(a, ttl{k});  grid(a, 'on');  U.axD(k) = a;
        end
        % theo vong (luan phien g + dump / cong don khi phat lai)
        U.axR1 = uiaxes(G);  U.axR1.Layout.Row = 5;  U.axR1.Layout.Column = [2 3];
        title(U.axR1, 'SNR theo vòng (dump)');  xlabel(U.axR1, 'thời gian (s)');  ylabel(U.axR1, 'dB');  grid(U.axR1, 'on');
        hold(U.axR1, 'on');  U.lR_snr = plot(U.axR1, NaN, NaN, 'o-', 'Color', [0 0.45 0.74], 'MarkerFaceColor', [0 0.45 0.74]);
        U.axR2 = uiaxes(G);  U.axR2.Layout.Row = 5;  U.axR2.Layout.Column = 4;
        title(U.axR2, 'CFO theo vòng');  xlabel(U.axR2, 'thời gian (s)');  ylabel(U.axR2, 'Hz');  grid(U.axR2, 'on');
        hold(U.axR2, 'on');
        U.lR_cfod = plot(U.axR2, NaN, NaN, 'o-', 'Color', [0.85 0.33 0.1], 'MarkerFaceColor', [0.85 0.33 0.1]);
        U.lR_cfog = plot(U.axR2, NaN, NaN, 'x', 'Color', [0.3 0.3 0.3], 'MarkerSize', 8);
        legend(U.axR2, {'dump', 'khung g (TB)'}, 'Location', 'best', 'FontSize', 8);
    end

    function build_tab_play()
        t = uitab(U.tg, 'Title', 'Phát');  U.tabP = t;
        G = uigridlayout(t, [12 4]);  G.RowHeight = repmat({26}, 1, 12);  G.ColumnWidth = {150, 260, 150, '1x'};
        G.Padding = [10 10 10 10];
        r = 0;
        r = r + 1;  plabel(G, r, 'Thiết bị');
        devs = {'(không có)'};
        try, info = audiodevinfo;  devs = {info.output.Name}; catch, end
        U.p_dev = uidropdown(G, 'Items', devs);  U.p_dev.Layout.Row = r;  U.p_dev.Layout.Column = [2 3];
        k = find(~cellfun(@isempty, regexpi(devs, 'scarlett|focusrite')), 1);  if ~isempty(k), U.p_dev.Value = devs{k}; end
        r = r + 1;  plabel(G, r, 'Driver');
        U.p_drv = uilabel(G, 'Text', 'audioplayer (âm thanh Windows: WASAPI/DirectSound, không ASIO), 96 kHz 24 bit');
        U.p_drv.Layout.Row = r;  U.p_drv.Layout.Column = [2 4];
        r = r + 1;  plabel(G, r, 'Chế độ');
        U.p_mode = uidropdown(G, 'Items', {'tone', 'probe', 'test', 'text'});  U.p_mode.Layout.Row = r;  U.p_mode.Layout.Column = 2;
        r = r + 1;  plabel(G, r, 'Tần số tone (Hz)');
        U.p_f = uieditfield(G, 'numeric', 'Value', 33000, 'Limits', [100 47000], 'ValueDisplayFormat', '%.1f');  U.p_f.Layout.Row = r;  U.p_f.Layout.Column = 2;
        r = r + 1;  plabel(G, r, 'Biên độ (0..1)');
        U.p_amp = uieditfield(G, 'numeric', 'Value', 0.5, 'Limits', [0.001 1]);  U.p_amp.Layout.Row = r;  U.p_amp.Layout.Column = 2;
        r = r + 1;  plabel(G, r, 'OutMode');
        U.p_out = uidropdown(G, 'Items', {'left', 'right', 'same', 'bridge'});  U.p_out.Layout.Row = r;  U.p_out.Layout.Column = 2;
        lb = uilabel(G, 'Text', 'left = Output 1 | same: L = R | bridge: L = +x, R = −x (+6 dB, đầu dò giữa hai dây nóng)');
        lb.Layout.Row = r;  lb.Layout.Column = [3 4];
        r = r + 1;  plabel(G, r, 'Khung thử: số khung');
        U.p_nfr = uieditfield(G, 'numeric', 'Value', 50, 'Limits', [1 256]);  U.p_nfr.Layout.Row = r;  U.p_nfr.Layout.Column = 2;
        U.p_fec = uidropdown(G, 'Items', {'không mã', 'FEC', 'REP2'}, 'ItemsData', [0 1 2], 'Value', 1, ...
                             'Tooltip', 'loại khung (REP2: board rev 3.9, lệnh e -> FEC REP2)');
        U.p_fec.Layout.Row = r;  U.p_fec.Layout.Column = 3;
        r = r + 1;  plabel(G, r, 'Khoảng nghỉ (ms) / cắt đỉnh');
        U.p_gap = uieditfield(G, 'numeric', 'Value', 50, 'Limits', [0 2000]);  U.p_gap.Layout.Row = r;  U.p_gap.Layout.Column = 2;
        U.p_clip = uieditfield(G, 'numeric', 'Value', Inf);  U.p_clip.Layout.Row = r;  U.p_clip.Layout.Column = 3;
        r = r + 1;  plabel(G, r, 'Văn bản');
        U.p_txt = uieditfield(G, 'text', 'Value', 'Hello ZCU104! OFDM thuy am 33 kHz.');  U.p_txt.Layout.Row = r;  U.p_txt.Layout.Column = [2 4];
        r = r + 1;
        U.p_loop = uicheckbox(G, 'Text', 'Lặp lại (tone/probe luôn lặp)', 'Value', true);  U.p_loop.Layout.Row = r;  U.p_loop.Layout.Column = 2;
        r = r + 1;
        U.p_play = uibutton(G, 'Text', '▶ Phát', 'ButtonPushedFcn', @(~, ~) on_play());  U.p_play.Layout.Row = r;  U.p_play.Layout.Column = 1;
        U.p_stop = uibutton(G, 'Text', '■ Dừng', 'ButtonPushedFcn', @(~, ~) on_play_stop());  U.p_stop.Layout.Row = r;  U.p_stop.Layout.Column = 2;
        r = r + 1;
        U.p_st = uilabel(G, 'Text', 'Không phát', 'FontWeight', 'bold');  U.p_st.Layout.Row = r;  U.p_st.Layout.Column = [1 4];
    end

    function lb = stlabel(p, r, cidx)
        lb = uilabel(p, 'Text', '—', 'HorizontalAlignment', 'center', 'BackgroundColor', [0.94 0.94 0.94]);
        lb.Layout.Row = r;  lb.Layout.Column = cidx;
    end
    function b = cbtn(p, r, cidx, txt, fn, tip)
        b = uibutton(p, 'Text', txt, 'ButtonPushedFcn', @(~, ~) fn(), 'Tooltip', tip);
        b.Layout.Row = r;  b.Layout.Column = cidx;
    end
    function cb = ccb(p, r, cidx, txt, fn)
        cb = uicheckbox(p, 'Text', txt, 'ValueChangedFcn', @(~, ~) fn());
        cb.Layout.Row = r;  cb.Layout.Column = cidx;
    end
    function lbv = tile(p, cidx, ttl)
        pn = uipanel(p, 'BackgroundColor', [0.97 0.97 0.97]);  pn.Layout.Row = 1;  pn.Layout.Column = cidx;
        gg = uigridlayout(pn, [2 1]);  gg.RowHeight = {16, '1x'};  gg.Padding = [4 2 4 2];  gg.RowSpacing = 0;
        uilabel(gg, 'Text', ttl, 'FontSize', 11, 'FontColor', [0.35 0.35 0.35]);
        lbv = uilabel(gg, 'Text', '—', 'FontSize', 22, 'FontWeight', 'bold');
    end
    function plabel(p, r, txt)
        lb = uilabel(p, 'Text', txt);  lb.Layout.Row = r;  lb.Layout.Column = 1;
    end

%% ======================================================================
%%                     PHIEN, KET NOI, GUI LENH
%% ======================================================================
    function start_session()
        tg = regexprep(U.e_tag.Value, '[^\w\-]', '_');
        sessdir = fullfile(o.datadir, sprintf('gui_%s', datestr(now, 'yyyymmdd_HHMMSS')));
        if ~isempty(tg), sessdir = [sessdir '_' tg]; end
        if ~exist(sessdir, 'dir'), mkdir(sessdir); end
        if REPLAY, runs_dir = sessdir; end          % phat lai: khong ghi vao runs.csv chung
        fid_uart = fopen(fullfile(sessdir, 'uart.log'), 'a');        % byte tho (UTF-8 cua board giu nguyen)
        U.sess.Text = sprintf('Phiên: %s\nruns.csv: %s', sessdir, fullfile(runs_dir, 'runs.csv'));
    end

    function on_connect()
        if REPLAY, ulog('[GUI] chế độ phát lại: không kết nối board'); return; end
        if ~isempty(sp)
            if strcmp(busy, 'g') || strcmp(busy, 'm'), raw_send('x'); end
            try, delete(sp); catch, end
            sp = [];  U.conn.Text = 'Kết nối';  U.lamp.Color = [0.6 0.6 0.6];  U.lampLbl.Text = 'đã ngắt';
            return;
        end
        port = U.port.Value;
        try
            sp = serialport(port, 115200);
        catch err
            sp = [];
            uialert(U.fig, sprintf('Không mở được %s:\n%s\n\nĐóng Tera Term (hoặc chương trình khác đang giữ cổng) rồi thử lại.', ...
                                   port, err.message), 'Cổng COM bận');
            return;
        end
        try, flush(sp); catch, end
        rxbuf = '';  rxpend = uint8([]);  idle = true;  q = {};  pend_val = [];  busy = '';
        U.conn.Text = 'Ngắt';  U.lamp.Color = [0 0.75 0];  U.lampLbl.Text = sprintf('đã kết nối %s', port);
        revst = app_rev_detect();  S.rev = '';  set_preset();
        enqueue('h');  enqueue('s');                 % h: bang help -> suy rev (xem case 'help'), s: trang thai
    end

    function enqueue(keys, val)
        if nargin < 2, val = []; end
        q{end + 1} = struct('keys', keys, 'val', val);
    end

    function ok = can_send()
        ok = true;
        if REPLAY
            ok = false;  ulog('[GUI] phát lại: lệnh không được gửi');
        elseif isempty(sp)
            ok = false;  uialert(U.fig, 'Chưa kết nối board.', 'UART');
        end
    end

    function raw_send(txt)
        if REPLAY || isempty(sp), return; end
        try
            write(sp, uint8(txt), 'uint8');
        catch err
            ulog(['[GUI] lỗi gửi: ' err.message]);
        end
    end

    function cmd_simple(k)
        if ~can_send(), return; end
        enqueue(k);
        if k == 'g', set_busy('g'); end
        if k == 'm', set_busy('m'); end
        if k == 'n', enqueue('s'); end
    end
    function cmd_cfg(k)
        if ~can_send(), return; end
        enqueue(k);  enqueue('s');
    end
    function cmd_toggle(k)
        refresh_status();                            % hop chon phan anh trang thai that: doi khi s tra loi
        if ~can_send(), return; end
        enqueue(k);  enqueue('s');
    end
    function cmd_num(k, val)
        if ~can_send(), return; end
        enqueue(k, round(val));
        if k == 'd' || k == 'D', set_busy('d'); else, enqueue('s'); end
    end
    function cmd_fec(s)
        % rev 3.9: 'e' quay vong 0 -> 1 -> 2 -> 0; app cu (rev <= 3.8) chi 0 <-> 1
        want = s.Value;  refresh_status();
        if ~can_send(), return; end
        if isnan(S.fec), enqueue('s'); ulog('[GUI] chưa biết fec của board: đã gửi s, chọn lại'); return; end
        for k = 1:mod(want - S.fec, 3), enqueue('e'); end
        enqueue('s');
    end
    function cmd_ltf(s)
        want = str2double(s.Value);  refresh_status();
        if ~can_send(), return; end
        enqueue('f', want);  enqueue('s');
    end
    function cmd_ch(s)
        want = s.Value;  refresh_status();
        if ~can_send(), return; end
        if ~strcmp(want, S.ch), enqueue('c');  enqueue('s'); end
    end
    function on_stop()
        if REPLAY, ulog('[GUI] phát lại: không gửi'); return; end
        if strcmp(busy, 'g') || strcmp(busy, 'm') || isempty(busy)
            raw_send('x');                           % phim bat ky dung g / m
        end
    end
    function on_free()
        txt = U.cmd.Value;
        if U.cr.Value, txt = [txt char(13)]; end
        if REPLAY, ulog('[GUI] phát lại: không gửi'); return; end
        if isempty(sp), return; end
        raw_send(txt);  idle = false;  t_idle = tic;  U.cmd.Value = '';
    end

    function set_preset()                            % rev app vua doi: preset 4.1+ khac ban cu
        PRESET = gui_preset_for(S.rev);
        U.preset.Tooltip = preset_tip();
    end

    function s = preset_tip()
        s = sprintf(['gain %d, rmin %d, AGC tắt, test bật, ltf %d, kênh %s (theo rev app). ' ...
                     'KHÔNG đổi loại khung (dropdown FEC giữ nguyên). Luôn kiểm g im lặng tại chỗ.'], ...
                    PRESET.gain, PRESET.rmin, PRESET.ltf, PRESET.ch);
    end

    function on_preset()
        % logic cua set_fixed_level / board_ensure, nhung qua hang doi (khong chan):
        % AGC tat -> gain bang +/- -> test/ltf/kenh -> rmin sau cung ('+'/'-' doi rmin) -> s (gui_preset_keys.m).
        % Loai khung (fec) KHONG doi: do dropdown FEC quyet dinh.
        if ~can_send(), return; end
        if isnan(S.gain), enqueue('s'); ulog('[GUI] chưa có trạng thái: đã gửi s, bấm lại Preset bể'); return; end
        K = gui_preset_keys(S, PRESET);
        for k = 1:size(K, 1)
            if isempty(K{k, 2}), enqueue(K{k, 1}); else, enqueue(K{k, 1}, K{k, 2}); end
        end
        U.note.Text = 'Preset bể đang gửi...';
    end

    function dispatch()
        % gui lenh ke tiep khi app dang o dau nhac "> "
        if REPLAY || isempty(sp) || isempty(q), return; end
        if ~idle
            if isempty(busy) && toc(t_idle) > 6, idle = true; end     % mat dau nhac: hoi phuc
            if ~idle, return; end
        end
        it = q{1};  q(1) = [];
        raw_send(it.keys);  idle = false;  t_idle = tic;
        pend_val = it.val;
    end

%% ======================================================================
%%                          TIMER: DOC UART / PHAT LAI
%% ======================================================================
    function tick()
        try
            if REPLAY
                replay_step();
            elseif ~isempty(sp)
                n = sp.NumBytesAvailable;
                if n > 0
                    b = read(sp, n, 'uint8');  t_rx = tic;
                    b = uint8(b(:).');
                    if fid_uart > 0, fwrite(fid_uart, b, 'uint8'); end       % uart.log: dung byte board gui
                    % giai ma UTF-8; ky tu nhieu byte bi cat giua hai lan doc -> giu phan do dang cho lan sau
                    [d, rxpend] = utf8_split([rxpend b]);
                    if ~isempty(d), on_bytes(d); end
                end
                dispatch();
                if strcmp(busy, 'd') && toc(t_rx) > 20 && dmp.active == false && isempty(xs)
                    set_busy('');                    % lenh d khong co phan hoi
                    if alt.on && strcmp(alt.phase, 'dump'), alt_dump_done(''); end
                end
            end
            if ~isempty(xs), poll_xsct(); end
            if alt.on, alt_step(); end
            if ~isempty(ana_q) && ~dmp.active && ana_ready(), f = ana_q{1};  ana_q(1) = [];  analyze_dump(f);  ana_t = tic; end
            if toc(last_draw) > 0.25, redraw(); last_draw = tic; end
        catch err
            ulog(sprintf('[GUI] lỗi: %s (%s:%d)', err.message, err.stack(1).name, err.stack(1).line));
        end
    end

    function on_bytes(d)
        rxbuf = [rxbuf d];
        k = find(rxbuf == char(10));
        if ~isempty(k)
            L = regexp(rxbuf(1:k(end)), '\n', 'split');
            rxbuf = rxbuf(k(end) + 1:end);
            L = strrep(L(1:end - 1), char(13), '');
            for i = 1:numel(L), process_line(L{i}); end
        end
        if numel(rxbuf) >= 2 && strcmp(rxbuf(end - 1:end), '> ')
            idle = true;  t_idle = tic;
            if strcmp(busy, 'd') && ~dmp.active && isempty(xs), set_busy(''); end
            if run.active || run.pending, finalize_run(); end         % ve menu = g da dung
            if tone.active, end_tone(); end
        elseif ~isempty(regexp(rxbuf, '\[-?\d+\]: $', 'once')) && ~isempty(pend_val)
            raw_send(sprintf('%d\r', pend_val));  pend_val = [];      % lenh can nhap so
        end
    end

    function load_replay(f)
        fid = fopen(f, 'r');  b = fread(fid, Inf, 'uint8=>uint8').';  fclose(fid);
        txt = native2unicode(b, 'UTF-8');
        L = regexp(txt, '\r?\n', 'split');
        L = strrep(L, char(13), '');
        if ~isempty(L) && isempty(L{end}), L(end) = []; end
        nfix = 0;
        for i = 1:numel(L)
            [L{i}, fx] = fix_double_utf8(L{i});  nfix = nfix + fx;
        end
        if nfix, ulog(sprintf('[GUI] %d dòng bị mã hóa UTF-8 hai lần (log của GUI cũ) -> đã sửa khi đọc', nfix)); end
        % thoi diem (s, theo log) cua tung dong: khung theo t_ms, M moi 0,512 s, mau dump theo UART 115200
        n = numel(L);  tt = zeros(1, n);  t = 0;  base = 0;  inraw = false;
        for i = 1:n
            ln = L{i};
            if inraw
                if strncmp(ln, 'RAW_END', 7), inraw = false; t = t + 0.01; else, t = t + numel(ln) / 11520; end
            elseif (strncmp(ln, 'F,', 2) || strncmp(ln, 'X,', 2)) && numel(ln) > 2 && ln(3) >= '0' && ln(3) <= '9'
                x = sscanf(ln(3:end), '%f', 1);  t = max(t + 0.001, base + x / 1000);
            elseif strncmp(ln, '[OK ]', 5) || strncmp(ln, '[BAD]', 5)
                x = regexp(ln, 't\s+(\d+) ms', 'tokens', 'once');
                if ~isempty(x), t = max(t + 0.001, base + str2double(x{1}) / 1000); end
            elseif strncmp(ln, 'Receiving', 9)
                t = t + 0.05;  base = t;
            elseif strncmp(ln, 'M,', 2)
                t = t + 0.512;
            elseif strncmp(ln, 'RAW_BEGIN', 9)
                inraw = true;  t = t + 0.1;
            elseif numel(ln) <= 3
                t = t + 0.3;                         % echo lenh / dau nhac
            else
                t = t + 0.02;
            end
            tt(i) = t;
        end
        rp.lines = L;  rp.t = tt;  rp.pos = 1;  rp.vt = 0;  rp.tic = tic;  rp.done = false;
        ulog(sprintf('[GUI] phát lại %s: %d dòng, %.0f s theo log, tốc độ x%g', f, n, t, o.speed));
    end

    function replay_step()
        if rp.done, return; end
        if isinf(o.speed), rp.vt = Inf; else, rp.vt = rp.vt + toc(rp.tic) * o.speed; end
        rp.tic = tic;
        n = numel(rp.lines);  cnt = 0;  tq = tic;
        while rp.pos <= n && rp.t(rp.pos) <= rp.vt && cnt < 20000 && toc(tq) < 0.2
            process_line(rp.lines{rp.pos});  rp.pos = rp.pos + 1;  cnt = cnt + 1;
        end
        if rp.pos > n
            rp.done = true;  finalize_run();
            ulog('[GUI] phát lại xong');
            U.lampLbl.Text = ['PHÁT LẠI XONG: ' o.replay];
        end
    end

%% ======================================================================
%%                       XU LY TUNG DONG CUA APP
%% ======================================================================
    function process_line(ln)
        % chay that: uart.log da ghi byte tho trong tick(); phat lai: chep dong (UTF-8) cua log goc
        if REPLAY && fid_uart > 0, fwrite(fid_uart, [unicode2native(ln, 'UTF-8') uint8(10)], 'uint8'); end
        if dmp.active                                % mau dump: khong dua vao cua so UART (van ghi uart.log)
            if strncmp(ln, 'RAW_END', 7)
                ulog(ln);  end_dump();
            else
                x = sscanf(ln, '%d,%d');
                if numel(x) == 2
                    dmp.k = dmp.k + 1;
                    if dmp.k <= size(dmp.x, 1), dmp.x(dmp.k, :) = int16(x.'); end
                    if mod(dmp.k, 512) == 0, U.gauge.Value = 100 * dmp.k / max(dmp.n, 1); end
                end
            end
            return;
        end
        ulog(ln);
        [k, v] = app_parse_line(ln);
        % rev: banner "app rev x.y" neu co; khong thi dau hieu REP2 (help / fec 2 / FEC REP2) -> 3.9; khong thi bang help
        revst = app_rev_detect(revst, ln);
        if ~strcmp(S.rev, revst.rev), S.rev = revst.rev;  dirty.status = true;  set_preset(); end
        if run.pending && ~any(strcmp(k, {'test', 'fec', 'level', 'rx2_stop', 'empty', 'msg', 'msg_rep'}))
            finalize_run();
        end
        switch k
            case 'echo'
                switch v.cmd
                    case {'d', 'D'}, set_busy('d');  dmp.kind = v.cmd;  U.gauge.Value = 0;
                        U.d_info.Text = sprintf('lệnh %s: đang chụp...', v.cmd);
                end
            case 'recv',     start_run(v);
            case 'fec_on',   run.fec = 1;  if isfield(v, 'mode'), run.fec = v.mode; end
            case 'soft_on',  run.soft = 1;  S.soft = 1;  S.clamp = v.clamp;  dirty.status = true;
            case 'pl_nosoft', S.pl = 4;  S.soft = 0;  dirty.status = true;
                U.note.Text = 'bitstream không có ngõ ra mềm (rev 4): chỉ quyết định cứng';
            case 'frame',    add_frame(v);
            case 'xrow',     add_xrow(v.row);                        % rev 4.1: khung RX2, che do test
            case 'rx2_stop', run.rx2s = v;
            case 'rx2_note'
                if strcmp(v.what, 'off'), U.note.Text = sprintf('RX2 không chạy trong lần g này: cần ltf 0 (đang %g)', v.val);
                elseif strcmp(v.what, 'stopped'), U.note.Text = 'RX2 dừng: không nhận được mẫu thô'; end
            case 'msg'
                run.msgs{end + 1} = v.text;
                if ~isempty(run.rows), run.text{end} = v.text; end
                dirty.frames = true;
            case 'stopped',  run.stop = v;  run.pending = true;  dirty.frames = true;
            case 'test',     run.test = v;
            case 'fec',      run.fecs = v;
            case 'level'
                run.level = v;  run.pk_dbfs = 20 * log10(max(v.pk_last, 1) / v.fs) - 6.02 * v.gain;
                S.gain = v.gain;  S.rmin = v.rmin;  S.agc = double(v.auto);  dirty.status = true;  dirty.frames = true;
                % rms OFDM = dinh / crest; chi tin khi lan g nay co khung CRC dung (khong thi dinh co the la nhieu)
                if v.crest > 0 && any(run.src == 0 & run.rows(:, 3) == 1)
                    [~, ~, Rs] = rmin_rule(1, 'level', [v.pk_last v.crest]);
                    set_sig(Rs, v.gain, sprintf('level sau g #%d: đỉnh %.0f LSB / crest %.1f', run.id, v.pk_last, v.crest));
                end
            case 'clip'
                run.clip = run.clip + 1;  U.note.Text = sprintf('BÃO HÒA: đỉnh %.0f / %.0f', v.pk, v.limit);
            case 'agc'
                S.gain = v.g1;  run.pk_dbfs = 20 * log10(max(v.pk, 1) / v.fs) - 6.02 * v.g0;  dirty.status = true;
            case 'rmin_chg', S.rmin = v.r1;  dirty.status = true;
            case 'status1',  S.sync = v.sync;  S.demap = v.demap;  S.drops = v.drops;  S.cfo = v.cfo;  dirty.status = true;
            case 'status'
                f = fieldnames(v);
                for i = 1:numel(f), S.(f{i}) = v.(f{i}); end
                dirty.status = true;
                if strcmp(U.note.Text, 'Preset bể đang gửi...'), check_preset(); end
            case 'gain_cmd', S.gain = v.gain;  S.rmin = v.rmin;  dirty.status = true;
            case 'set',      S.(v.field) = v.value;  dirty.status = true;
                if strcmp(v.field, 'pl'), S.soft = 0;  U.note.Text = 'soft: PL không hỗ trợ (cần bitstream rev 5)'; end
            case 'noise'
                S.rmin = v.rmin;  S.agc = 0;  dirty.status = true;
                U.note.Text = sprintf('nhiễu %.1f LSB rms -> app đặt rmin = %d', v.rms, v.rmin);
                if ~REPLAY && ~isempty(sp), ask_rmin(v); end
            case 'tone'
                [~, ~, Rs] = rmin_rule(1, 'tone', v.bb);
                set_sig(Rs, S.gain, sprintf('lệnh l: tone |bb| %.0f LSB − 8 dB', v.bb));
                U.t_l.Value = {'Lệnh l (mức tone):', sprintf('|bb| %.0f LSB (đỉnh %.0f)', v.bb, v.peak), ...
                               sprintf('ADC ~ %.1f dBFS', v.dbfs), sprintf('lệch %+.2f Hz (%+.0f ppm)', v.df, v.ppm)};
            case 'tone_hint'
                U.t_l.Value = [U.t_l.Value(:); {['-> ' v.state]}];
                col = struct('too_hot', [0.85 0 0], 'weak', [0.85 0.5 0], 'ok', [0 0.55 0]);
                U.t_l.FontColor = col.(strrep(v.state, ' ', '_'));
            case 'mon_start', start_tone();
            case 'M',         add_tone(v.row);
            case 'mon_stop',  end_tone();
            case 'rawbegin',  start_dump(v.n);
            case 'rawmem',    on_rawmem(v);
        end
    end

    function set_sig(Rs, g, src)
        if ~isfinite(Rs) || Rs <= 0, return; end
        sig = struct('Rs', Rs, 'g', g, 'src', sprintf('%s, %s', src, datestr(now, 'HH:MM:SS')));
    end

    function ask_rmin(v)
        % sau lenh n: rmin = sqrt(R_noise x R_signal) neu da co muc tin hieu (tone l / m, level sau g),
        % khong thi 8 x R_noise (app vua tu dat). R_signal quy ve gain hien tai: R ~ |bb|^2, |bb| x 2 moi buoc gain.
        g = S.gain;  Rs = NaN;
        if isfinite(sig.Rs)
            Rs = sig.Rs;
            if isfinite(g) && isfinite(sig.g), Rs = Rs * 4^(g - sig.g); end
        end
        r8 = v.rmin;                                 % = 8 x R_noise (app, da bao hoa)
        [rs, how] = rmin_rule(v.Rn, 'Rs', Rs);
        if ~isfinite(Rs), rs = r8; end
        msg = sprintf('Lệnh n: nhiễu %.1f LSB rms, R_noise %.0f.\n\n', v.rms, v.Rn);
        msg = [msg sprintf('• 8 x R_noise = %d (app vừa đặt).\n', r8)];
        if isfinite(Rs)
            msg = [msg sprintf(['• √(R_noise x R_signal) = %d, R_signal %.0f (= 128 x rms² OFDM)\n' ...
                                '   nguồn: %s%s.\n\nĐặt rmin bằng giá trị nào?'], ...
                               rs, Rs, sig.src, repmat(sprintf(', quy từ gain %g về %g', sig.g, g), 1, sig.g ~= g))];
            opts = {sprintf('Đặt %d (√)', rs), sprintf('Giữ %d (8x)', r8), sprintf('Preset %d', PRESET.rmin)};
            vals = [rs NaN PRESET.rmin];
        else
            msg = [msg sprintf(['• √(R_noise x R_signal): chưa có mức tín hiệu (chạy l hoặc m khi đang phát tone, ' ...
                                'hoặc g có khung đúng rồi n lại).\n\nĐặt rmin bằng giá trị nào?'])];
            opts = {sprintf('Giữ %d (8x)', r8), sprintf('Preset %d', PRESET.rmin)};
            vals = [NaN PRESET.rmin];
        end
        ulog(sprintf('[GUI] rmin sau n: 8x = %d; %s -> %d', r8, how, rs));
        if ~isempty(o.rmin_answer)
            pick(min(o.rmin_answer, numel(vals)));
        else
            uiconfirm(U.fig, msg, 'rmin sau lệnh n', 'Options', opts, 'DefaultOption', 1, ...
                      'CancelOption', find(isnan(vals), 1), 'CloseFcn', @(~, e) pick(e.SelectedOptionIndex));
        end
        function pick(k)
            if ~isnan(vals(k)), enqueue('r', vals(k));  enqueue('s'); end
        end
    end

    function check_preset()
        ok = S.gain == PRESET.gain && S.rmin == PRESET.rmin && S.agc == PRESET.agc && ...
             S.test == PRESET.test && S.ltf == PRESET.ltf && strcmp(S.ch, PRESET.ch);
        if isempty(q)
            if ok, U.note.Text = 'Preset bể: OK';  else, U.note.Text = 'Preset bể: CHƯA ĐẠT (xem trạng thái)'; end
        end
    end

%% ---------------- lenh g ----------------
    function r = new_run()
        % src: 0 = khung PL, 1 = khung van ban do RX2 giai, 2 = dong X (RX2, che do test)
        r = struct('rows', zeros(0, 7), 'src', zeros(0, 1), 'rx2s', [], 'fixed', zeros(0, 1), 'erased', zeros(0, 1), 'ftype', {{}}, ...
                   'text', {{}}, 'clock', {{}}, 'msgs', {{}}, ...
                   'fec', NaN, 'soft', NaN, 'test', [], 'fecs', [], 'stop', [], 'level', [], 'pk_dbfs', NaN, 'clip', 0, ...
                   'pending', false, 'active', false, 'st', [], 'id', 0, 'file', '');
    end

    function start_run(v)
        finalize_run();
        if acc.on && ~alt.on && ~REPLAY, acc = new_acc(); end     % g bam tay sau khi tat luan phien: ve rieng
        nrun = nrun + 1;
        run = new_run();  run.active = true;  run.id = nrun;  run.fec = S.fec;
        run.st = struct('gain_shift', v.gain, 'rmin', v.rmin, 'test', v.test);
        if isnan(run.st.gain_shift), run.st.gain_shift = S.gain; end     % dong Receiving thieu -> lay tu s
        if isnan(run.st.rmin), run.st.rmin = S.rmin; end
        S.gain = v.gain;  S.rmin = v.rmin;  S.test = v.test;  dirty.status = true;
        set_busy('g');
        if fid_fr < 0
            fid_fr = fopen(fullfile(sessdir, 'frames.csv'), 'a', 'n', 'UTF-8');
            fprintf(fid_fr, 'time,run,t_ms,seq,crc_ok,cfo_hz,bit_err,bytes,raw_err,fixed,erased,ftype,text\n');
        end
        U.f_cnt.Text = sprintf('g #%d đang chạy (rmin %d, gain_shift %d%s)', nrun, v.rmin, v.gain, repmat(', TEST', 1, v.test == 1));
        U.f_cnt.FontColor = [0 0 0];
        goto_tab(U.tabF);
        dirty.frames = true;
        if alt.on && strcmp(alt.phase, 'g_wait')
            alt.phase = 'g';  alt.k = alt.k + 1;  alt.t_g = tic;  alt.t_ph = tic;
        end
    end

    function add_xrow(x)
        % dong X: [t_ms seq ok cfo bit_err M chan_err snr_db type how ncomb ms] -> mot dong bang (khung hong: -1 -> NaN)
        x([5 7]) = x([5 7]) ./ (x([5 7]) >= 0);
        x(~isfinite(x)) = NaN;
        nm = {'FEC', 'REP2'};  ft = '';  if any(x(9) == [1 2]), ft = nm{x(9)}; end
        add_frame(struct('row', [x(1:5), 0, x(7)], 'fixed', x(7), 'erased', NaN, 'ftype', ft, 'soft', false, 'path', '', ...
                         'text', sprintf('M %.2f, SNR %.1f dB', x(6), x(8)), 'rx2', true, 'ncomb', x(11)), 2);
    end

    function add_frame(v, src)
        if nargin < 2, src = double(v.rx2); end
        if ~run.active, start_run(struct('gain', S.gain, 'rmin', S.rmin, 'test', double(v.row(5) == v.row(5)))); end
        fx = v.fixed;
        if isnan(fx) && ~isnan(v.row(7)) && run.fec >= 1, fx = v.row(7); end      % F,...: raw_err = bit kenh da sua (FEC)
        er = NaN;  if isfield(v, 'erased'), er = v.erased; end
        % loai khung: dong co tag / erased -> loai do; khong -> loai dang chon tren board (run.fec)
        ft = '';  if isfield(v, 'ftype'), ft = v.ftype; end
        if isempty(ft), ft = fec_name(run.fec); end
        % rev 4.0: khung mem (1792 byte) -> 'REP2 mềm' / 'FEC cứng' (tag soft/hard; dong F khong co tag -> 'mềm')
        if isfield(v, 'soft') && v.soft
            if strcmp(v.path, 'hard'), ft = [ft ' cứng']; else, ft = [ft ' mềm']; end
        end
        if v.rx2, ft = [ft ' rx2'];  if v.ncomb > 1, ft = sprintf('%s x%d', ft, v.ncomb); end, end      % rev 4.1
        run.src(end + 1, 1) = src;
        run.rows(end + 1, :) = v.row;  run.fixed(end + 1, 1) = fx;  run.erased(end + 1, 1) = er;
        run.ftype{end + 1} = ft;
        run.text{end + 1} = v.text;  run.clock{end + 1} = datestr(now, 'HH:MM:SS');
        if fid_fr > 0
            fprintf(fid_fr, '%s,%d,%g,%g,%g,%.2f,%g,%g,%g,%g,%g,%s,"%s"\n', datestr(now, 'yyyy-mm-dd HH:MM:SS'), run.id, ...
                    v.row, fx, er, ft, strrep(v.text, '"', ''''));
        end
        dirty.frames = true;
    end

    function finalize_run()
        if ~run.active && ~run.pending, return; end
        if run.active && ~isempty(run.st)
            sm = struct('detected', [], 'demapped', [], 'drops', []);
            if ~isempty(run.stop), sm = run.stop; end
            Rp = run.rows(run.src == 0, :);              % chi khung PL
            n = size(Rp, 1);  nok = sum(Rp(:, 3));
            ber = NaN;  if ~isempty(run.test), ber = run.test.ber; end
            if isnan(ber) && n && all(~isnan(Rp(:, 5))), ber = sum(Rp(:, 5)) / (1768 * n); end
            cfo = NaN;  if n, cfo = mean(Rp(:, 4)); end
            try
                runs_csv_append(runs_dir, 'g', run_o(), run.st, n, nok, sm, ber, cfo, fullfile(sessdir, 'frames.csv'));
            catch err
                ulog(['[GUI] runs.csv: ' err.message]);
            end
            if ~isempty(run.stop)
                c = run.stop;
                U.f_cnt.Text = sprintf('g #%d dừng: %d OK, %d CRC sai | phát hiện %d, demap %d, mẫu I2S rơi %d', ...
                                       run.id, c.ok, c.bad, c.detected, c.demapped, c.drops);
                if isfield(c, 'dec_max') && ~isnan(c.dec_max)           % rev 4.0
                    U.f_cnt.Text = sprintf('%s | mềm %d, cứng %d | giải mã TB %.1f / max %.1f ms', U.f_cnt.Text, ...
                                           c.soft, c.hard, c.dec_avg, c.dec_max);
                end
                if ~isempty(run.rx2s)                                   % rev 4.1
                    x = run.rx2s;
                    U.f_cnt.Text = sprintf('%s | RX2 %d/%d đúng (%d khung PL không có, %d nhờ gộp), max %.0f ms/gói', ...
                                           U.f_cnt.Text, x.ok, x.n, x.only, x.comb, x.max);
                    if x.overrun > 0, U.f_cnt.Text = sprintf('%s, TRÀN %d', U.f_cnt.Text, x.overrun); end
                end
                if c.drops > 0, U.f_cnt.FontColor = [0.85 0 0]; else, U.f_cnt.FontColor = [0 0.45 0]; end
            end
            if acc.on, acc_add_run(); end
        end
        run.active = false;  run.pending = false;
        if strcmp(busy, 'g'), set_busy(''); end
        dirty.frames = true;  redraw_frames();
        if alt.on && any(strcmp(alt.phase, {'g', 'g_stop'}))
            % g cua vong nay da dung -> dump
            alt.phase = 'dump';  alt.t_ph = tic;
            enqueue(U.alt_kind.Value, U.alt_np.Value);  set_busy('d');
        end
    end

    function oo = run_o()
        oo = struct('tag', regexprep(U.e_tag.Value, '[^\w\-]', '_'), 'dist_m', NaN, 'depth_m', NaN, 'note', 'ofdm33_gui');
        if REPLAY, oo.note = ['ofdm33_gui replay ' strrep(o.replay, ',', ' ')]; end
    end

    function per = est_period(t)
        per = U.e_per.Value;
        if per > 0, return; end
        per = PER_DEF;
        dd = diff(t(:));  dd = dd(dd > 50);
        if numel(dd) < 2, return; end
        s = sort(dd);  b = s(max(1, ceil(0.25 * numel(s))));
        per = median(dd(dd < 1.5 * b));
    end

    function redraw_frames()
        % binh thuong: lan g hien tai; cong don (luan phien / phat lai co bat nut): moi lan g tu khi bat
        if acc.on
            R = [acc.rows; run.rows];  fx = [acc.fixed; run.fixed];  er = [acc.erased; run.erased];
            txt = [acc.text, run.text];  clk = [acc.clock, run.clock];  fts = [acc.ftype, run.ftype];
            src = [acc.src; run.src];
        else
            R = run.rows;  fx = run.fixed;  er = run.erased;  txt = run.text;  clk = run.clock;  fts = run.ftype;
            src = run.src;
        end
        draw_table();                                    % moi khung, theo thu tu nhan
        k2 = run.src == 2;
        if run.active && any(k2)                         % rev 4.1, che do test: dem RX2 khi dang chay
            U.f_cnt.Text = sprintf('g #%d đang chạy | PL %d khung, %d đúng | RX2 %d/%d đúng', run.id, nnz(run.src == 0), ...
                                   sum(run.rows(run.src == 0, 3)), sum(run.rows(k2, 3)), nnz(k2));
        end
        m = src < 2;  R = R(m, :);  fx = fx(m);  er = er(m);       % cac o + do thi: khong gom dong X
        n = size(R, 1);
        if n == 0
            set([U.lCfoOk U.lCfoBad U.lFix U.lFixBad], 'XData', NaN, 'YData', NaN);
            return;
        end
        rv = run.rows(run.src < 2, :);
        [C, img] = run_view(rv);
        if acc.on
            Cs = [acc.C, C];
            if isempty(rv), img = acc.img;
            elseif isempty(acc.img), img = {img};
            else, img = [acc.img, {ones(1, 1, 3), img}]; end
            img = [img{:}];
            C = struct('ok', sum([Cs.ok]), 'expected', sum([Cs.expected]), 'missed', sum([Cs.missed]), 'junk', sum([Cs.junk]));
            C.ok_pct = 100 * C.ok / max(C.expected, 1);
        end
        U.f_ok.Text = sprintf('%d/%d (%.1f %%)', C.ok, C.expected, C.ok_pct);
        U.f_ok.FontColor = ifc(C.ok_pct >= 95, [0 0.5 0], ifc(C.ok_pct >= 80, [0.8 0.5 0], [0.85 0 0]));
        U.f_miss.Text = sprintf('%d', C.missed);  U.f_junk.Text = sprintf('%d', C.junk);
        hf = ~isnan(fx);
        if any(hf)
            % bit kenh sai: FEC = bit da sua; REP2 = xoa + 2 x sua (moi xoa = 1 ban sao sai, moi bit sua = ca 2 sai)
            % rev 4.0: khung mem (bytes 1792): fixed = bit kenh sai, erased = bit |lambda1 + lambda2| <= 2 (khong cong)
            chb = fx;  he = ~isnan(er) & R(:, 6) ~= 1792;  chb(he) = er(he) + 2 * fx(he);
            U.f_ber.Text = sprintf('%.2f %%', 100 * sum(chb(hf)) / (1792 * nnz(hf)));
            U.f_fix.Text = sprintf('%.1f / %g', mean(fx(hf)), max(fx(hf)));
            if any(he), U.f_fix.Text = sprintf('%.0f/%g, xóa %.0f', mean(fx(hf)), max(fx(hf)), mean(er(he))); end
            hs = ~isnan(er) & R(:, 6) == 1792;
            if any(hs) && ~any(he), U.f_fix.Text = sprintf('%.0f/%g, |λ|≤2 %.0f', mean(fx(hf)), max(fx(hf)), mean(er(hs))); end
        elseif all(~isnan(R(:, 5)))
            U.f_ber.Text = sprintf('%.2f %%', 100 * sum(R(:, 5)) / (1768 * n));  U.f_fix.Text = '—';
        else
            U.f_ber.Text = '—';  U.f_fix.Text = '—';
        end
        ok = R(:, 3) == 1;
        if any(ok), U.f_cfo.Text = sprintf('%+.2f ± %.2f Hz', mean(R(ok, 4)), std(R(ok, 4))); end
        if ~isnan(run.pk_dbfs), U.f_pk.Text = sprintf('%.1f dBFS', run.pk_dbfs); end
        U.f_pk.FontColor = ifc(run.pk_dbfs > -6 || run.clip > 0, [0.85 0 0], [0 0 0]);
        ix = (1:n).';
        set(U.lCfoOk, 'XData', ix(ok), 'YData', R(ok, 4));  set(U.lCfoBad, 'XData', ix(~ok), 'YData', R(~ok, 4));
        fy = fx;  fy(isnan(fy)) = 0;
        set(U.lFix, 'XData', ix(ok), 'YData', fy(ok));  set(U.lFixBad, 'XData', ix(~ok), 'YData', fy(~ok));
        ns = size(img, 2);
        U.imStrip.CData = img;  U.axStrip.XLim = [0.5 ns + 0.5];  U.axStrip.YLim = [0.5 1.5];

        function draw_table()
            nt = size(R, 1);
            if nt == 0, return; end
            % bang 20 khung gan nhat
            k = max(1, nt - 19):nt;  T = cell(numel(k), 8);
            for i = 1:numel(k)
                j = k(numel(k) - i + 1);
                fs = num2str(fx(j));  if ~isnan(er(j)), fs = sprintf('%g, %s %g', fx(j), ifc(R(j, 6) == 1792, '|λ|≤2', 'xóa'), er(j)); end
                T(i, :) = {clk{j}, R(j, 2), ifc(R(j, 3) == 1, 'OK', 'sai'), sprintf('%+.2f', R(j, 4)), ...
                           fts{j}, fs, R(j, 6), txt{j}};
            end
            U.tbl.Data = T;
            removeStyle(U.tbl);
            bad = find(strcmp(T(:, 3), 'sai'));
            if ~isempty(bad), addStyle(U.tbl, uistyle('BackgroundColor', [1 0.85 0.85]), 'row', bad); end
        end
    end

    function [C, img] = run_view(R)
        % thong ke (classify_frames) + dai trang thai theo o thoi gian (chu ky khung) cua MOT lan g
        if isempty(R)
            C = struct('ok', 0, 'expected', 0, 'missed', 0, 'junk', 0, 'ok_pct', NaN);  img = zeros(1, 0, 3);  return;
        end
        [~, is] = sort(R(:, 1));  R = R(is, :);            % khung RX2 (rev 4.1) in cham hon khung PL toi ~1 s
        per = est_period(R(:, 1));
        C0 = classify_frames(R, per);
        C = struct('ok', C0.ok, 'expected', C0.expected, 'missed', C0.missed, 'junk', C0.junk, 'ok_pct', C0.ok_pct);
        ok = R(:, 3) == 1;
        t = R(:, 1);  t0 = min(t);  ns = max(1, round((max(t) - t0) / per) + 1);
        img = repmat(reshape([0.75 0.75 0.75], 1, 1, 3), 1, ns);
        ph = mod(t - t0 + per / 2, per) - per / 2;
        junk = ~ok & (abs(ph) > 5 | R(:, 7) > 200) & any(ok);
        si = min(ns, max(1, round((t - t0) / per) + 1));
        put(~ok & ~junk, [0.85 0.15 0.15]);  put(ok, [0.2 0.7 0.2]);  put(junk, [1 0.6 0]);
        function put(m, c)
            for jj = si(m).', img(1, jj, :) = reshape(c, 1, 1, 3); end
        end
    end

    function a = new_acc()
        a = struct('on', false, 'rows', zeros(0, 7), 'src', zeros(0, 1), 'fixed', zeros(0, 1), 'erased', zeros(0, 1), 'ftype', {{}}, ...
                   'text', {{}}, 'clock', {{}}, ...
                   'C', struct('ok', {}, 'expected', {}, 'missed', {}, 'junk', {}, 'ok_pct', {}), 'img', {{}});
    end

    function acc_add_run()
        % lan g vua xong -> vao cong don + 1 vong (bang altr) cho do thi theo vong
        R = run.rows(run.src < 2, :);
        [C, img] = run_view(R);
        acc.rows = [acc.rows; run.rows];  acc.src = [acc.src; run.src];  acc.fixed = [acc.fixed; run.fixed];
        acc.erased = [acc.erased; run.erased];  acc.ftype = [acc.ftype, run.ftype];
        acc.text = [acc.text, run.text];  acc.clock = [acc.clock, run.clock];
        acc.C(end + 1) = C;
        if ~isempty(acc.img), acc.img{end + 1} = ones(1, 1, 3); end          % vach trang giua hai lan g
        acc.img{end + 1} = img;
        ok = ~isempty(R) & R(:, 3) == 1;  cg = NaN;
        if any(ok), cg = mean(R(ok, 4)); end
        altr(end + 1) = struct('k', numel(altr) + 1, 't', toc(alt.t0), 'n', size(R, 1), 'ok', nnz(ok), 'cfo_g', cg, ...
                               'file', '', 't_d', NaN, 'snr', NaN, 'cfo_d', NaN);
        % cac khung da nam trong acc -> bo khoi run (khong dem hai lan khi ve); run.pk_dbfs / level giu lai
        run.rows = zeros(0, 7);  run.src = zeros(0, 1);  run.fixed = zeros(0, 1);  run.erased = zeros(0, 1);  run.ftype = {};
        run.text = {};  run.clock = {};
        redraw_rounds();
    end

    function redraw_rounds()
        if isempty(altr)
            set([U.lR_snr U.lR_cfod U.lR_cfog], 'XData', NaN, 'YData', NaN);  return;
        end
        set(U.lR_cfog, 'XData', [altr.t], 'YData', [altr.cfo_g]);
        td = [altr.t_d];  m = ~isnan(td);
        set(U.lR_snr, 'XData', td(m), 'YData', [altr(m).snr]);
        set(U.lR_cfod, 'XData', td(m), 'YData', [altr(m).cfo_d]);
    end

%% ---------------- luan phien g + dump ----------------
    function on_alt(b)
        if ~b.Value
            alt_off('tắt');  return;
        end
        if REPLAY
            % phat lai: khong gui lenh, chi cong don cac lan g + ve SNR / CFO theo vong tu luc bat
            acc = new_acc();  acc.on = true;  altr(:) = [];  alt.t0 = tic;  redraw_rounds();
            b.Text = '⟳ Cộng dồn theo vòng (phát lại) – bấm để tắt';
            ulog('[GUI] phát lại: cộng dồn các lần g + SNR/CFO theo vòng (không gửi lệnh)');
            dirty.frames = true;  return;
        end
        if isempty(sp)
            b.Value = false;  uialert(U.fig, 'Chưa kết nối board.', 'Luân phiên');  return;
        end
        if ~isempty(busy) || ~isempty(q) || ~isempty(xs)
            b.Value = false;  uialert(U.fig, sprintf('Board đang bận (%s). Dừng / chờ xong rồi bật lại.', busy), 'Luân phiên');  return;
        end
        if strcmp(U.alt_kind.Value, 'D') && ~isempty(S.rev) && ~any(strcmp(S.rev, {'3.8', '3.9'}))
            ulog(sprintf('[GUI] cảnh báo: D cần app rev >= 3.8 (board báo rev %s)', S.rev));
        end
        acc = new_acc();  acc.on = true;  altr(:) = [];  redraw_rounds();
        alt = struct('on', true, 'phase', 'g_wait', 'k', 0, 't_g', tic, 't_ph', tic, 't0', tic, 'n0', 0);
        b.Text = '■ Tắt luân phiên';  b.FontColor = [0.8 0 0];
        ulog(sprintf('[GUI] luân phiên g + dump: N %d khung / T %d s, dump %d gói (%s)', U.alt_N.Value, U.alt_T.Value, ...
                     U.alt_np.Value, U.alt_kind.Value));
        enqueue('g');  set_busy('g');
        dirty.frames = true;
    end

    function alt_off(why)
        was = alt.on;  alt.on = false;
        U.alt.Value = false;  U.alt.Text = '⟳ Luân phiên g + dump';  U.alt.FontColor = [0 0 0];
        if ~was
            if acc.on && REPLAY, ulog('[GUI] tắt cộng dồn'); end
            return;
        end
        % g chua gui -> bo khoi hang doi; g dang chay -> dung; dump dang chay -> de chay xong (phan tich binh thuong)
        q = q(~cellfun(@(it) strcmp(it.keys, 'g'), q));
        if any(strcmp(alt.phase, {'g', 'g_wait', 'g_stop'})) && (run.active || strcmp(busy, 'g')), raw_send('x'); end
        if strcmp(alt.phase, 'g_wait') && ~run.active, set_busy(''); end
        alt.phase = '';
        ulog(sprintf('[GUI] luân phiên: %s sau %d vòng', why, alt.k));
        set_busy(busy);                              % mo khoa nut neu khong con ban
    end

    function alt_step()
        % goi moi tick khi luan phien dang bat
        switch alt.phase
            case 'g_wait'                            % da xep lenh g, cho dong Receiving
                if toc(alt.t_ph) > 10 && isempty(q)
                    alt_off('lỗi: board không vào g (không thấy dòng Receiving sau 10 s)');
                end
            case 'g'
                n = nnz(run.src < 2);
                if n >= U.alt_N.Value || toc(alt.t_g) >= U.alt_T.Value
                    raw_send('x');  alt.phase = 'g_stop';  alt.t_ph = tic;    % phim bat ky dung g
                end
            case 'g_stop'
                if toc(alt.t_ph) > 5, raw_send('x');  alt.t_ph = tic; end   % mat phim dung? gui lai
            case 'dump'                              % d / D dang chay: xong -> alt_dump_done (end_dump / poll_xsct)
                if toc(alt.t_ph) > 60 + 5 * U.alt_np.Value && isempty(xs) && ~dmp.active
                    ulog('[GUI] luân phiên: dump không xong -> bỏ, sang vòng sau');  alt_dump_done('');
                end
        end
    end

    function alt_dump_done(f)
        % dump cua vong da ve (f = '' khi loi) -> gui g vong sau truoc, phan tich dump sau (ana_ready)
        if ~isempty(f) && ~isempty(altr) && isempty(altr(end).file), altr(end).file = f; end
        if ~alt.on || ~strcmp(alt.phase, 'dump'), return; end
        alt.phase = 'g_wait';  alt.t_ph = tic;
        enqueue('g');  set_busy('g');
    end

    function queue_dump(f)
        ana_q{end + 1} = f;
        if numel(ana_q) == 1, ana_t = tic; end
        if acc.on && ~isempty(altr) && isempty(altr(end).file), altr(end).file = f; end
        if alt.on, alt_dump_done(f); end
    end

    function ok = ana_ready()
        % phan tich dump (chan giao dien vai giay): khi luan phien, chi sau khi g vong sau da chay
        % (board van thu trong luc MATLAB phan tich; dong UART doc sau, khong mat)
        ok = true;
        if ~acc.on, return; end
        if alt.on
            ok = strcmp(alt.phase, 'g') || toc(ana_t) > 15;
        elseif REPLAY
            ok = run.active || rp.done || toc(ana_t) > 15;
        end
    end

    function goto_tab(t)
        if ~acc.on, U.tg.SelectedTab = t; end        % cong don / luan phien: nguoi dung tu chon tab
    end

%% ---------------- lenh m ----------------%% ---------------- lenh m ----------------
    function start_tone()
        tone.rows = zeros(0, 6);  tone.g = S.gain;  tone.active = true;  set_busy('m');
        goto_tab(U.tabT);  U.t_warn.Text = '';
        if fid_tone < 0
            fid_tone = fopen(fullfile(sessdir, 'tone.csv'), 'a', 'n', 'UTF-8');
            fprintf(fid_tone, 'time,k,f_hz,dbfs,bb,peak,coh\n');
        end
        dirty.tone = true;
    end
    function add_tone(row)
        if ~tone.active, start_tone(); end
        tone.rows(end + 1, :) = row;
        if fid_tone > 0, fprintf(fid_tone, '%s,%g,%.1f,%.1f,%g,%g,%.2f\n', datestr(now, 'yyyy-mm-dd HH:MM:SS'), row); end
        dirty.tone = true;
    end
    function end_tone()
        if ~tone.active, return; end
        tone.active = false;  set_busy('');
        if size(tone.rows, 1) >= 3
            bb = median(tone.rows(:, 4));
            [~, ~, Rs] = rmin_rule(1, 'tone', bb);
            set_sig(Rs, tone.g, sprintf('lệnh m: tone |bb| trung vị %.0f LSB − 8 dB', bb));
        end
        st = struct('gain_shift', S.gain, 'rmin', S.rmin, 'test', S.test);
        try
            runs_csv_append(runs_dir, 'm', run_o(), st, size(tone.rows, 1), NaN, ...
                            struct('detected', [], 'demapped', [], 'drops', []), NaN, NaN, fullfile(sessdir, 'tone.csv'));
        catch err
            ulog(['[GUI] runs.csv: ' err.message]);
        end
        redraw_tone();
    end
    function redraw_tone()
        A = tone.rows;  if isempty(A), return; end
        t = A(:, 1) * 4096 / 8000;  df = A(:, 2) - P.fc;
        set(U.lLv, 'XData', t, 'YData', A(:, 3));  set(U.lDf, 'XData', t, 'YData', df);  set(U.lCoh, 'XData', t, 'YData', A(:, 6));
        U.t_now.Text = sprintf('%.1f dBFS', A(end, 3));  U.t_mean.Text = sprintf('%.1f dBFS', mean(A(:, 3)));
        U.t_cfo.Text = sprintf('%+.2f Hz', mean(df));  U.t_cstd.Text = sprintf('%.2f Hz', std(df));
        U.t_coh.Text = sprintf('%.2f', A(end, 6));
        g = S.gain;  if isnan(g), g = 4; end
        pk = 20 * log10(max(A(end, 5), 1) / LSB_FS(g));
        if pk > -6 || A(end, 5) >= 32000
            U.t_warn.Text = sprintf('BÃO HÒA: đỉnh %.1f dBFS > −6 dBFS -> giảm S.amp / gain (−)', pk);  U.t_warn.FontColor = [0.85 0 0];
        elseif A(end, 4) < 64
            U.t_warn.Text = sprintf('Mức rất thấp (|bb| %.0f LSB) -> tăng gain (+) hoặc S.amp', A(end, 4));  U.t_warn.FontColor = [0.85 0.5 0];
        else
            U.t_warn.Text = sprintf('đỉnh %.1f dBFS', pk);  U.t_warn.FontColor = [0 0.5 0];
        end
    end

%% ---------------- lenh d / D ----------------
    function start_dump(n)
        dmp.active = true;  dmp.n = n;  dmp.k = 0;  dmp.x = zeros(n, 2, 'int16');
        set_busy('d');  U.gauge.Value = 0;  U.d_info.Text = sprintf('nhận dump %d mẫu (%.1f s) qua UART...', n, n / 8000);
        goto_tab(U.tabD);
    end
    function end_dump()
        dmp.active = false;  U.gauge.Value = 100;
        x = dmp.x(1:min(dmp.k, dmp.n), :);
        f = fullfile(sessdir, sprintf('%s_d_%s_dump.txt', datestr(now, 'yyyymmdd_HHMMSS'), regexprep(U.e_tag.Value, '[^\w\-]', '_')));
        fid = fopen(f, 'w');
        fprintf(fid, 'RAW_BEGIN %d\r\n', size(x, 1));  fprintf(fid, '%d,%d\r\n', double(x).');  fprintf(fid, 'RAW_END\r\n');
        fclose(fid);
        U.d_info.Text = sprintf('đã lưu %d mẫu -> phân tích...', size(x, 1));
        if dmp.k ~= dmp.n, ulog(sprintf('[GUI] dump thiếu: %d / %d mẫu', dmp.k, dmp.n)); end
        set_busy('');  queue_dump(f);
        dmp.x = zeros(0, 2, 'int16');
    end
    function on_rawmem(v)
        if REPLAY || isempty(sp)
            ulog(sprintf('[GUI] RAWMEM %s %d: phát lại -> không tải XSCT', v.addr, v.n));  set_busy('');  return;
        end
        f = fullfile(sessdir, sprintf('%s_D_%s_raw.bin', datestr(now, 'yyyymmdd_HHMMSS'), regexprep(U.e_tag.Value, '[^\w\-]', '_')));
        try
            xs = xsct_get_raw(v.addr, v.n, f, struct('async', true, 'xsct', o.xsct, 'timeout', o.xsct_timeout));
            xs_shown = 0;
            ulog(sprintf('[GUI] XSCT: %s', xs.cmd));
            U.d_info.Text = sprintf('XSCT đang tải %d mẫu (~15–25 s, timeout %d s)...', v.n, o.xsct_timeout);  U.gauge.Value = 5;
            U.d_info.FontColor = [0 0 0];
        catch err
            xs = [];  set_busy('');  xsct_fail(err.message);
        end
    end
    function poll_xsct()
        try
            [f, secs, info] = xsct_get_raw('poll', xs);
            xsct_show(info.out, ~isempty(f));
            if isempty(f)
                el = toc(xs.t0);
                U.gauge.Value = min(95, 5 + 90 * el / 25);
                U.d_info.Text = sprintf('XSCT đang tải %d mẫu: %.0f s / timeout %d s (file %d / %d byte)', ...
                                        xs.nwords, el, o.xsct_timeout, info.bytes, 4 * xs.nwords);
                return;
            end
            xs = [];  set_busy('');  U.gauge.Value = 100;
            U.d_info.Text = sprintf('XSCT xong trong %.1f s (%s, %s) -> phân tích...', secs, info.target, info.method);
            ulog(sprintf('[GUI] XSCT xong: %d byte trong %.1f s (đọc %.1f s, %s, %s)', info.bytes, secs, ...
                         info.ms_read / 1000, info.target, info.method));
            queue_dump(f);
        catch err
            % thong bao loi gom ly do + dau ra XSCT: in phan dau ra chua hien, roi ly do
            parts = strsplit(err.message, '--- dau ra XSCT ---');
            if numel(parts) > 1, xsct_show(strtrim(parts{2}), true); end
            xs = [];  set_busy('');
            xsct_fail(strtrim(parts{1}));
        end
    end
    function xsct_show(out, final)
        % dua stdout XSCT (moi den) vao cua so UART, tung dong, tien to [XSCT]
        if isempty(out) || numel(out) <= xs_shown, return; end
        new = out(xs_shown + 1:end);
        k = find(new == char(10), 1, 'last');
        if ~final
            if isempty(k), return; end
            new = new(1:k);
        end
        xs_shown = xs_shown + numel(new);
        Ls = regexp(strrep(new, char(13), ''), '\n', 'split');
        for i = 1:numel(Ls), if ~isempty(strtrim(Ls{i})), ulog(['[XSCT] ' Ls{i}]); end, end
    end
    function xsct_fail(m)
        m1 = strsplit(m, newline);
        if contains(m, 'timeout')
            txt = sprintf('XSCT quá %d s chưa xong -> đã hủy (cáp JTAG? hw_server? Vitis đang giữ target?)', o.xsct_timeout);
        else
            txt = ['XSCT lỗi: ' m1{1}];
        end
        U.d_info.Text = txt;  U.d_info.FontColor = [0.85 0 0];  U.gauge.Value = 0;
        U.note.Text = txt;
        ulog(['[GUI] ' strrep(m, newline, ' | ')]);
        if alt.on
            alt_dump_done('');                       % luan phien: bo dump vong nay, chay tiep
        else
            uialert(U.fig, sprintf('%s\n\nToàn bộ đầu ra XSCT ở cửa sổ UART (dòng [XSCT]).', txt), 'D + XSCT', 'Icon', 'error', 'Modal', false);
        end
    end

    function analyze_dump(f)
        % ve ngay |bb| + pho tu file tho, bao "Dang phan tich..." roi moi chay lake_channel / ofdm_channel_report
        % (mat vai giay, giao dien dung trong luc do)
        goto_tab(U.tabD);
        for a = U.axD, cla(a); end
        r = [];
        try, r = read_dump_samples(f); catch, end
        plot_raw(r);
        for lb = [U.d_snr U.d_tau U.d_ex U.d_cfo U.d_crc U.d_ch], lb.Text = '…'; end
        [~, nm0] = fileparts(f);
        U.d_info.Text = ['Đang phân tích ' nm0 ' ...'];  U.d_info.FontColor = [0.85 0.4 0];
        U.note.Text = 'Đang phân tích dump (lake_channel / ofdm_channel_report)...';
        drawnow;
        e = struct('file', f, 'label', '', 'lk', [], 'rep', [], 'msg', '', 'r', r);
        g = S.gain;  if isnan(g), g = 4; end
        tg = regexprep(U.e_tag.Value, '[^\w\-]', '_');
        try
            e.lk = lake_channel(f, struct('gain', g, 'tag', tg, 'plot', false, 'save', true, ...
                                          'summary_csv', fullfile(sessdir, 'lake_summary.csv'), 'verbose', false));
        catch err
            e.msg = ['lake_channel: ' err.message];
        end
        try
            e.rep = ofdm_channel_report(f, struct('tag', tg, 'plot', false, 'csv', fullfile(sessdir, 'channel_summary.csv')));
        catch err
            e.msg = strtrim([e.msg ' | ofdm_channel_report: ' err.message]);
        end
        [~, nm] = fileparts(f);
        nfr = 0;  nok = 0;  cfo = NaN;  ber = NaN;
        if ~isempty(e.rep), nfr = e.rep.n_frames;  nok = e.rep.crc_ok;  cfo = e.rep.cfo_mean_hz;  ber = e.rep.ber; end
        chirp = ~isempty(e.lk) && e.lk.cycle_found;
        e.label = sprintf('%s | %d/%d CRC%s', nm(1:min(end, 15)), nok, nfr, repmat(' | chirp', 1, chirp));
        D(end + 1) = e;
        U.d_list.Items = {D.label};  U.d_list.ItemsData = 1:numel(D);  U.d_list.Value = numel(D);
        show_dump(numel(D));
        U.d_info.FontColor = [0 0 0];  U.note.Text = ['phân tích xong: ' e.label];
        st = struct('gain_shift', g, 'rmin', S.rmin, 'test', S.test);
        try
            runs_csv_append(runs_dir, 'd', run_o(), st, nfr, nok, struct('detected', [], 'demapped', [], 'drops', []), ber, cfo, f);
        catch err
            ulog(['[GUI] runs.csv: ' err.message]);
        end
        if ~isempty(e.msg), ulog(['[GUI] ' e.msg]); end
        if acc.on
            k = find(strcmp({altr.file}, f), 1);
            if ~isempty(k)
                [snr, ~, ~, cf] = dump_metrics(e);
                altr(k).t_d = toc(alt.t0);  altr(k).snr = snr;  altr(k).cfo_d = cf;
                redraw_rounds();
            end
        end
        goto_tab(U.tabD);  drawnow;
        % anh GUI: chi khi tab Dump dang hien (luan phien / cong don: khong ep chuyen tab)
        if U.tg.SelectedTab == U.tabD
            try, exportapp(U.fig, fullfile(sessdir, [nm '_gui.png'])); catch, end
        end
    end

    function [snr, tau, ex, cfo] = dump_metrics(e)
        L = e.lk;  Rr = e.rep;  chirp = ~isempty(L) && L.cycle_found;
        snr = NaN;  tau = NaN;  ex = NaN;  cfo = NaN;
        if chirp, snr = L.snr_inband_db;  tau = L.tau_rms_ms;  ex = L.excess20_ms;  cfo = L.cfo_mean_hz; end
        if ~isempty(Rr)
            if isnan(snr), snr = Rr.snr_mean_db; end
            if isnan(tau), tau = Rr.tau_rms_ms;  ex = Rr.excess20_ms; end
            if isnan(cfo), cfo = Rr.cfo_mean_hz; end
        end
    end

    function plot_raw(r)                             % |bb| theo thoi gian + pho bang goc (khong can phan tich)
        ax = U.axD;
        for a = ax(1:2), hold(a, 'on'); end
        n = numel(r);
        if ~n, return; end
        m = 16;  nb = floor(n / m);  a = reshape(abs(r(1:nb * m)), m, nb);
        plot(ax(1), (0:nb - 1) * m / 8000, max(a, [], 1), 'Color', [0 0.45 0.74]);
        xlabel(ax(1), 's');  ylabel(ax(1), 'LSB');  axis(ax(1), 'tight');
        nf = 1024;  w = 0.5 - 0.5 * cos(2 * pi * (0:nf - 1).' / nf);  Sx = zeros(nf, 1);  c = 0;
        for j = 1:nf / 2:n - nf + 1, Sx = Sx + abs(fft(r(j:j + nf - 1) .* w)).^2;  c = c + 1; end
        fr = ((0:nf - 1).' - nf / 2) * 8000 / nf;
        plot(ax(2), (P.fc + fr) / 1e3, 10 * log10(fftshift(Sx / max(c, 1)) + eps));
        xlabel(ax(2), 'kHz');  ylabel(ax(2), 'dB (LSB²)');  axis(ax(2), 'tight');
    end

    function on_dump_sel(s)
        show_dump(s.Value);
    end

    function show_dump(i)
        e = D(i);  ax = U.axD;
        for a = ax, cla(a); end
        r = e.r;
        if isempty(r)
            try, r = read_dump_samples(e.file); catch, end
        end
        plot_raw(r);
        for a = ax, hold(a, 'on'); end
        L = e.lk;  Rr = e.rep;  chirp = ~isempty(L) && L.cycle_found;
        if chirp && numel(L.H_db) > 1                % lake_channel luon co truong H_db (NaN khi khong tinh)
            plot(ax(3), (P.fc + L.H_f_hz) / 1e3, L.H_db, 'b');  title(ax(3), '|H| (chirp, lake\_channel)');
        elseif ~isempty(Rr)
            plot(ax(3), Rr.f_hz / 1e3, Rr.H_db, 'b.-');  title(ax(3), '|H| (LTF/OFDM)');
        end
        xlabel(ax(3), 'kHz');  ylabel(ax(3), 'dB');
        if chirp
            plot(ax(4), L.tau_ms, 10 * log10(L.pdp + 1e-9), 'b');  plot(ax(4), L.tau_ms, 10 * log10(L.pdp_coh + 1e-9), 'Color', [0.9 0.5 0]);
            title(ax(4), 'PDP (chirp: không kết hợp / kết hợp)');
        elseif ~isempty(Rr)
            [tt, o2] = sort(Rr.tau_ms);  plot(ax(4), tt, Rr.pdp_db(o2), 'b');  title(ax(4), 'PDP (OFDM)');
        end
        xline(ax(4), 1000 * P.CP / P.fsb, 'r--', 'CP 4 ms');  ylim(ax(4), [-40 3]);  xlim(ax(4), [-2 15]);
        xlabel(ax(4), 'ms');  ylabel(ax(4), 'dB');
        if ~isempty(Rr) && isfield(Rr, 'const') && ~isempty(Rr.const)
            plot(ax(5), real(Rr.const), imag(Rr.const), '.', 'MarkerSize', 4);
            axis(ax(5), 'equal');  xlim(ax(5), [-2 2]);  ylim(ax(5), [-2 2]);
            plot(ax(6), Rr.fd_hz / 1e3, Rr.snr_sc_db, '.-');  xlabel(ax(6), 'kHz');  ylabel(ax(6), 'dB');
        end
        % o so
        [snr, tau, ex, cfo] = dump_metrics(e);
        if ~isempty(Rr)
            U.d_crc.Text = sprintf('%d / %d', Rr.crc_ok, Rr.n_frames);
        elseif ~isempty(L)
            U.d_crc.Text = sprintf('%d / %d', L.ofdm_crc_ok, L.ofdm_found);
        else
            U.d_crc.Text = '—';
        end
        U.d_snr.Text = sprintf('%.1f dB', snr);  U.d_tau.Text = sprintf('%.2f ms', tau);
        U.d_ex.Text = sprintf('%.2f ms', ex);  U.d_ex.FontColor = ifc(ex > 4, [0.85 0 0], [0 0 0]);
        U.d_cfo.Text = sprintf('%+.2f Hz', cfo);
        if isempty(L), U.d_ch.Text = '—'; else, U.d_ch.Text = sprintf('%d (%s)', L.n_chirp, L.chirp_mode); end
        [~, nm] = fileparts(e.file);  U.d_info.Text = nm;
    end

%% ======================================================================
%%                                PHAT
%% ======================================================================
    function on_play()
        on_play_stop();
        A = U.p_amp.Value;  mode = U.p_mode.Value;  fs = P.fs;
        try
            switch mode
                case 'tone'
                    f = round(U.p_f.Value);  per = fs / gcd(f, fs);
                    nsm = per * ceil(30 * fs / per);                  % so nguyen chu ky -> lap khong nhay pha
                    y = A * sin(2 * pi * f * (0:nsm - 1).' / fs);  dsc = sprintf('tone %d Hz', f);  loop = true;
                case 'probe'
                    yp = make_probe(P, struct('amp', A, 'save', false, 'verbose', false));
                    y = repmat(yp(:), 16, 1);  dsc = 'vòng thăm dò (make_probe) x16';  loop = true;
                otherwise
                    if strcmp(mode, 'test')
                        switch U.p_fec.Value
                            case 2, pl = ofdm_rep2_payloads('test', U.p_nfr.Value, P);
                            case 1, pl = ofdm_fec_payloads('test', U.p_nfr.Value, P);
                            otherwise, pl = ofdm_test_payloads(U.p_nfr.Value, P);
                        end
                    else
                        switch U.p_fec.Value
                            case 2, pl = ofdm_rep2_payloads('text', U.p_txt.Value, P);
                            case 1, pl = ofdm_fec_payloads('text', U.p_txt.Value, P);
                            otherwise, pl = ofdm_text_to_payloads(U.p_txt.Value, P);
                        end
                    end
                    St = struct('fc', P.fc, 'amp', A, 'gap_ms', U.p_gap.Value, 'preroll_ms', 300, ...
                                'papr_clip_db', U.p_clip.Value, 'repeat', 1);
                    y = ofdm_tx_signal(pl, P, St);  dsc = sprintf('%s, %d khung', mode, size(pl, 1));  loop = U.p_loop.Value;
            end
            switch U.p_out.Value
                case 'same',   y2 = [y y];
                case 'bridge', y2 = [y -y];
                case 'left',   y2 = [y 0 * y];
                case 'right',  y2 = [0 * y y];
            end
            info = audiodevinfo;  k = find(strcmp({info.output.Name}, U.p_dev.Value), 1);
            if isempty(k), player = audioplayer(single(y2), fs, 24);
            else, player = audioplayer(single(y2), fs, 24, info.output(k).ID); end
            play_stop = false;
            % lap: StopFcn phat lai (co khoang ho ngan giua hai lan, xem play_probe_loop.m)
            player.StopFcn = @(p, ~) replay_audio(p, loop);
            play(player);
            U.p_st.Text = sprintf('ĐANG PHÁT: %s, A %.3f, %s, %s (%.0f s / lần%s)', dsc, A, U.p_out.Value, U.p_dev.Value, ...
                                  numel(y) / fs, repmat(', lặp', 1, loop));
            U.p_st.FontColor = [0 0.5 0];
        catch err
            U.p_st.Text = ['Lỗi phát: ' err.message];  U.p_st.FontColor = [0.85 0 0];
        end
    end
    function replay_audio(p, loop)
        if loop && ~play_stop && isvalid(U.fig), play(p); else, U.p_st.Text = 'Không phát';  U.p_st.FontColor = [0 0 0]; end
    end
    function on_play_stop()
        play_stop = true;
        if ~isempty(player), try, stop(player); catch, end, end
        player = [];
        U.p_st.Text = 'Không phát';  U.p_st.FontColor = [0 0 0];
    end

%% ======================================================================
%%                     VE, KHOA NUT, DONG CUA SO
%% ======================================================================
    function set_busy(b)
        busy = b;
        lock = ~isempty(b) || alt.on;                % luan phien: khoa nut lenh suot luc chay (tru nut tat)
        set(U.ctl, 'Enable', ifc(lock, 'off', 'on'));
        U.b_stop.Enable = ifc(any(strcmp(b, {'g', 'm', ''})), 'on', 'off');
        U.t_stop.Enable = U.b_stop.Enable;
        names = struct('g', 'ĐANG CHẠY g (khóa nút, trừ dừng)', 'm', 'ĐANG CHẠY m (theo dõi tone)', 'd', 'ĐANG CHỤP / NHẬN DUMP');
        if alt.on, alt_label();
        elseif lock, U.mode.Text = names.(b); U.mode.FontColor = [0.8 0.3 0];
        else, U.mode.Text = ''; end
    end
    function alt_label()
        ph = struct('g_wait', 'chờ g', 'g', 'g', 'g_stop', 'dừng g', 'dump', ['dump ' U.alt_kind.Value]);
        t = '';
        if isfield(ph, alt.phase), t = ph.(alt.phase); end
        if strcmp(alt.phase, 'g')
            t = sprintf('g %d/%d khung, %.0f/%d s', nnz(run.src < 2), U.alt_N.Value, toc(alt.t_g), U.alt_T.Value);
        end
        U.mode.Text = sprintf('LUÂN PHIÊN vòng %d: %s', max(alt.k, 1), t);  U.mode.FontColor = [0 0.4 0.8];
    end

    function redraw()
        if uart_dirty                                % dong moi nhat o TREN: khong can cuon
            U.uart.Items = flipud(uart);  uart_dirty = false;
        end
        if dirty.status, refresh_status(); dirty.status = false; end
        if dirty.frames, redraw_frames(); dirty.frames = false; end
        if dirty.tone, redraw_tone(); dirty.tone = false; end
        if alt.on, alt_label(); end
        if dmp.active, U.gauge.Value = 100 * dmp.k / max(dmp.n, 1);
            U.d_info.Text = sprintf('nhận dump %d / %d mẫu (%.0f kB)', dmp.k, dmp.n, dmp.k * 11 / 1024); end
        drawnow limitrate;
    end

    function refresh_status()
        orange = [1 0.8 0.5];  green = [0.8 0.95 0.8];  grey = [0.92 0.92 0.92];
        setst(U.st_rev, ['rev ' ifc(isempty(S.rev), '?', S.rev)], grey);
        setst(U.st_gain, sprintf('gain %g', S.gain), grey);
        setst(U.st_rmin, sprintf('rmin %g', S.rmin), grey);
        setst(U.st_thr, sprintf('thr %g', S.thr), grey);
        setst(U.st_drops, sprintf('I2S rơi %g', S.drops), ifc(S.drops > 0, [1 0.7 0.7], grey));
        setst(U.st_cfo, sprintf('CFO %+.2f', S.cfo), grey);
        setst(U.st_sync, sprintf('sync %g', S.sync), grey);
        setst(U.st_agc, ['AGC ' onoff(S.agc)], ifc(S.agc == 1, orange, green));
        fs = fec_name(S.fec, true);
        if S.soft == 1, fs = [fs ' · mềm']; elseif S.pl == 4, fs = [fs ' · cứng (PL rev 4)']; end     % rev 4.0
        if S.rx2 == 1, fs = [fs ' + RX2']; end                                                               % rev 4.1
        setst(U.st_fec, fs, ifc(S.fec == 1 || S.fec == 2, green, orange));
        setst(U.st_test, ['test ' onoff(S.test)], ifc(S.test == 1, green, grey));
        setst(U.st_nb, ['nb ' onoff(S.nb)], ifc(S.nb == 1, green, orange));
        setst(U.st_ltf, sprintf('ltf %g', S.ltf), ifc(S.ltf == 0, green, orange));
        setst(U.st_ch, ['kênh ' ifc(isempty(S.ch), '?', S.ch)], ifc(strcmp(S.ch, 'R'), orange, green));
        setst(U.st_verbose, ['verbose ' onoff(S.verbose)], grey);
        U.cb_agc.Value = S.agc == 1;  if any(S.fec == [0 1 2]), U.cb_fec.Value = S.fec; end,  U.cb_test.Value = S.test == 1;
        U.cb_nb.Value = S.nb == 1;  U.cb_v.Value = S.verbose == 1;
        U.cb_soft.Value = S.soft == 1;  U.cb_clamp.Value = S.clamp == 1;
        U.cb_rx2.Value = S.rx2 == 1;  U.cb_comb.Value = S.comb == 1;
        if any(S.ltf == [0 4 8]), U.dd_ltf.Value = sprintf('%d', S.ltf); end
        if ~isempty(S.ch), U.dd_ch.Value = S.ch; end
        sync_field(U.e_rmin, S.rmin);  sync_field(U.e_thr, S.thr);
    end
    function sync_field(ef, x)                       % ghi de bang gia tri board bao, bo danh dau vang
        if isnan(x), return; end
        ef.Value = x;  ef.FontColor = [0 0 0];  ef.BackgroundColor = [1 1 1];
    end
    function mark_edit(ef, fld)
        if isnan(S.(fld)) || ef.Value ~= S.(fld), ef.BackgroundColor = [1 1 0.6]; else, ef.BackgroundColor = [1 1 1]; end
    end
    function setst(lb, txt, col)
        lb.Text = txt;  lb.BackgroundColor = col;
    end
    function s = onoff(x)
        if isnan(x), s = '?'; elseif x, s = 'bật'; else, s = 'tắt'; end
    end

    function ulog(ln)
        uart{end + 1, 1} = ln;
        if numel(uart) > NUART, uart = uart(end - NUART + 1:end); end
        uart_dirty = true;
    end

    function d = is_done()
        d = REPLAY && rp.done && isempty(ana_q) && ~dmp.active;
    end
    function sel_tab(name)
        switch lower(name(1))
            case 'k', U.tg.SelectedTab = U.tabF;
            case 't', U.tg.SelectedTab = U.tabT;
            case 'd', U.tg.SelectedTab = U.tabD;
            case 'p', U.tg.SelectedTab = U.tabP;
        end
        redraw();  drawnow;
    end
    function st = get_state()
        st = struct('S', S, 'run', run, 'tone', tone, 'dumps', D, 'busy', busy, 'nrun', nrun, 'sessdir', sessdir, ...
                    'uart', {uart}, 'frames_tile', U.f_ok.Text, 'cnt', U.f_cnt.Text, 'alt', alt, 'rounds', altr, ...
                    'acc_n', size(acc.rows, 1), 'sig', sig, 'xs_busy', ~isempty(xs), 'nq', numel(ana_q), ...
                    'tab', U.tg.SelectedTab.Title, 'mode', U.mode.Text, 'dinfo', U.d_info.Text, 'preset', PRESET);
    end

    function on_close()
        alt.on = false;
        try
            if strcmp(busy, 'g') || strcmp(busy, 'm'), raw_send('x'); pause(0.3); end
            finalize_run();
            if tone.active, end_tone(); end
            stop(tmr);  delete(tmr);
        catch
        end
        if ~isempty(xs), try, xsct_get_raw('cancel', xs); catch, end, end
        on_play_stop();
        if ~isempty(sp), try, delete(sp); catch, end, end
        for f = [fid_uart fid_fr fid_tone], if f > 0, try, fclose(f); catch, end, end, end
        delete(U.fig);
    end
end

function y = ifc(c, a, b)
if c, y = a; else, y = b; end
end

function [s, rest] = utf8_split(b)
% giai ma UTF-8 cac byte da nhan; byte cuoi thuoc ky tu nhieu byte chua du -> rest (ghep vao lan doc sau)
rest = uint8([]);  n = numel(b);
i = n;
while i >= 1 && i > n - 3 && bitand(b(i), 192) == 128, i = i - 1; end      % lui qua byte noi tiep 10xxxxxx
if i >= 1 && b(i) >= 192
    need = 2 + (b(i) >= 224) + (b(i) >= 240);
    if n - i + 1 < need, rest = b(i:end);  b = b(1:i - 1); end
end
if isempty(b), s = ''; else, s = native2unicode(b, 'UTF-8'); end
s = s(:).';
end

function [s, fixed] = fix_double_utf8(s)
% dong bi ma hoa hai lan (byte UTF-8 doc thanh tung ky tu Latin-1 roi ghi lai bang UTF-8, vd "Nguyá»n"):
% moi ky tu < 256 va day byte do la UTF-8 hop le co ky tu nhieu byte -> giai ma lai
fixed = false;
if isempty(s) || ~any(s >= 194 & s <= 244) || any(s > 255), return; end
b = uint8(s);
t = native2unicode(b, 'UTF-8');
% van ban moi khung (100 byte) bi cat giua ky tu nhieu byte -> vai byte do dang o hai dau chuoi (U+FFFD):
% chap nhan khi co ky tu nhieu byte giai ma dung va chi vai byte hong (dong Latin-1 that, vd "trên", toan byte hong)
nok = sum(t > 127 & t ~= 65533);  nbad = sum(t == 65533);
if nok == 0 || nbad > 6 || nbad > nok || numel(t) >= numel(s), return; end
s = t(:).';  fixed = true;
end

function s = fec_name(f, long)
% loai khung theo so fec cua app: 0 khong ma, 1 FEC, 2 REP2 (rev 3.9)
if nargin < 2, long = false; end
if isnan(f), s = ifc_s(long, 'FEC ?', '?');
elseif f == 2, s = 'REP2';  if long, s = 'FEC REP2'; end
elseif f == 1, s = 'FEC';   if long, s = 'FEC ON'; end
else,          s = ifc_s(long, 'FEC off', 'không mã');
end
end
function s = ifc_s(c, a, b), if c, s = a; else, s = b; end, end

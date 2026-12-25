function G = parse_g_uart(txt, G)
% PARSE_G_UART  Doc UART cua mot luot lenh g (app rev 3.x ... 4.3): dung chung cho rx_log('g') va chay kho test_rx2.m.
%   G = parse_g_uart(txt)       txt: chuoi UART (nhieu dong) hoac cell cac dong
%   G = parse_g_uart(txt, G)    doc tiep: them vao G cua lan goi truoc (rx_log goi voi tung dot dong moi nhan)
%   G.rows    khung cua PL, moi dong [t_ms seq crc_ok cfo_hz bit_err bytes raw_err erased] (dong F, hoac [OK ]/[BAD]).
%             raw_err = bit kenh sai (REP2 cung: erased + 2 x fixed; khung mem, bytes 1792: fixed), erased = NaN tru
%             khung REP2 (rev 3.9; khung mem: bit ma |lambda1 + lambda2| <= 2)
%   G.xrows   khung cua RX2 (app rev 4.1), moi dong 12 cot nhu dong X:
%             [t_ms seq ok cfo_hz bit_err M chan_err snr_db type how ncomb ms]
%             Che do van ban khong co dong X: khung "[OK ] ... bytes 0 ... rx2" (chi in khi PL khong co khung do) vao
%             day voi ok = 1, chan_err = fixed, bit_err / M / snr_db / how / ms = NaN; KHONG vao G.rows.
%             xrows theo thu tu nhan, khong theo t_ms cua PL (RX2 ra cham hon PL toi khoang 1 s)
%   G.summary dong dung g: .ok .bad .detected .demapped .drops ([] = khong co), .ber .chber (dong test: / fec:),
%             .soft .hard .dec_avg .dec_max (rev 4.0, NaN o app cu)
%             .rx2_n .rx2_ok .rx2_only .rx2_comb .rx2_avg .rx2_max .rx2_overrun (dong "rx2: ...", rev 4.1; NaN o app cu)
%   G.rx2_note  cac dong "# RX2 ..." bao RX2 khong chay / dung giua chung (cell)
%   parse_g_uart({}) tra ve cau truc rong.
if nargin < 2 || isempty(G)
    G = struct('rows', zeros(0, 8), 'xrows', zeros(0, 12), 'summary', struct('ok', [], 'bad', [], 'detected', [], ...
               'demapped', [], 'drops', [], 'ber', NaN, 'chber', NaN, 'soft', NaN, 'hard', NaN, 'dec_avg', NaN, ...
               'dec_max', NaN, 'rx2_n', NaN, 'rx2_ok', NaN, 'rx2_only', NaN, 'rx2_comb', NaN, 'rx2_avg', NaN, ...
               'rx2_max', NaN, 'rx2_overrun', NaN), 'rx2_note', {{}}, 'mode', NaN);
end
if ~iscell(txt), txt = regexp(char(txt), '\r?\n', 'split'); end
for i = 1:numel(txt)
    [k, x] = app_parse_line(txt{i});
    switch k
        case 'frame'
            if x.rx2
                ty = find(strcmp(x.ftype, {'FEC', 'REP2'}));
                if isempty(ty), ty = G.mode; end            % khong ghi loai = loai dang chon tren board (dau lenh g)
                G.xrows(end + 1, :) = [x.row(1:2), x.row(3), x.row(4), NaN, NaN, x.fixed, NaN, ty, NaN, x.ncomb, NaN];
            else
                G.rows(end + 1, :) = [x.row, x.erased];
            end
        case 'xrow',   G.xrows(end + 1, :) = x.row;
        case 'fec_on', G.mode = x.mode;
        case 'stopped'
            for f = {'ok', 'bad', 'detected', 'demapped', 'drops', 'soft', 'hard', 'dec_avg', 'dec_max'}
                G.summary.(f{1}) = x.(f{1});
            end
        case 'test',   G.summary.ber = x.ber;
        case 'fec',    G.summary.chber = x.chber;
        case 'rx2_stop'
            for f = fieldnames(x).', G.summary.(['rx2_' f{1}]) = x.(f{1}); end
        case 'rx2_note'
            if any(strcmp(x.what, {'off', 'stopped'})), G.rx2_note{end + 1} = txt{i}; end
    end
end
end

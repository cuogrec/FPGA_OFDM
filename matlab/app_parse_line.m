function [kind, v] = app_parse_line(ln)
% APP_PARSE_LINE  Nhan dang MOT dong UART cua app ZCU104 (sw/ofdm33_app.c rev 3.9 ... 4.3) -> loai + truong.
%   [kind, v] = app_parse_line(ln)        (ln: mot dong, da bo CR/LF)
%   Dung chung cho parse_g_uart.m (rx_log.m, test_rx2.m), board_status.m va ofdm33_gui.m.
%   Dinh dang lay tu printf trong ofdm33_app.c rev 3.9:
%     'frame'     F,<t_ms>,<seq>,<crc_ok>,<cfo_hz>,<bit_err>,<bytes>,<raw_err>[,<erased>]   (lenh g, che do test k;
%                   truong 9 <erased> chi co o khung REP2, rev 3.9)
%                 [OK ] t <t> ms seq <s>/<n> len <len> CFO <cfo> Hz bytes <b>[  "<text>"][  fixed <n>][  erased <n>]
%                   [  (FEC frame) | (uncoded frame) | (REP2 frame)]   (erased: khung REP2, rev 3.9)
%                   (gon: khong co text, seq/len = 0 khi CRC sai; verbose 'v': co "text", so can le)
%                 v.row = [t_ms seq crc_ok cfo bit_err bytes raw_err] dung nhu rx_log cu (NaN neu khong co);
%                   raw_err = so bit KENH sai uoc luong: khong ma = bit_err, FEC = bit da sua, REP2 = erased + 2 x fixed
%                   (moi bit xoa = 1 ban sao sai, moi bit sua = ca 2 ban sai) -> classify_frames (> 200 = bat nham),
%                   build_dataset.py (ch_ber = raw_err / 1792), test_a1 ... dung chung mot nghia,
%                 v.fixed (bit kenh da sua, FEC / REP2; NaN), v.erased (bit ma bi xoa, REP2; NaN), v.text, v.len,
%                 v.nfr, v.ftype ('' / 'FEC' / 'uncoded' / 'REP2'; '' = dung loai dang chon tren board,
%                 rieng dong co "erased" luon la 'REP2')
%                 rev 4.0: v.soft = true khi khung MEM (bytes = 1792, bitstream rev 5 soft_en); v.path = 'soft' |
%                   'hard' (tag cuoi dong [OK ]/[BAD] cua khung mem; '' neu khong co -- dong F khong co tag).
%                   Khung mem: fixed = bit kenh sai (so voi tu ma ma hoa lai, REP2 dem ca hai ban sao) nen
%                   raw_err = fixed (KHONG cong erased); erased (REP2) = bit ma co |lambda1 + lambda2| <= 2
%                 rev 4.1: tag cuoi dong "  rx2[ x<k>]" = khung van ban do bo thu thu hai (RX2) giai, PL khong co
%                   (bytes 0): v.rx2 = true, v.ncomb = k (so lan phat da cong; 1 neu khong ghi). Khung PL:
%                   v.rx2 = false, v.ncomb = NaN. fixed cua khung RX2 = so bit kenh sai / 1792
%     'xrow'      X,<t_ms>,<seq>,<ok>,<cfo_hz>,<bit_err>,<M>,<chan_err>,<snr_db>,<type>,<how>,<ncomb>,<ms>
%                   (lenh g, che do test k, rev 4.1: moi khung RX2 tim duoc)  -> v.row (1 x 12, dung thu tu nay);
%                   khung hong: seq, bit_err, chan_err = -1. type 1 FEC / 2 REP2; ms = thoi gian giai ca khung
%     'xhdr'      X,t_ms,seq,ok,...
%     'rx2_stop'  rx2: <n> frames, <ok> OK (<a> missed by the PL path, <c> by combining) | packet avg <x> ms,
%                   max <y> ms | overrun <o>   -> .n .ok .only .comb .avg .max .overrun   (dong dung g, rev 4.1)
%     'rx2_note'  # rx2: init <n> ms -> .what 'init' .val  |  # RX2 is off in this run: it needs ltf 0 (now <l>)
%                   -> 'off' .val = l  |  # RX2 stopped: no raw samples -> 'stopped'
%                   |  # rx2 bad frame t ... (verbose) -> 'bad' .val = t (ms)
%     'fhdr'      F,t_ms,seq,crc_ok,cfo_hz,bit_err,bytes,raw_err
%     'recv'      Receiving... (any key = stop)  rmin <r>  gain_shift <g>[  TEST MODE]   -> .rmin .gain .test
%     'fec_on'    FEC ON (rate 1/2, Viterbi)  -> .mode = 1  |  FEC REP2 (rate 1/2 + x2 ...) -> .mode = 2 (rev 3.9)
%     'msg'       >>> message complete (<n> frames): <text>        -> .n .text
%     'msg_rep'   >>> message repeated (<k>), same as above        -> .k
%     'stopped'   stopped: <ok> OK, <bad> CRC errors | detected <d>, demapped <m>, I2S drops <i>
%                   [| soft <s>, hard <h> | decode avg <a> ms, max <x> ms]   (rev 4.0; .soft .hard .dec_avg .dec_max, NaN cu)
%     'soft_on'   SOFT ON (8-bit lambda, soft Viterbi[, clamp 4 x median], hard fallback)  -> .clamp  (dau lenh g, rev 4.0)
%     'pl_nosoft' # PL without soft output (...)   (app 4.0 tren bitstream rev 4: chi quyet dinh cung)
%     'test'      test: <e> bit errors / <b> bits, BER <x>, frames with errors <fe> of <f>
%     'fec'       fec: <e> channel bit errors corrected / <b> coded bits, channel BER <x>
%     'level'     level: last peak <p>, max <m> of <fs>, crest <c> | gain_shift <g>, rmin <r>, auto on|off, <n> gain change(s)
%     'clip'      # CLIP: input saturates (peak <p>, limit <l>): ...
%     'agc'       # AGC gain_shift <g0> to <g1> (peak <p> of <fs>, crest <c>)
%     'rmin_chg'  # rmin <r0> to <r1> (<why>, Rn <x>, Rs <y>)
%     'status1'   sync frames <s>, demap frames <d>, I2S drops <i>, last CFO <c> Hz
%     'status'    gain_shift <g>  ch L|R  sync_en <e>  thr <t> (<f>)  toffs <o>  bb_shift <b>  rmin <r>  test <k>
%                 fec <e>  agc <a>  nb <n>  ltf <l>  verbose <v>  [soft <s>  clamp <c>  pl <5|4>  [rx2 <r>  comb <c>]]
%                 (truong thieu o app cu -> NaN; soft / clamp / pl: rev 4.0, pl 5 = bitstream co ngo ra mem;
%                 rx2 / comb: rev 4.1)
%     'noise'     Noise: rms <x> LSB, peak <p>, R_noise <R> -> rmin = <r> (8x)
%     'tone'      Tone: |bb| <a> LSB (peak <p>), ADC ~ <d> dBFS (+/-3 dB), offset <df> Hz (<ppm> ppm)   (lenh l)
%     'mon_start' Monitor tone (any key stops). ...          'mon_stop'  monitor stopped (<n> lines)
%     'M'         M,<k>,<f_Hz>,<dBFS>,<|bb|>,<peak>,<coh>    -> .row (1 x 6)
%     'rawbegin'  RAW_BEGIN <n>      'rawend'  RAW_END      'xsct_alt'  XSCT alternative: mrd ... <addr> <n>
%     'rawmem'    RAWMEM 0x<addr> <n>   -> .addr (chuoi) .n          (lenh D, rev 3.8)
%     'gain_cmd'  gain_shift <g>  (rmin -> <r>)                       (lenh + / -)
%     'set'       ket qua lenh bat/tat: .field = 'agc'|'fec'|'test'|'nb'|'ltf'|'verbose'|'ch'|'soft'|'clamp'|'pl'|'rx2'|'comb', .value
%                 (fec: 0 off / 1 ON / 2 REP2 -- rev 3.9 'e' quay vong 0 -> 1 -> 2; rev 4.0: 'S' -> soft 0/1,
%                 'K' -> clamp 0/1, 'S' tren bitstream rev 4 -> field 'pl' value 4 ("PL khong ho tro");
%                 rev 4.1: 'R' -> rx2 0/1 ("RX2 ON (...)" cung in o dau lenh g), 'C' -> comb 0/1)
%     'banner'    OFDM33 RX app rev <x> (...)   -> .rev   (chi in luc khoi dong board, lenh h KHONG in rev)
%     'help_hdr'  --- OFDM 33 kHz RX (ZCU104) ---   (dau bang help cua lenh h)
%     'help'      dong help " <phim> <mo ta>"  -> .key   (D: rev 3.8, v: >= 3.6, f: >= 3.5, a: >= 3.2)
%     'prompt_num' <cau hoi> [<mac dinh>]: <so da go>  -> .label .def .val (NaN neu chua go)
%     'echo'      ky tu lenh app in lai sau dau nhac ("> g" hoac "g")  -> .cmd
%     'tone_hint' "  -> too hot ..." / "  -> weak ..." / "  -> level OK" sau lenh l  -> .state 'too hot'|'weak'|'ok'
%     'prompt'    "> " (dau nhac trong)      'other' / 'empty'
v = struct();
ln = char(ln);
if isempty(ln), kind = 'empty'; return; end
c1 = ln(1);

% ---------------- dong khung (nhieu nhat) ----------------
if c1 == 'F' && numel(ln) > 2 && ln(2) == ','
    if strncmp(ln, 'F,t_ms', 6), kind = 'fhdr'; return; end
    x = sscanf(ln(3:end), '%f,%f,%f,%f,%f,%f,%f,%f');
    kind = 'other';
    if numel(x) >= 6 && numel(x) <= 8
        if numel(x) == 6, x = [x; x(5)]; end
        er = NaN;  ft = '';
        fx = x(7);
        sf = x(6) == 1792;                                   % rev 4.0: khung mem (1792 byte lambda)
        if numel(x) == 8
            er = x(8);  x = x(1:7);  ft = 'REP2';
            if ~sf, x(7) = er + 2 * fx; end                  % cung: bit kenh sai = xoa + 2 x sua; mem: = fixed
        end
        kind = 'frame';
        v = struct('row', x.', 'fixed', fx, 'text', '', 'len', NaN, 'nfr', NaN, 'ftype', ft, 'erased', er, ...
                   'soft', sf, 'path', '', 'rx2', false, 'ncomb', NaN);
    end
    return;
end
if c1 == 'X' && numel(ln) > 2 && ln(2) == ','                % rev 4.1: khung cua RX2 (che do test)
    if strncmp(ln, 'X,t_ms', 6), kind = 'xhdr'; return; end
    x = sscanf(ln(3:end), '%f,%f,%f,%f,%f,%f,%f,%f,%f,%f,%f,%f');
    if numel(x) == 12, kind = 'xrow';  v.row = x.'; else, kind = 'other'; end
    return;
end
if c1 == '['
    t = regexp(ln, '^\[(OK |BAD)\] t\s+(\d+) ms seq\s+(\d+)/(\d+) len\s+(\d+) CFO\s+([-+.\d]+) Hz\s+bytes (\d+)(.*)$', ...
               'tokens', 'once');
    if isempty(t), kind = 'other'; return; end
    kind = 'frame';
    rest = t{8};  fx = NaN;  er = NaN;  ft = '';  txt = '';  pth = '';  r2 = false;  nc = NaN;
    t2 = regexp(rest, '\s+rx2( x\d+)?\s*$', 'tokens', 'once');             % rev 4.1: khung do RX2 giai
    if ~isempty(t2)
        r2 = true;  nc = 1;  if ~isempty(t2{1}), nc = str2double(t2{1}(3:end)); end
        rest = regexprep(rest, '\s+rx2( x\d+)?\s*$', '');
    end
    tp = regexp(rest, '\s+(soft|hard)\s*$', 'tokens', 'once');          % rev 4.0: tag khung mem
    if ~isempty(tp), pth = tp{1};  rest = regexprep(rest, '\s+(soft|hard)\s*$', ''); end
    tf = regexp(rest, '\s+\((FEC|uncoded|REP2) frame\)\s*$', 'tokens', 'once');
    if ~isempty(tf), ft = tf{1};  rest = regexprep(rest, '\s+\((FEC|uncoded|REP2) frame\)\s*$', ''); end
    te = regexp(rest, '\s+erased (\d+)\s*$', 'tokens', 'once');
    if ~isempty(te), er = str2double(te{1});  ft = 'REP2';  rest = regexprep(rest, '\s+erased \d+\s*$', ''); end
    tx = regexp(rest, '\s+fixed (\d+)\s*$', 'tokens', 'once');
    if ~isempty(tx), fx = str2double(tx{1});  rest = regexprep(rest, '\s+fixed \d+\s*$', ''); end
    tq = regexp(rest, '^\s+"(.*)"\s*$', 'tokens', 'once');
    if ~isempty(tq), txt = tq{1}; end
    v = struct('row', [str2double(t{2}), str2double(t{3}), strcmp(t{1}, 'OK '), str2double(t{6}), NaN, ...
                       str2double(t{7}), NaN], ...
               'fixed', fx, 'text', txt, 'len', str2double(t{5}), 'nfr', str2double(t{4}), 'ftype', ft, 'erased', er, ...
               'soft', str2double(t{7}) == 1792, 'path', pth, 'rx2', r2, 'ncomb', nc);
    return;
end
if c1 == 'M' && numel(ln) > 2 && ln(2) == ','
    x = sscanf(ln(3:end), '%f,%f,%f,%f,%f,%f');
    if numel(x) == 6, kind = 'M'; v.row = x.'; else, kind = 'other'; end
    return;
end

% ---------------- dau nhac / ky tu lenh ----------------
s = regexprep(ln, '\s+$', '');
if strcmp(s, '>'), kind = 'prompt'; return; end
t = regexp(s, '^(?:> )*([\x21-\x7e])$', 'tokens', 'once');
if ~isempty(t) && (numel(s) == 1 || strncmp(s, '> ', 2))
    kind = 'echo';  v.cmd = t{1};  return;
end
t = regexp(ln, '^(.*\S) \[(-?\d+)\]: ?(-?\d*)\s*$', 'tokens', 'once');
if ~isempty(t)
    kind = 'prompt_num';  v.label = t{1};  v.def = str2double(t{2});  v.val = str2double(t{3});
    return;
end

% ---------------- cac dong co dinh ----------------
kind = 'other';
if strncmp(ln, 'Receiving...', 12)
    kind = 'recv';
    v.rmin = tokn(ln, 'rmin (\d+)');  v.gain = tokn(ln, 'gain_shift (\d+)');
    v.test = double(~isempty(strfind(ln, 'TEST MODE')));
elseif strncmp(ln, 'FEC ON (rate', 12)
    kind = 'fec_on';  v.mode = 1;
elseif strncmp(ln, 'FEC REP2 (rate', 14)
    kind = 'fec_on';  v.mode = 2;
elseif strncmp(ln, 'SOFT ON (', 9)
    kind = 'soft_on';  v.clamp = double(~isempty(strfind(ln, 'clamp')));
elseif strncmp(ln, '# PL without soft', 17)
    kind = 'pl_nosoft';
elseif strncmp(ln, 'rx2:', 4)
    t = regexp(ln, ['^rx2: (\d+) frames, (\d+) OK \((\d+) missed by the PL path, (\d+) by combining\) \| ' ...
                    'packet avg ([\d.]+) ms, max ([\d.]+) ms \| overrun (\d+)'], 'tokens', 'once');
    if ~isempty(t)
        x = str2double(t);  kind = 'rx2_stop';
        v = struct('n', x(1), 'ok', x(2), 'only', x(3), 'comb', x(4), 'avg', x(5), 'max', x(6), 'overrun', x(7));
    end
elseif strncmp(ln, 'RX2 combining ', 14)
    kind = 'set';  v.field = 'comb';  v.value = double(strncmp(ln, 'RX2 combining ON', 16));
elseif strncmp(ln, 'RX2 ON', 6) || strncmp(ln, 'RX2 off', 7)
    kind = 'set';  v.field = 'rx2';  v.value = double(strncmp(ln, 'RX2 ON', 6));
elseif strncmp(ln, '# rx2: init', 11)
    kind = 'rx2_note';  v.what = 'init';  v.val = tokn(ln, 'init (\d+) ms');
elseif strncmp(ln, '# RX2 is off', 12)
    kind = 'rx2_note';  v.what = 'off';  v.val = tokn(ln, 'now (\d+)');
elseif strncmp(ln, '# RX2 stopped', 13)
    kind = 'rx2_note';  v.what = 'stopped';  v.val = NaN;
elseif strncmp(ln, '# rx2 bad frame', 15)
    kind = 'rx2_note';  v.what = 'bad';  v.val = tokn(ln, ' t (\d+) ms');
elseif strncmp(ln, '>>> message complete', 20)
    t = regexp(ln, '^>>> message complete \((\d+) frames\): (.*)$', 'tokens', 'once');
    if ~isempty(t), kind = 'msg';  v.n = str2double(t{1});  v.text = t{2}; end
elseif strncmp(ln, '>>> message repeated', 20)
    kind = 'msg_rep';  v.k = tokn(ln, 'repeated \((\d+)\)');
elseif strncmp(ln, 'stopped:', 8)
    t = regexp(ln, '(\d+) OK, (\d+) CRC errors \| detected (\d+), demapped (\d+), I2S drops (\d+)', 'tokens', 'once');
    if ~isempty(t)
        x = str2double(t);  kind = 'stopped';
        v = struct('ok', x(1), 'bad', x(2), 'detected', x(3), 'demapped', x(4), 'drops', x(5), ...
                   'soft', NaN, 'hard', NaN, 'dec_avg', NaN, 'dec_max', NaN);
        t = regexp(ln, '\| soft (\d+), hard (\d+) \| decode avg ([\d.]+) ms, max ([\d.]+) ms', 'tokens', 'once');
        if ~isempty(t), x = str2double(t);  v.soft = x(1);  v.hard = x(2);  v.dec_avg = x(3);  v.dec_max = x(4); end
    end
elseif strncmp(ln, 'test:', 5)
    t = regexp(ln, 'test: (\d+) bit errors / (\d+) bits, BER ([-+.\deE]+), frames with errors (\d+) of (\d+)', 'tokens', 'once');
    if isempty(t), t = regexp(ln, 'test: (\d+) bit errors / (\d+) bits', 'tokens', 'once'); end
    if ~isempty(t)
        kind = 'test';  v.berr = str2double(t{1});  v.bits = str2double(t{2});  v.ber = v.berr / v.bits;
    end
elseif strncmp(ln, 'fec:', 4)
    t = regexp(ln, 'fec: (\d+) channel bit errors corrected / (\d+) coded bits', 'tokens', 'once');
    if ~isempty(t), kind = 'fec';  v.rawerr = str2double(t{1});  v.rawbits = str2double(t{2});  v.chber = v.rawerr / v.rawbits; end
elseif strncmp(ln, 'level:', 6)
    t = regexp(ln, 'level: last peak ([\d.]+), max ([\d.]+) of ([\d.]+), crest ([\d.]+) \| gain_shift (\d+), rmin (\d+), auto (\w+), (\d+) gain', 'tokens', 'once');
    if ~isempty(t)
        kind = 'level';  x = str2double(t([1:6 8]));
        v = struct('pk_last', x(1), 'pk_max', x(2), 'fs', x(3), 'crest', x(4), 'gain', x(5), 'rmin', x(6), ...
                   'auto', strcmp(t{7}, 'on'), 'nchg', x(7));
    end
elseif strncmp(ln, '# CLIP', 6)
    kind = 'clip';  v.pk = tokn(ln, 'peak ([\d.]+)');  v.limit = tokn(ln, 'limit ([\d.]+)');
elseif strncmp(ln, '# AGC gain_shift', 16)
    t = regexp(ln, 'gain_shift (\d+) to (\d+) \(peak ([\d.]+) of ([\d.]+), crest ([\d.]+)', 'tokens', 'once');
    if ~isempty(t), kind = 'agc';  x = str2double(t);  v = struct('g0', x(1), 'g1', x(2), 'pk', x(3), 'fs', x(4), 'crest', x(5)); end
elseif strncmp(ln, '# rmin', 6)
    t = regexp(ln, '# rmin (\d+) to (\d+) \(([^,]*)', 'tokens', 'once');
    if ~isempty(t), kind = 'rmin_chg';  v.r0 = str2double(t{1});  v.r1 = str2double(t{2});  v.why = t{3}; end
elseif strncmp(ln, 'sync frames', 11)
    t = regexp(ln, 'sync frames (\d+), demap frames (\d+), I2S drops (\d+), last CFO ([-+.\d]+) Hz', 'tokens', 'once');
    if ~isempty(t), kind = 'status1';  x = str2double(t);  v = struct('sync', x(1), 'demap', x(2), 'drops', x(3), 'cfo', x(4)); end
elseif ~isempty(strfind(ln, 'gain_shift')) && ~isempty(strfind(ln, 'sync_en'))
    kind = 'status';
    v.gain = tokn(ln, 'gain_shift (\d+)');  v.ch = toks(ln, 'ch ([LR])');  v.sync_en = tokn(ln, 'sync_en (\d)');
    v.thr = tokn(ln, 'thr (\d+)');  v.toffs = tokn(ln, 'toffs (-?\d+)');  v.bb_shift = tokn(ln, 'bb_shift (\d+)');
    v.rmin = tokn(ln, 'rmin (\d+)');  v.test = tokn(ln, 'test (\d)');  v.fec = tokn(ln, 'fec (\d)');
    v.agc = tokn(ln, 'agc (\d)');  v.nb = tokn(ln, 'nb (\d)');  v.ltf = tokn(ln, 'ltf (\d+)');
    v.verbose = tokn(ln, 'verbose (\d)');
    v.soft = tokn(ln, '  soft (\d)');  v.clamp = tokn(ln, 'clamp (\d)');  v.pl = tokn(ln, '  pl (\d)');
    v.rx2 = tokn(ln, '  rx2 (\d)');  v.comb = tokn(ln, '  comb (\d)');           % rev 4.1
elseif strncmp(ln, 'gain_shift', 10) && ~isempty(strfind(ln, '(rmin ->'))
    kind = 'gain_cmd';  v.gain = tokn(ln, 'gain_shift (\d+)');  v.rmin = tokn(ln, 'rmin -> (\d+)');
elseif strncmp(ln, 'Noise:', 6)
    t = regexp(ln, 'rms ([\d.]+) LSB, peak ([\d.]+), R_noise ([\d.]+) -> rmin = (\d+)', 'tokens', 'once');
    if ~isempty(t), kind = 'noise';  x = str2double(t);  v = struct('rms', x(1), 'peak', x(2), 'Rn', x(3), 'rmin', x(4)); end
elseif strncmp(ln, 'Tone:', 5)
    t = regexp(ln, '\|bb\| ([\d.]+) LSB \(peak ([\d.]+)\), ADC ~ ([-\d.]+) dBFS.*offset ([-+.\d]+) Hz \(([-+\d.]+) ppm', 'tokens', 'once');
    if ~isempty(t), kind = 'tone';  x = str2double(t);  v = struct('bb', x(1), 'peak', x(2), 'dbfs', x(3), 'df', x(4), 'ppm', x(5)); end
elseif strncmp(ln, 'Monitor tone', 12)
    kind = 'mon_start';
elseif strncmp(ln, 'monitor stopped', 15)
    kind = 'mon_stop';  v.n = tokn(ln, '\((\d+) lines');
elseif strncmp(ln, 'RAW_BEGIN', 9)
    kind = 'rawbegin';  v.n = tokn(ln, 'RAW_BEGIN (\d+)');
elseif strncmp(ln, 'RAW_END', 7)
    kind = 'rawend';
elseif strncmp(ln, 'RAWMEM', 6)
    t = regexp(ln, 'RAWMEM (0x[0-9a-fA-F]+) (\d+)', 'tokens', 'once');
    if ~isempty(t), kind = 'rawmem';  v.addr = t{1};  v.n = str2double(t{2}); end
elseif strncmp(ln, 'XSCT alternative', 16)
    kind = 'xsct_alt';
elseif strncmp(ln, 'auto level', 10)
    kind = 'set';  v.field = 'agc';  v.value = double(~isempty(regexp(ln, '^auto level ON', 'once')));
elseif strncmp(ln, 'FEC ON (MATLAB', 14) || strncmp(ln, 'FEC off', 7) || strncmp(ln, 'FEC REP2 (MATLAB', 16)
    kind = 'set';  v.field = 'fec';  v.value = double(strncmp(ln, 'FEC ON', 6)) + 2 * strncmp(ln, 'FEC REP2', 8);
elseif strncmp(ln, 'test mode', 9)
    kind = 'set';  v.field = 'test';  v.value = double(strncmp(ln, 'test mode ON', 12));
elseif strncmp(ln, 'narrow-band rejection', 21)
    kind = 'set';  v.field = 'nb';  v.value = double(~isempty(strfind(ln, 'rejection ON')));
elseif strncmp(ln, 'LTF repeat', 10) && ~isempty(regexp(ln, '^LTF repeat \d', 'once'))
    kind = 'set';  v.field = 'ltf';  v.value = tokn(ln, 'LTF repeat (\d+)');
elseif strncmp(ln, 'display in ''g''', 14)
    kind = 'set';  v.field = 'verbose';  v.value = double(~isempty(strfind(ln, 'VERBOSE')));
elseif strncmp(ln, 'soft mode: PL khong ho tro', 26)
    kind = 'set';  v.field = 'pl';  v.value = 4;
elseif strncmp(ln, 'soft mode ', 10)
    kind = 'set';  v.field = 'soft';  v.value = double(strncmp(ln, 'soft mode ON', 12));
elseif strncmp(ln, 'soft clamp ', 11)
    kind = 'set';  v.field = 'clamp';  v.value = double(strncmp(ln, 'soft clamp ON', 13));
elseif strncmp(ln, 'ADC channel', 11)
    kind = 'set';  v.field = 'ch';  v.value = toks(ln, 'channel ([LR])');
elseif ~isempty(strfind(ln, 'OFDM33 RX app rev'))
    kind = 'banner';  v.rev = toks(ln, 'app rev ([\d.]+)');
elseif strncmp(ln, '--- OFDM 33 kHz RX', 18)
    kind = 'help_hdr';
elseif ~isempty(regexp(ln, '^ [A-Za-z+] [a-z(/]', 'once')) || strncmp(ln, ' C RX2 ', 7)
    kind = 'help';  v.key = ln(2);
elseif strncmp(ln, '  -> too hot', 12) || strncmp(ln, '  -> weak', 9) || strncmp(ln, '  -> level OK', 13)
    kind = 'tone_hint';  v.state = regexprep(regexprep(strtrim(ln), '^-> (too hot|weak|level OK).*$', '$1'), 'level OK', 'ok');
end
end

function x = tokn(s, pat)
t = regexp(s, pat, 'tokens', 'once');
if isempty(t), x = NaN; else, x = str2double(t{1}); end
end

function x = toks(s, pat)
t = regexp(s, pat, 'tokens', 'once');
if isempty(t), x = ''; else, x = t{1}; end
end

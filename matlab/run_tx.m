%% ======================================================================
%  run_tx.m -- BO PHAT OFDM 33 kHz (MATLAB -> Focusrite Solo Gen 3 -> BII-7511H)
%  Sua cac dong trong muc THIET LAP roi bam Run. Moi lan chay:
%    1) tao khung tu van ban  2) ghi WAV  3) (tuy chon) phat qua Focusrite
%    4) (tuy chon) tu giai lai bang bo thu tham chieu de kiem tra
%  ======================================================================
clear; clc;
P = ofdm_params();

%% ---------------- THIET LAP (sua o day) ----------------
S.mode        = 'text';        % 'text' van ban | 'test' khung thu (dem bit loi) | 'tone' | 'sweep'
                               % | 'probe' vong tham do kenh 4 s (make_probe: tone + 6 chirp + 1 khung OFDM)
                               %   -> phan tich bang lake_channel; phat lap S.loop vong LIEN TUC (Inf = mai)
S.fec         = true;          % true = ma chap 1/2 + xen ke (board: lenh e -> "FEC ON"). Van ban 106 byte/khung
                               % 'rep2' = ma 1/2 + lap x2 theo tan so (ben vung, board rev 3.9: e -> "FEC REP2"),
                               %   van ban 50 byte/khung; false = khong ma (219 byte/khung)
S.test_frames = 250;            % so khung moi lan phat o che do 'test' (seq 0..49, toi da 256)
S.text        = 'Hello ZCU104! Thu nghiem OFDM thuy am 33khz, WICOMLAB E715 NGAY 18/11/2026. Có những mối quan hệ kết thúc không phải vì hết yêu, mà vì yêu đến đâu cũng không thể có 1 cái kết. Đau nhất là lúc phải tự tay buông người mình vẫn còn thương trong khi trái tim mình van xin được ở lại. Mình biết chấm dứt là đúng nhưng trong lòng chẳng có gì là nhẹ nhõm cả. Chỉ là từ hôm đó mỗi ngày đều phải học cách sống tiếp với 1 người mình vẫn còn yêu';
S.repeat      = 3;             % so lan lap lai toan bo ban tin
S.ltf_rep     = 0;             % chen lai LTF sau moi N symbol du lieu: 0 = khong (khung cu), 4 hoac 8.
                               % Board PHAI dat cung gia tri (lenh f, bitstream rev 3). Dung khi nuoc dong / di chuyen
S.gap_ms      = 50;            % khoang lang giua cac khung (ms). A8 12/11: 150/50/20 deu 100% trong xo;
                               % 50 ms -> 2,07 kbit/s chu co FEC. Moi truong lon tieng vang dai: tra ve 150
S.preroll_ms  = 300;           % im lang dau file (card am thanh khoi dong)
S.amp         = 0.9;           % bien do dinh (0..1 full scale). Tang dan neu thu yeu
S.papr_clip_db= 7;           % cat dinh baseband, vd 8 (dB tren RMS); Inf = tat
S.rep2_clip_db= 7;            % cat dinh dung khi S.fec = 'rep2' (thay S.papr_clip_db); [] = theo S.papr_clip_db.
                               %   7 dB: ben_results/peak (cung bien do dinh, kenh ho / be)
S.fc          = P.fc;          % song mang - FPGA co dinh 33 kHz, chi doi de thu nghiem
S.tone_s      = 10;            % thoi luong che do 'tone' / 'sweep' (s)
S.sweep_hz    = [25000 41000]; % dai quet cho 'sweep'
P = ofdm_params(S.ltf_rep);    % khung theo S.ltf_rep (ltf_rep = 0: giong het khung cu)

S.save_wav    = true;
S.wav_file    = 'ofdm_tx.wav';
S.play        = true;          % false = chi tao file
S.device      = 'Scarlett';   % chuoi tim trong ten thiet bi (regexp, khong phan biet hoa)
S.driver      = '';            % '' = mac dinh; 'ASIO' neu dung Audio Toolbox + Focusrite ASIO
S.use_toolbox = true;          % dung audioDeviceWriter neu co Audio Toolbox
S.out_ch      = 0;             % 0 = ca hai ngo ra (nhu cac script test_*), 1 = Output 1, 2 = Output 2. Chi phat mot ngo ra
                               %   thi yeu hon khoang 6 dB o cung S.amp (do 22/12 va 24/12, docs/MEAS_20261224_RX2.md)
S.loop        = 1;             % so lan phat lai file (Inf = lien tuc, Ctrl+C de dung)

S.selftest    = true;          % giai lai tin hieu vua tao (co nhieu + da duong) truoc khi phat
S.selftest_snr= 30;            % dB (kenh 4 tia khac nghiet; chua co FEC nen 1 bit loi = CRC loi)

%% ---------------- TAO TIN HIEU ----------------
% loai khung: 0 khong ma, 1 FEC R = 1/2, 2 rep2 (R = 1/2 + lap x2 theo tan so)
if ischar(S.fec) || isstring(S.fec)
    assert(strcmpi(S.fec, 'rep2'), 'S.fec = true | false | ''rep2''');
    ftype = 2;
else
    ftype = double(logical(S.fec));
end
if ftype == 2 && isfield(S, 'rep2_clip_db') && ~isempty(S.rep2_clip_db), S.papr_clip_db = S.rep2_clip_db; end
switch S.mode
    case 'text'
        if ftype == 2,     [pl, plinfo] = ofdm_rep2_payloads('text', S.text, P);
        elseif ftype == 1, [pl, plinfo] = ofdm_fec_payloads('text', S.text, P);
        else,              pl = ofdm_text_to_payloads(S.text, P); end
        [y, info] = ofdm_tx_signal(pl, P, S);
        fprintf('Van ban %d byte -> %d khung x %d lan = %d khung, %.2f s, khung %.0f ms, PAPR %.1f dB\n', ...
            numel(unicode2native(S.text, 'UTF-8')), size(pl,1), S.repeat, info.nframes, ...
            info.duration, info.frame_ms, info.papr_db);
    case 'test'
        if ftype == 2,     [pl, plinfo] = ofdm_rep2_payloads('test', S.test_frames, P);
        elseif ftype == 1, [pl, plinfo] = ofdm_fec_payloads('test', S.test_frames, P);
        else,              pl = ofdm_test_payloads(S.test_frames, P); end
        [y, info] = ofdm_tx_signal(pl, P, S);
        bhint = {'', ', e -> FEC ON', ', e -> FEC REP2 (rev 3.9)'};
        fprintf('Khung thu nghiem: %d khung x %d lan = %d khung, %.2f s (board: k%s roi g)\n', ...
            size(pl,1), S.repeat, info.nframes, info.duration, bhint{ftype + 1});
    case {'tone', 'sweep'}
        y = ofdm_tone(P, S);
        fprintf('%s, %.1f s, bien do %.2f\n', S.mode, S.tone_s, S.amp);
    case 'probe'
        % mot vong 4 s; make_probe ghi probe.wav + probe_meta.mat (lake_channel can file meta nay)
        [y, pmeta] = make_probe(P, struct('amp', S.amp, 'clip_db', S.papr_clip_db));
        fprintf('Vong tham do %.1f s, bien do %.2f, OFDM PAPR %.1f dB (board: k, e roi d / D)\n', ...
            numel(y) / P.fs, S.amp, pmeta.ofdm_papr_db);
    otherwise
        error('S.mode = text | test | tone | sweep | probe');
end

if S.save_wav
    audiowrite(S.wav_file, y, P.fs, 'BitsPerSample', 24);
    fprintf('Da ghi %s (96 kHz, 24 bit, mono)\n', S.wav_file);
end

%% ---------------- TU KIEM TRA ----------------
if S.selftest && strcmp(S.mode, 'text') && ftype > 0
    ch = zeros(round(2e-3*P.fs),1); ch([1 37 90 150]) = [1 0.5 -0.3 0.15];
    r  = conv(y, ch);  r = r(1:numel(y));
    pw = mean(r(r ~= 0).^2);
    r  = r + sqrt(pw / 10^(S.selftest_snr/10) * (P.fs/2) / 4000) * randn(size(r));
    res = ofdm_rx_ref(r, P, 'passband', struct('fec', ftype));    % giai nhu app (ofdm_frame_decode)
    nok = 0;  nfix = zeros(1, numel(res));  u8 = uint8([]);
    for k = 1:numel(res)
        nfix(k) = res(k).fixed;
        nok = nok + res(k).crc_ok;
        if res(k).crc_ok && k <= size(pl, 1)
            g = ofdm_frame_decode(res(k).bytes, ftype);  u8 = [u8, g.info(4:3 + g.len)]; %#ok<AGROW>
        end
    end
    % ghep BYTE truoc roi moi giai UTF-8: mot chu co dau co the bi cat giua hai khung
    try, txt = native2unicode(u8, 'UTF-8'); catch, txt = char(u8); end
    tname = {'', 'FEC', 'REP2'};
    fprintf('Tu kiem tra %s (SNR %g dB, 4 tia): %d khung, CRC OK %d, bit kenh da sua/khung: %s\n', ...
        tname{ftype + 1}, S.selftest_snr, numel(res), nok, mat2str(nfix));
    if ftype == 2, fprintf('  bit ma bi xoa/khung: %s\n', mat2str([res.erased])); end
    if ~isempty(txt), fprintf('  -> "%s"\n', txt); end
elseif S.selftest && strcmp(S.mode, 'text')
    ch = zeros(round(2e-3*P.fs),1); ch([1 37 90 150]) = [1 0.5 -0.3 0.15];   % kenh xo nuoc gia lap
    r  = conv(y, ch);  r = r(1:numel(y));
    pw = mean(r(r ~= 0).^2);
    r  = r + sqrt(pw / 10^(S.selftest_snr/10) * (P.fs/2) / 4000) * randn(size(r));
    res = ofdm_rx_ref(r, P, 'passband');
    ref = ofdm_payload_to_bits(pl(1,:), P);  ber = zeros(1, numel(res));
    for k = 1:numel(res)
        [~, j] = min(abs(double([pl(:,1)]) - double(res(k).seq)));   % khung goc theo seq
        ber(k) = sum(ofdm_payload_to_bits(res(k).bytes, P) ~= ofdm_payload_to_bits(pl(j,:), P));
    end
    fprintf('Tu kiem tra (SNR %g dB, 4 tia): %d/%d khung, CRC OK %d, bit loi/khung: %s, SNR do %.1f dB\n', ...
        S.selftest_snr, numel(res), info.nframes, sum([res.crc_ok]), mat2str(ber), mean([res.snr_db]));
    if ~isempty(res), fprintf('  -> "%s"\n', ofdm_join_text(res)); end
end

%% ---------------- PHAT ----------------
if S.play && strcmp(S.mode, 'probe')
    % Phat lap KHONG ho (play_probe_loop.m): co Audio Toolbox thi mo thiet bi mot lan va day lien tuc
    % tung khoi 4096 mau voi con tro vong tron tren y (vong sau noi lien vong truoc, Inf = den khi
    % Ctrl+C); khong co thi noi S.loop vong thanh mot buffer roi phat bang audioplayer. Khong dung
    % vong lap ofdm_play ben duoi cho probe vi moi lan goi mo/dong thiet bi -> ho ~1 s giua cac vong.
    play_probe_loop(y, P, S);
elseif S.play
    k = 0;
    while k < S.loop
        k = k + 1;
        fprintf('Phat lan %d ...\n', k);
        ofdm_play(y, P, S);
    end
end
function play_probe_loop(y, P, S)
% PLAY_PROBE_LOOP  Phat vong tham do (make_probe, 4 s) lap S.loop lan, KHONG ho giua cac vong.
%   S: thiet lap cua run_tx (device, driver, use_toolbox, out_ch, loop; tuy chon probe_buf_s)
%   Cach lam (de lake_channel gap duoc nhieu vong lien tiep cung pha):
%     1. Co Audio Toolbox (audioDeviceWriter): mo thiet bi MOT lan va day lien tuc tung khoi
%        4096 mau, con tro chay vong tron tren y -> vong sau noi lien vong truoc, khong ho.
%        S.loop = Inf: phat mai, Ctrl+C de dung (onCleanup giai phong thiet bi).
%     2. Khong co toolbox (audioplayer):
%        - S.loop huu han: noi S.loop vong thanh MOT buffer roi phat -> khong ho.
%        - S.loop = Inf: buffer S.probe_buf_s giay (mac dinh 64 s = 16 vong) phat lap bang
%          playblocking -> co mot khoang ho ngan (~0,1-0,3 s, tuy driver) moi 64 s; dump nao
%          trum dung khoang ho se lech pha mot phan (lake_channel van chay, it chirp hon).
y = y(:);
if isfield(S, 'probe_buf_s'), buf_s = S.probe_buf_s; else, buf_s = 64; end
nch = 2;
map = @(u) route(u, S.out_ch);
fprintf('Phat vong tham do %.1f s x %s (Ctrl+C de dung)\n', numel(y) / P.fs, num2str(S.loop));

if S.use_toolbox && exist('audioDeviceWriter', 'class') == 8
    args = {'SampleRate', P.fs, 'BitDepth', '24-bit integer'};
    if ~isempty(S.driver), args = [args, {'Driver', S.driver}]; end
    w   = audioDeviceWriter(args{:});
    dev = getAudioDevices(w);
    k   = find(~cellfun(@isempty, regexpi(dev, S.device)), 1);
    if isempty(k), error('Khong tim thay thiet bi "%s". Co: %s', S.device, strjoin(dev, ' | ')); end
    w.Device = dev{k};
    c = onCleanup(@() release(w)); %#ok<NASGU>
    fprintf('audioDeviceWriter: %s (%s), phat lien tuc\n', dev{k}, w.Driver);
    blk = 4096;  L = numel(y);  pos = 0;  total = S.loop * L;  sent = 0;  nu_tot = 0;
    while sent < total
        idx = mod(pos + (0:blk - 1), L) + 1;
        u = y(idx);
        if sent + blk > total, u(total - sent + 1:end) = 0; end
        nu = w(map(u));
        nu_tot = nu_tot + nu;
        if nu > 0, warning('Underrun %d mau (khoang ho!)', nu); end
        pos = mod(pos + blk, L);  sent = sent + blk;
    end
    pause(1.0);
    fprintf('Xong (%d mau underrun)\n', nu_tot);
else
    info = audiodevinfo;  id = -1;
    for k = 1:numel(info.output)
        if ~isempty(regexpi(info.output(k).Name, S.device)), id = info.output(k).ID; break; end
    end
    if isfinite(S.loop)
        yy = repmat(y, S.loop, 1);  reps = 1;
    else
        yy = repmat(y, max(1, round(buf_s / (numel(y) / P.fs))), 1);  reps = Inf;
        fprintf(['(khong co Audio Toolbox: phat lap buffer %.0f s, co khoang ho ngan giua cac lan; ' ...
                 'muon lien tuc that su thi dung audioDeviceWriter)\n'], numel(yy) / P.fs);
    end
    if id < 0
        warning('Khong thay "%s" -> dung thiet bi mac dinh', S.device);
        p = audioplayer(single(map(yy)), P.fs, 24);
    else
        fprintf('audioplayer: %s\n', info.output(k).Name);
        p = audioplayer(single(map(yy)), P.fs, 24, id);
    end
    n = 0;
    while n < reps
        n = n + 1;
        playblocking(p);
    end
end
    function u2 = route(u, ch)
        u2 = zeros(numel(u), nch);
        if ch == 0, u2 = [u u]; else, u2(:, ch) = u; end
    end
end

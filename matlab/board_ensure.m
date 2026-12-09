function board_ensure(port, field, key, want, varargin)
% BOARD_ENSURE  Bao dam co (field) cua board = want, go lenh bat/tat (key) neu can.
%   vd board_ensure('COM6', 'fec', 'e', 1)   (ham ensure cua test_vitri.m, tach ra file rieng)
%   varargin: tuy chon them cho rx_log, vd 'dir', T.dir.
%   Lenh quay vong (rev 3.9: 'e' = fec 0 -> 1 -> 2 -> 0) -> go lai den khi dung, toi da 3 lan.
for k = 1:4
    st = board_status(port, varargin{:});
    if isnan(st.(field)), error('Khong doc duoc "%s" tu lenh s.', field); end
    if st.(field) == want, return; end
    if k == 4, break; end
    rx_log(key, 'port', port, varargin{:});
end
error('Khong dat duoc %s = %g bang lenh %s (board: %g).', field, want, key, st.(field));
end

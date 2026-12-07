function board_ensure(port, field, key, want)
% BOARD_ENSURE  Bao dam co (field) cua board = want, go lenh bat/tat (key) neu can.
%   vd board_ensure('COM6', 'fec', 'e', 1)   (ham ensure cua test_vitri.m, tach ra file rieng)
st = board_status(port);
if isnan(st.(field)), error('Khong doc duoc "%s" tu lenh s.', field); end
if st.(field) ~= want, rx_log(key, 'port', port); end
end

function [r, info] = read_dump_samples(file)
% READ_DUMP_SAMPLES  Doc mau bang goc phuc 8 kHz tu dump cua app (khong ve, khong giai).
%   file : log UART (.txt/.log, co RAW_BEGIN ... RAW_END: lenh 'd', rx_log('d'))
%          hoac file nhi phan (.bin: XSCT mrd -bin, lenh 'D'; int16 I,Q xen ke, little-endian)
%   r    : cot phuc (double, don vi LSB)
%   info : .n (so mau) .kind ('txt' | 'bin') .n_hdr (so mau ghi trong dong RAW_BEGIN, NaN neu khong co)
%   Dung chung cho read_uart_dump, ofdm_channel_report, lake_channel.
[~, ~, ext] = fileparts(file);
info = struct('n', 0, 'kind', 'txt', 'n_hdr', NaN);
if strcmpi(ext, '.bin')
    fid = fopen(file, 'rb');
    assert(fid > 0, 'Khong mo duoc %s', file);
    v = fread(fid, inf, 'int16', 0, 'ieee-le');
    fclose(fid);
    info.kind = 'bin';
else
    t  = fileread(file);
    i0 = strfind(t, 'RAW_BEGIN');  i1 = strfind(t, 'RAW_END');
    assert(~isempty(i0) && ~isempty(i1), 'Khong thay RAW_BEGIN / RAW_END trong %s', file);
    i1 = i1(i1 > i0(end));
    assert(~isempty(i1), 'RAW_END khong nam sau RAW_BEGIN cuoi trong %s', file);
    body = t(i0(end):i1(1) - 1);
    nl = find(body == char(10), 1);
    hdr = sscanf(body(numel('RAW_BEGIN') + 1:max(nl - 1, numel('RAW_BEGIN') + 1)), '%d', 1);
    if ~isempty(hdr), info.n_hdr = hdr; end
    body = body(nl + 1:end);                               % bo dong RAW_BEGIN
    v = sscanf(strrep(body, ',', ' '), '%d');
end
v = v(1:2 * floor(numel(v) / 2));
r = complex(v(1:2:end), v(2:2:end));
info.n = numel(r);
end

function S = read_session(folder)
%READ_SESSION Đọc một phiên đo do Ofdm33Monitor ghi.
%   S = read_session('C:\Users\...\Documents\ofdm33_sessions\2026-12-03_160501_be')
%
%   S.x        baseband phức (double, đơn vị LSB), 8000 mẫu/s
%   S.fs       8000
%   S.meta     nội dung meta.json
%   S.packets  bảng packets.csv (seq, sample_counter, n_samples, pc_time_utc)
%   S.frames   bảng frames.csv (gói trạng thái từng khung)
%   S.gaps     các dòng trong gaps.log (cell)
%
%   baseband.bin cùng định dạng với dump dma_raw: int16 I, int16 Q xen kẽ, little-endian.
%   Nếu có chỗ hở (gaps không rỗng) thì S.x KHÔNG liên tục ở các chỗ đó;
%   dùng S.packets.sample_counter để biết vị trí.

S.fs = 8000;
S.meta = jsondecode(fileread(fullfile(folder, 'meta.json')));

fid = fopen(fullfile(folder, 'baseband.bin'), 'r', 'ieee-le');
raw = fread(fid, [2, Inf], 'int16=>double');
fclose(fid);
S.x = complex(raw(1, :), raw(2, :)).';

S.packets = readtable(fullfile(folder, 'packets.csv'), 'TextType', 'string');
S.frames  = readtable(fullfile(folder, 'frames.csv'), 'TextType', 'string');

g = fullfile(folder, 'gaps.log');
txt = strtrim(fileread(g));
if isempty(txt), S.gaps = {}; else, S.gaps = splitlines(txt); end

fprintf('%s: %.1f s baseband, %d gói baseband, %d khung (%d CRC OK), %d chỗ hở\n', ...
    S.meta.session, numel(S.x) / S.fs, height(S.packets), height(S.frames), ...
    sum(S.frames.crc_ok == 1), numel(S.gaps));

% Kiểm tra tính liên tục của sample_counter
if height(S.packets) > 1
    d = diff(double(S.packets.sample_counter)) - double(S.packets.n_samples(1:end-1));
    if any(d ~= 0)
        warning('read_session:gap', 'sample_counter không liên tục ở %d chỗ', nnz(d));
    end
end
end

function [isfake, why] = guard_datadir(p, reason)
% GUARD_DATADIR  Chan ghi nham ket qua chay gia (board gia / XSCT gia / phat lai) vao du lieu do that.
%   guard_datadir(p)            board gia dang tren path (serialport / audioplayer khong phai cua MATLAB)
%                               va p nam trong matlab/data (hoac thu muc con) -> error
%   guard_datadir(p, reason)    luon kiem tra (vd reason = 'phát lại', 'XSCT giả'): p trong matlab/data -> error
%   [isfake, why] = guard_datadir()   chi hoi: dang co board gia tren path khong
%   p: thu muc hoac file dich (tuong doi -> theo pwd; '..' duoc giai). Thu muc "data_cu" canh "data"
%   KHONG tinh la con cua data. Chay that (khong gia, khong reason) -> khong kiem tra gi.
why = mock_reason();
isfake = ~isempty(why);
if nargin < 1, return; end
if nargin >= 2 && ~isempty(reason), why = reason; end
if isempty(why), return; end
if in_data(p)
    error('ofdm33:fakeIntoData', ['Chạy %s nhưng đích ghi là %s (trong matlab\\data, dữ liệu đo thật).\n' ...
          'Dùng thư mục tạm, ví dụ fullfile(tempdir, ''ofdm33_test'').'], why, char(p));
end
end

function y = in_data(p)
data = canon(fullfile(fileparts(mfilename('fullpath')), 'data'));
q = canon(p);
y = strcmp(q, data) || strncmp(q, [data filesep], numel(data) + 1);
end

function c = canon(p)
p = char(p);
if isempty(regexp(p, '^([A-Za-z]:|[\\/])', 'once')), p = fullfile(pwd, p); end
c = char(java.io.File(p).getCanonicalPath());        % giai '..', '.', dau / va \ (ca khi chua ton tai)
if ispc, c = lower(c); end
end

function why = mock_reason()
why = '';
w = which('serialport');
if ~isempty(w) && ~strncmpi(w, matlabroot, numel(matlabroot)) && ~contains(w, 'built-in')
    why = sprintf('board giả (%s)', w);  return;
end
w = which('audioplayer');
if ~isempty(w) && ~strncmpi(w, matlabroot, numel(matlabroot)) && ~contains(w, 'built-in')
    why = sprintf('audioplayer giả (%s)', w);
end
end

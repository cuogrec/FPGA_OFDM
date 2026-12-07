function [binf, secs, info] = xsct_get_raw(addr, nwords, binf, opt)
% XSCT_GET_RAW  Doc bang goc tu DDR cua board qua JTAG (XSCT), sau lenh 'D' cua app rev 3.8.
%   [binf, secs, info] = xsct_get_raw(addr, nwords, binf)
%   [binf, secs, info] = xsct_get_raw(addr, nwords, binf, opt)
%     addr   : so hoac chuoi '0x...' (dong RAWMEM cua app)
%     nwords : so tu 32 bit (= so mau)
%     binf   : file .bin ra (int16 I,Q xen ke, doc bang read_dump_samples / read_uart_dump)
%     opt.xsct : duong dan xsct.bat (mac dinh: tim trong cac thu muc cai Vitis 2024.2 tren may)
%     opt.tcl  : duong dan get_raw.tcl (mac dinh sw/tools/get_raw.tcl trong repo)
%     opt.url  : hw_server (mac dinh tcp:127.0.0.1:3121)
%   secs : tong thoi gian goi XSCT (gom ca khoi dong xsct ~10-15 s); info.ms_read: thoi gian mrd
%   Loi -> error(...) kem dau ra cua XSCT.
%
%   Khong chan (cho GUI): h = xsct_get_raw(addr, nwords, binf, struct('async', true, ...))
%     chay XSCT nen (java ProcessBuilder qua file .bat tam) va tra ve ngay h (struct);
%     [binf, secs, info] = xsct_get_raw('poll', h): binf = '' khi XSCT con chay; xong thi kiem tra
%     nhu che do thuong (loi -> error). Huy: xsct_get_raw('cancel', h) (giet ca cay tien trinh XSCT).
%     opt.timeout (s, mac dinh 60): qua thoi gian ma XSCT chua xong -> 'poll' huy XSCT va bao loi.
%     Trong khi chay: info.out = stdout XSCT den luc do, info.bytes = kich thuoc file .bin hien tai.
%     h.txt: file stdout cua XSCT (xoa khi xong; ban sao ghi canh file .bin: <binf>.xsct.txt).
%   Khong xung dot voi cong COM: UART va JTAG la hai kenh rieng cua chip FTDI tren ZCU104; rx_log
%   van dong cong COM truoc khi goi ham nay cho chac.
if ischar(addr) && any(strcmp(addr, {'poll', 'cancel'}))
    [binf, secs, info] = poll_async(addr, nwords);
    return;
end
if nargin < 4, opt = struct(); end
here = fileparts(mfilename('fullpath'));
if ~isfield(opt, 'tcl') || isempty(opt.tcl)
    opt.tcl = fullfile(here, '..', 'sw', 'tools', 'get_raw.tcl');
end
if ~isfield(opt, 'url') || isempty(opt.url), opt.url = 'tcp:127.0.0.1:3121'; end
if ~isfield(opt, 'xsct') || isempty(opt.xsct), opt.xsct = find_xsct(); end
assert(exist(opt.tcl, 'file') == 2, 'Khong thay %s', opt.tcl);
if ischar(addr), a = addr; else, a = sprintf('0x%08x', addr); end
binf = char(binf);
if ispc, binf = strrep(binf, '/', '\'); end
if exist(binf, 'file') == 2, delete(binf); end
cmd = sprintf('"%s" "%s" %s %d "%s" %s', opt.xsct, opt.tcl, a, nwords, binf, opt.url);
if isfield(opt, 'async') && opt.async
    % XSCT chay nen: cmd.exe /c <file .bat tam> > <file .txt>; GUI goi lai 'poll' bang timer
    bat = [tempname '.bat'];  txt = [tempname '.txt'];
    fid = fopen(bat, 'w');  fprintf(fid, '@echo off\r\n%s\r\n', cmd);  fclose(fid);
    pb = java.lang.ProcessBuilder({'cmd.exe', '/c', bat});
    pb.redirectErrorStream(true);
    pb.redirectOutput(java.io.File(txt));
    if ~isfield(opt, 'timeout') || isempty(opt.timeout), opt.timeout = 60; end
    h = struct('proc', pb.start(), 'bat', bat, 'txt', txt, 'cmd', cmd, 't0', tic, 'binf', binf, ...
               'nwords', nwords, 'timeout', opt.timeout);
    binf = h;  secs = NaN;  info = struct('out', '', 'bytes', 0);
    return;
end
t0 = tic;
[~, out] = system(cmd);
secs = toc(t0);
[secs, info] = finish(cmd, out, secs, binf, nwords);
end

function [binf, secs, info] = poll_async(what, h)
binf = '';  secs = NaN;
out = read_txt(h.txt);
d = dir(h.binf);  nb = 0;  if ~isempty(d), nb = d(1).bytes; end
info = struct('out', out, 'bytes', nb);
if strcmp(what, 'cancel')
    kill_tree(h);  pause(0.2);  save_out(h, read_txt(h.txt));
    delete_q(h.bat);  delete_q(h.txt);
    return;
end
if h.proc.isAlive()
    if toc(h.t0) <= h.timeout, return; end
    kill_tree(h);  pause(0.2);  out = read_txt(h.txt);  save_out(h, out);
    delete_q(h.bat);  delete_q(h.txt);
    error('xsct_get_raw: XSCT chua xong sau %.0f s (timeout) -> da huy. File %s: %d / %d byte\nLenh: %s\n--- dau ra XSCT ---\n%s', ...
          h.timeout, h.binf, nb, 4 * h.nwords, h.cmd, out);
end
out = read_txt(h.txt);
save_out(h, out);
delete_q(h.bat);  delete_q(h.txt);
[secs, info] = finish(h.cmd, out, toc(h.t0), h.binf, h.nwords);
binf = h.binf;
end

function out = read_txt(f)
% doc stdout XSCT dang ghi do (file dang mo boi tien trinh khac van doc duoc tren Windows)
out = '';
try
    fid = fopen(f, 'r');
    if fid > 0, out = char(fread(fid, Inf, 'uint8=>uint8').');  fclose(fid); end
catch
end
end

function save_out(h, out)
try
    fid = fopen([h.binf '.xsct.txt'], 'w');
    if fid > 0, fwrite(fid, uint8(out), 'uint8');  fclose(fid); end
catch
end
end

function kill_tree(h)
% Process.destroy() chi giet cmd.exe; rdi_xsct.exe (con) van chay va giu cap JTAG -> taskkill /T ca cay.
% Java 8 (MATLAB) khong co Process.pid(): tim cmd.exe theo ten file .bat tam / rdi_xsct theo ten file .bin
% (ca hai duy nhat) trong dong lenh. Phai giet TRUOC destroy(): cmd.exe chet roi thi /T khong con thay con.
if ispc
    [~, n1, e1] = fileparts(h.bat);  [~, n2, e2] = fileparts(h.binf);
    ps = sprintf(['Get-CimInstance Win32_Process | Where-Object { ($_.CommandLine -like ''*%s*'' -or ' ...
                  '$_.CommandLine -like ''*%s*'') -and $_.CommandLine -notlike ''*Get-CimInstance*'' } | ' ...
                  'ForEach-Object { taskkill /T /F /PID $_.ProcessId 2>&1 | Out-Null }'], [n1 e1], [n2 e2]);
    system(sprintf('powershell -NoProfile -NonInteractive -Command "%s"', ps));
end
try, h.proc.destroy(); catch, end
end

function delete_q(f)
w = warning('off', 'all');
try, if exist(f, 'file') == 2, delete(f); end, catch, end
warning(w);
end

function [secs, info] = finish(cmd, out, secs, binf, nwords)
info = struct('cmd', cmd, 'out', out, 'ms_read', NaN, 'target', '', 'method', '', 'bytes', NaN);
% target co the chua dau nhay kep (get_raw.tcl cu in ca bo loc: target="name =~ "APU*"") -> khop .*?
tk = regexp(out, 'GET_RAW_OK bytes=(\d+) ms=(\d+) target="(.*?)" method=(\S+)', 'tokens', 'once');
if isempty(tk)
    e = regexp(out, 'GET_RAW_ERR ([^\r\n]*)', 'tokens', 'once');
    if isempty(e), e = {'khong thay dong GET_RAW_OK / GET_RAW_ERR'}; end
    error('xsct_get_raw: %s\nLenh: %s\n--- dau ra XSCT ---\n%s', e{1}, cmd, out);
end
info.ms_read = str2double(tk{2});  info.target = tk{3};  info.method = tk{4};
d = dir(binf);
if isempty(d), nb = 0; else, nb = d(1).bytes; end
info.bytes = nb;
if nb ~= 4 * nwords
    error('xsct_get_raw: file %s co %d byte, can %d\n--- dau ra XSCT ---\n%s', binf, nb, 4 * nwords, out);
end
fprintf('XSCT: %d mau (%.0f kB) trong %.1f s (doc %.1f s, %s, %s)\n', nwords, 4 * nwords / 1024, secs, ...
        info.ms_read / 1000, info.target, info.method);
end

function x = find_xsct()
c = {};
v = getenv('XILINX_VITIS');
if ~isempty(v), c{end + 1} = fullfile(v, 'bin', 'xsct.bat'); end
c = [c, {'C:\Xilinx2\Vitis\2024.2\bin\xsct.bat', 'C:\Xilinx\Vitis\2024.2\bin\xsct.bat', ...
         'C:\AMD\Vitis\2024.2\bin\xsct.bat', '/tools/Xilinx/Vitis/2024.2/bin/xsct', ...
         '/opt/Xilinx/Vitis/2024.2/bin/xsct'}];
for i = 1:numel(c)
    if exist(c{i}, 'file') == 2, x = c{i}; return; end
end
error('Khong tim thay xsct (Vitis 2024.2). Dat opt.xsct = ''...\\bin\\xsct.bat''. Da thu: %s', strjoin(c, ' | '));
end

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
%     nhu che do thuong (loi -> error). Huy: xsct_get_raw('cancel', h).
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
    h = struct('proc', pb.start(), 'bat', bat, 'txt', txt, 'cmd', cmd, 't0', tic, 'binf', binf, 'nwords', nwords);
    binf = h;  secs = NaN;  info = struct();
    return;
end
t0 = tic;
[~, out] = system(cmd);
secs = toc(t0);
[secs, info] = finish(cmd, out, secs, binf, nwords);
end

function [binf, secs, info] = poll_async(what, h)
binf = '';  secs = NaN;  info = struct();
if strcmp(what, 'cancel')
    try, h.proc.destroy(); catch, end
    return;
end
if h.proc.isAlive(), return; end
out = '';
try, out = fileread(h.txt); catch, end
try, delete(h.bat); delete(h.txt); catch, end
[secs, info] = finish(h.cmd, out, toc(h.t0), h.binf, h.nwords);
binf = h.binf;
end

function [secs, info] = finish(cmd, out, secs, binf, nwords)
info = struct('cmd', cmd, 'out', out, 'ms_read', NaN, 'target', '', 'method', '');
tk = regexp(out, 'GET_RAW_OK bytes=(\d+) ms=(\d+) target="([^"]*)" method=(\S+)', 'tokens', 'once');
if isempty(tk)
    e = regexp(out, 'GET_RAW_ERR ([^\r\n]*)', 'tokens', 'once');
    if isempty(e), e = {'khong thay dong GET_RAW_OK / GET_RAW_ERR'}; end
    error('xsct_get_raw: %s\nLenh: %s\n--- dau ra XSCT ---\n%s', e{1}, cmd, out);
end
info.ms_read = str2double(tk{2});  info.target = tk{3};  info.method = tk{4};
d = dir(binf);
if isempty(d), nb = 0; else, nb = d(1).bytes; end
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

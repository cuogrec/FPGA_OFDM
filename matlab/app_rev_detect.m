function st = app_rev_detect(st, ln)
% APP_REV_DETECT  Nhan dang rev cua app tren board tu cac dong UART (dung trong ofdm33_gui, tu kiem duoc).
%   st = app_rev_detect()            trang thai rong
%   st = app_rev_detect(st, ln)      cap nhat voi mot dong UART
%   st = app_rev_detect([], lines)   chay het mot cell cac dong (vd doc tu uart.log)
%   st.rev   : '4.4', '4.3', '4.2', '4.1', '4.0', '3.9', '3.8', '3.6-3.7', ... hoac '' (chua biet)
%   st.exact : true neu rev doc truc tiep tu banner "OFDM33 RX app rev x.y" (uu tien tuyet doi)
%   st.src   : 'banner' | 'rx2' | 'soft' | 'rep2' | 'help' | ''
%   st.soft  : true neu thay dau hieu app rev 4.0 (che do mem)
%   st.rx2   : true neu thay dau hieu app rev 4.1 tro len (bo thu thu hai RX2)
%
%   Luat (khi khong co banner -- lenh h KHONG in so rev):
%     * dau hieu RX2 => rev 4.1: dong help " R second receiver RX2 ..." / " C RX2 ...", dong s co "rx2 <n>", dong
%       "RX2 ON" / "RX2 off" / "RX2 combining ...", "# RX2 ..." / "# rx2 ...", dong X cua lenh g, tag rx2 cuoi dong
%       khung, dong dung g "rx2: <n> frames, ..." (4.2 ... 4.4 in y het 4.1: chi phan biet duoc bang banner)
%     * dau hieu che do mem => rev 4.0: dong help " S soft decision ...", dong s co "soft <n>  clamp <n>",
%       "SOFT ON (...)", "soft mode ..." / "soft clamp ...", "# PL without soft output", tag soft/hard cuoi dong khung,
%       dong dung g co "| soft <n>, hard <n> | decode avg"
%     * dau hieu REP2 => rev 3.9: dong help co "REP2" (lenh e cua rev 3.9), dong s co "fec 2",
%       dong "FEC REP2 (...)" (dau lenh g hoac tra loi lenh e)
%     * khong co thi suy tu bang help: D -> 3.8, v -> 3.6-3.7, f -> 3.5, a -> 3.2-3.4, khac -> <3.2
%       (bang help cua 3.9 cung co D, nhung REP2 da quyet dinh 3.9)
if nargin < 1 || isempty(st)
    st = struct('rev', '', 'exact', false, 'src', '', 'keys', '', 'rep2', false, 'soft', false, 'rx2', false);
end
if nargin < 2, return; end
if iscell(ln)
    for i = 1:numel(ln), st = app_rev_detect(st, ln{i}); end
    return;
end
ln = regexprep(char(ln), '[\r\n]+$', '');
[k, v] = app_parse_line(ln);
switch k
    case 'banner'
        if ~isempty(v.rev) && ~any(isnan(v.rev)), st.rev = v.rev;  st.exact = true;  st.src = 'banner'; end
        return;
    case 'help_hdr'
        st.keys = '';
    case 'help'
        st.keys(end + 1) = v.key;
end
if ~isempty(strfind(ln, 'REP2')) && (strcmp(k, 'help') || strncmp(ln, 'FEC REP2', 8)), st.rep2 = true; end
if strcmp(k, 'status') && isfield(v, 'fec') && v.fec == 2, st.rep2 = true; end
if ~isfield(st, 'soft'), st.soft = false; end
if (strcmp(k, 'help') && v.key == 'S' && ~isempty(strfind(ln, 'soft'))) || ...
   (strcmp(k, 'status') && isfield(v, 'soft') && ~isnan(v.soft)) || any(strcmp(k, {'soft_on', 'pl_nosoft'})) || ...
   (strcmp(k, 'set') && any(strcmp(v.field, {'soft', 'clamp', 'pl'}))) || ...
   (strcmp(k, 'frame') && isfield(v, 'path') && ~isempty(v.path)) || (strcmp(k, 'stopped') && ~isnan(v.soft))
    st.soft = true;
end
if ~isfield(st, 'rx2'), st.rx2 = false; end
if (strcmp(k, 'help') && any(v.key == 'RC') && ~isempty(strfind(ln, 'RX2'))) || ...
   any(strcmp(k, {'xrow', 'xhdr', 'rx2_stop', 'rx2_note'})) || (strcmp(k, 'status') && ~isnan(v.rx2)) || ...
   (strcmp(k, 'set') && any(strcmp(v.field, {'rx2', 'comb'}))) || (strcmp(k, 'frame') && v.rx2)
    st.rx2 = true;
end
if st.exact, return; end
if st.rx2
    st.rev = '4.1';  st.src = 'rx2';
elseif st.soft
    st.rev = '4.0';  st.src = 'soft';
elseif st.rep2
    st.rev = '3.9';  st.src = 'rep2';
elseif strcmp(k, 'help')
    st.src = 'help';
    if any(st.keys == 'D'),     st.rev = '3.8';
    elseif any(st.keys == 'v'), st.rev = '3.6-3.7';
    elseif any(st.keys == 'f'), st.rev = '3.5';
    elseif any(st.keys == 'a'), st.rev = '3.2-3.4';
    else,                       st.rev = '<3.2';
    end
end
end

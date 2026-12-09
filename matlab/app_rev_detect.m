function st = app_rev_detect(st, ln)
% APP_REV_DETECT  Nhan dang rev cua app tren board tu cac dong UART (dung trong ofdm33_gui, tu kiem duoc).
%   st = app_rev_detect()            trang thai rong
%   st = app_rev_detect(st, ln)      cap nhat voi mot dong UART
%   st = app_rev_detect([], lines)   chay het mot cell cac dong (vd doc tu uart.log)
%   st.rev   : '3.9', '3.8', '3.6-3.7', ... hoac '' (chua biet)
%   st.exact : true neu rev doc truc tiep tu banner "OFDM33 RX app rev x.y" (uu tien tuyet doi)
%   st.src   : 'banner' | 'rep2' | 'help' | ''
%
%   Luat (khi khong co banner -- lenh h KHONG in so rev):
%     * dau hieu REP2 => rev 3.9: dong help co "REP2" (lenh e cua rev 3.9), dong s co "fec 2",
%       dong "FEC REP2 (...)" (dau lenh g hoac tra loi lenh e)
%     * khong co thi suy tu bang help: D -> 3.8, v -> 3.6-3.7, f -> 3.5, a -> 3.2-3.4, khac -> <3.2
%       (bang help cua 3.9 cung co D, nhung REP2 da quyet dinh 3.9)
if nargin < 1 || isempty(st)
    st = struct('rev', '', 'exact', false, 'src', '', 'keys', '', 'rep2', false);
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
if st.exact, return; end
if st.rep2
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

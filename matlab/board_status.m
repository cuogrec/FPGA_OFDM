function st = board_status(port, varargin)
% BOARD_STATUS  Doc trang thai board bang lenh 's' (tach tu test_vitri.m de dung chung, vd test_ho.m).
%   st.gain st.rmin st.test st.fec st.agc st.ltf (NaN neu khong doc duoc)
%   st.soft st.clamp st.pl (app rev 4.0: che do mem, kep, pl 5 = bitstream co ngo ra mem; NaN o app cu)
%   st.rx2 st.comb (app rev 4.1: bo thu thu hai RX2, cong cac lan phat lai; NaN o app cu)
%   varargin: tuy chon them cho rx_log, vd 'dir', T.dir (board gia: phai la thu muc tam, guard_datadir)
% lan 's' dau co the chi dung lenh 'g' dang chay (board tra ve 'stopped: ...'), nen hoi lai
s = '';
for k = 1:2
    o = rx_log('s', 'port', port, varargin{:});
    s = strjoin(o.lines, ' ');
    if ~isempty(regexp(s, 'agc \d', 'once')), break; end
    pause(1.0);
end
st = struct('gain', NaN, 'rmin', NaN, 'test', NaN, 'fec', NaN, 'agc', NaN, 'ltf', NaN, 'soft', NaN, 'clamp', NaN, 'pl', NaN, ...
            'rx2', NaN, 'comb', NaN);
for i = 1:numel(o.lines)                                 % dong trang thai (app_parse_line.m)
    [k, x] = app_parse_line(o.lines{i});
    if strcmp(k, 'status')
        st = struct('gain', x.gain, 'rmin', x.rmin, 'test', x.test, 'fec', x.fec, 'agc', x.agc, 'ltf', x.ltf, ...
                    'soft', x.soft, 'clamp', x.clamp, 'pl', x.pl, 'rx2', x.rx2, 'comb', x.comb);
    end
end
end


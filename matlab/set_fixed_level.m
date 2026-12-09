function st = set_fixed_level(port, gain, rmin, varargin)
% SET_FIXED_LEVEL  Tat AGC, dat gain_shift va rmin co dinh (tach tu test_vitri.m).
%   '+'/'-' doi rmin theo, nen dat rmin sau cung. varargin: tuy chon them cho rx_log, vd 'dir', T.dir.
board_ensure(port, 'agc', 'a', 0, varargin{:});
for k = 1:10
    st = board_status(port, varargin{:});
    if st.gain == gain, break; end
    if st.gain < gain, rx_log('+', 'port', port, varargin{:}); else, rx_log('-', 'port', port, varargin{:}); end
end
rx_log('r', 'value', rmin, 'port', port, varargin{:});
st = board_status(port, varargin{:});
fprintf('Muc thu CO DINH: gain_shift %d, rmin %d, agc %d\n', st.gain, st.rmin, st.agc);
if st.gain ~= gain || st.agc ~= 0, error('Khong dat duoc gain_shift %d / tat AGC.', gain); end
end

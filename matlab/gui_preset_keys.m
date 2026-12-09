function keys = gui_preset_keys(S, PRESET)
% GUI_PRESET_KEYS  Trinh tu lenh UART cua nut Preset trong ofdm33_gui (tach ra de tu kiem, khong can board).
%   S      : trang thai board hien tai (gain, agc, test, ltf, ch, ... nhu dong s)
%   PRESET : muc tieu (gain, rmin, agc, test, ltf, ch)
%   keys   : cell {phim, gia_tri} theo thu tu gui; gia_tri = [] voi lenh khong co so
%
%   Thu tu nhu set_fixed_level / board_ensure: AGC tat -> gain bang +/- -> test/ltf/kenh -> rmin SAU CUNG
%   ('+'/'-' doi rmin x4 / :4, nen rmin phai dat lai sau khi doi gain) -> s.
%   Preset KHONG doi loai khung (fec 0/1/2): loai khung do dropdown FEC quyet dinh (09/12/2026).
keys = cell(0, 2);
if S.agc == 1, keys(end + 1, :) = {'a', []}; end
dg = PRESET.gain - S.gain;
for k = 1:abs(dg)
    if dg > 0, keys(end + 1, :) = {'+', []}; else, keys(end + 1, :) = {'-', []}; end %#ok<AGROW>
end
if S.test ~= PRESET.test, keys(end + 1, :) = {'k', []}; end
if S.ltf ~= PRESET.ltf, keys(end + 1, :) = {'f', PRESET.ltf}; end
if ~strcmp(S.ch, PRESET.ch), keys(end + 1, :) = {'c', []}; end
keys(end + 1, :) = {'r', PRESET.rmin};
keys(end + 1, :) = {'s', []};
end

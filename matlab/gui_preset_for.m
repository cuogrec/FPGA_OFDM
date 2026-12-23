function PRESET = gui_preset_for(rev)
% GUI_PRESET_FOR  Muc tieu cua nut "Preset be" trong ofdm33_gui theo rev app tren board (tach ra de tu kiem).
%   PRESET = gui_preset_for(rev)   rev: '4.2', '4.1', '4.0', '3.6-3.7', '<3.2' ... hoac '' (chua biet) -> gain, rmin, agc, test, ltf, ch
%   * app tu 4.1 tro len: gain 7, rmin 10500 = mac dinh cua app (be 22/12/2026: gain 7 loi 7 dB so voi gain 4).
%   * app cu / chua biet: gain 4, rmin 1000 (be khong ampli 09/12/2026: rmin 800 an toan khi im lang, 1200-2000 dung tot;
%     50000 chan het khung).
%   Preset KHONG doi loai khung (dropdown FEC off / FEC / REP2 giu nguyen). Luon kiem g im lang tai cho.
PRESET = struct('gain', 4, 'rmin', 1000, 'agc', 0, 'test', 1, 'ltf', 0, 'ch', 'L');
v = sscanf(char(rev), '%d.%d');                            % [4; 2]; '<3.2' -> rong, '3.6-3.7' -> [3; 6]
if numel(v) >= 2 && (v(1) > 4 || (v(1) == 4 && v(2) >= 1)), PRESET.gain = 7;  PRESET.rmin = 10500; end
end

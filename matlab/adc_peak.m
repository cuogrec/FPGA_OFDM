function [pk_db, g] = adc_peak(logf)
% ADC_PEAK  Muc dinh tai ADC tu dong 'level:' cua app trong log lenh g (tach tu test_vitri.m):
%   20log10(peak/2048) - 6,02*gain_shift
pk_db = NaN;  g = NaN;
try
    s = fileread(logf);
    t = regexp(s, 'level: last peak (\d+), max \d+ of 2048, crest [\d.]+ \| gain_shift (\d+)', 'tokens', 'once');
    if ~isempty(t)
        pk = str2double(t{1});  g = str2double(t{2});
        pk_db = 20 * log10(max(pk, 1) / 2048) - 6.02 * g;
    end
catch
end
end

function runs_csv_append(dir_, cmd, o, st, n, nok, sm, ber, cfo, file)
% RUNS_CSV_APPEND  Them 1 dong vao <dir_>/runs.csv (dinh dang cua rx_log; dung chung rx_log + ofdm33_gui).
%   o : .tag .dist_m .depth_m .note       st : .gain_shift .rmin .test
%   sm: .detected .demapped .drops ([] -> o trong)
guard_datadir(dir_);                                 % board gia tren path -> khong ghi vao matlab/data
f = fullfile(dir_, 'runs.csv');
newf = ~exist(f, 'file');
[fid, msg] = fopen(f, 'a');
if fid < 0
    error('Khong ghi duoc file %s (%s). File dang mo trong Excel? Thu muc chi doc?', f, msg);
end
if newf
    fprintf(fid, ['time,cmd,tag,dist_m,depth_m,gain_shift,rmin,test,n_frames,crc_ok,' ...
                  'detected,demapped,i2s_drops,ber,cfo_mean_hz,file,note\n']);
end
fprintf(fid, '%s,%s,%s,%g,%g,%g,%g,%g,%g,%g,%s,%s,%s,%.3g,%.3g,%s,"%s"\n', ...
    datestr(now, 'yyyy-mm-dd HH:MM:SS'), cmd, o.tag, o.dist_m, o.depth_m, st.gain_shift, ...
    st.rmin, st.test, n, nok, num2s(sm.detected), num2s(sm.demapped), num2s(sm.drops), ...
    ber, cfo, file, o.note);
fclose(fid);
end

function s = num2s(x)
if isempty(x) || (isnumeric(x) && isnan(x)), s = ''; else, s = sprintf('%d', x); end
end

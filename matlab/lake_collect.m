function v = lake_collect(Rc, f)
% LAKE_COLLECT  Lay mot truong tu nhieu ket qua lake_channel giu trong cell (khong ghep struct).
%   v = lake_collect({R1, R2, ...}, 'tau_rms_ms')  -> vector hang, NaN khi ket qua thieu truong / rong / khong phai so
%   v = lake_collect(Rc, 'chirp_mode')             -> cell chuoi ('' khi thieu)
%   Dung cell vi cac dump co va khong co chirp / khung OFDM co the tra bo truong khac nhau
%   (ket qua cu, .mat luu tu ban truoc); ghep [R1 R2] khi do bao loi "Number of fields ... do not match".
if isstruct(Rc), Rc = num2cell(Rc); end
n = numel(Rc);
ischr = false;
for k = 1:n
    if isstruct(Rc{k}) && isfield(Rc{k}, f) && ischar(Rc{k}.(f)), ischr = true; break; end
end
if ischr
    v = repmat({''}, 1, n);
    for k = 1:n
        if isstruct(Rc{k}) && isfield(Rc{k}, f) && ischar(Rc{k}.(f)), v{k} = Rc{k}.(f); end
    end
else
    v = NaN(1, n);
    for k = 1:n
        if isstruct(Rc{k}) && isfield(Rc{k}, f)
            x = Rc{k}.(f);
            if (isnumeric(x) || islogical(x)) && isscalar(x), v(k) = double(x); end
        end
    end
end
end

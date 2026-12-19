function soft_phaseA(part, ch)
% SOFT_PHASEA  Cac lan chay cua giai doan 3 pha A (docs/CLAUDE_TASK_SOFT.md), ket qua trong ben_results/soft/.
%   soft_phaseA('lamstats', 'be')   phan bo |lambda| theo SOFT_SH (muc 2)          -> ls_<kenh>/lamstats.csv
%   soft_phaseA('fer', 'be')        FER: S0 / R2s float vs S0q / R2sq 8 bit (muc 3) -> ben_<kenh>_real.mat
%   soft_phaseA('lvl', 'be')        nhu 'fer' nhung bb rms 15 LSB (thiet ke 'sym' lech muc)  -> ben_<kenh>_lsb15_real.mat
%   soft_phaseA('imp', 'be')        nhieu xung (muc 4)                              -> ben_<kenh>_xung_real.mat
%   soft_phaseA('dumps')            dump I/Q that 06-07/12 (muc 5)                  -> dumps_soft.csv
%   soft_phaseA('report')           bang tong hop                                   -> results_soft.md, thresholds_soft.csv
% Moi kenh mot tien trinh MATLAB (chay song song), vd:
%   matlab -batch "soft_phaseA('fer','be')"
here = fileparts(mfilename('fullpath'));
out = fullfile(here, 'ben_results', 'soft');
if ~exist(out, 'dir'), mkdir(out); end
base = struct('sync', 'real', 'out', out, 'soft_mode', 'nrm', 'soft_sh', 18, 'soft_sh_d', 14, 'seed', 3);
switch part
    case 'lamstats'
        ben_sim('lamstats', struct('channels', {{ch}}, 'out', fullfile(out, ['ls_' ch])));
    case {'fer', 'lvl'}
        o = base;  o.channels = {ch};  o.snr = 3:18;
        o.schemes = {'S0', 'S0q', 'S0qf', 'S0q_s16', 'S0q_s20', 'R2h', 'R2s', 'R2sq', 'R2sqf', 'R2sq_s16', 'R2sq_s20', 'R2sqd'};
        if strcmp(part, 'lvl'), o.lsb_rms = 15;  o.tag = '_lsb15';  o.schemes = {'S0', 'S0q', 'S0qd', 'R2h', 'R2s', 'R2sq', 'R2sqd'}; end
        ben_sim(o);
    case 'imp'
        o = base;  o.channels = {ch};  o.snr = 3:18;  o.tag = '_xung';
        o.impulse = [1 3 2 6 10 20];                 % 1-3 xung / khung, 2-6 ms, 10-20 dB tren nen nhieu
        o.schemes = {'R2h', 'R2s', 'R2sq', 'R2sqk3', 'R2sqk4', 'R2sqk6', 'S0', 'S0q', 'S0qk4'};
        ben_sim(o);
    case 'fer2'                                       % vong 2: SOFT_SH nho hon, khung, kep khi KHONG co xung
        o = base;  o.channels = {ch};  o.snr = 3:18;  o.tag = '_r2';
        o.schemes = {'S0', 'S0q_s12', 'S0q_s14', 'S0q_s15', 'S0q_s16', 'S0qf_s14', 'S0qf_s16', 'S0qk4_s15', ...
                     'R2s', 'R2sq_s12', 'R2sq_s14', 'R2sq_s15', 'R2sqf_s15', 'R2sqk4_s15'};
        ben_sim(o);
    case 'lvl2'
        o = base;  o.channels = {ch};  o.snr = 3:18;  o.tag = '_lsb15_r2';  o.lsb_rms = 15;
        o.schemes = {'S0', 'S0q_s12', 'S0q_s14', 'S0q_s15', 'S0q_s16', 'S0qf_s15', 'R2s', 'R2sq_s14', 'R2sq_s15', 'R2sqf_s15'};
        ben_sim(o);
    case 'imp2'
        o = base;  o.channels = {ch};  o.snr = 3:18;  o.tag = '_xung_r2';  o.impulse = [1 3 2 6 10 20];
        o.schemes = {'R2h', 'R2s', 'R2sq_s15', 'R2sqk3_s15', 'R2sqk4_s15', 'R2sqk6_s15', 'S0', 'S0q_s15', 'S0qk4_s15', 'S0qk6_s15'};
        ben_sim(o);
    case {'fin', 'finlvl', 'finimp'}                  % vong 3: cau hinh chon ('nrmf', SOFT_SH 15) + lan can, nhieu khung hon
        o = base;  o.channels = {ch};  o.snr = 3:18;  o.nfr = 400;  o.nfr_max = 1000;  o.seed = 7;
        o.schemes = {'S0', 'S0qf_s14', 'S0qf_s15', 'S0qf_s16', 'S0qfk4_s15', 'R2h', 'R2s', 'R2sqf_s14', 'R2sqf_s15', 'R2sqf_s16', 'R2sqfk4_s15'};
        o.tag = '_fin';
        if strcmp(part, 'finlvl'), o.lsb_rms = 15;  o.tag = '_lsb15_fin'; end
        if strcmp(part, 'finimp'), o.impulse = [1 3 2 6 10 20];  o.tag = '_xung_fin'; end
        ben_sim(o);
    case 'dumps'
        ben_sim('dumps', struct('out', out, 'soft_sh', 15, 'soft_sh_d', base.soft_sh_d));   % S0q = 'nrm', S0qf = 'nrmf'
    case 'report'
        ben_sim('softreport', out);
end
end

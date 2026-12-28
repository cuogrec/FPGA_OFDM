function R = rx2_offline(file, type, comb, opt)
% RX2_OFFLINE  Giai lai baseband tho da ghi bang bo thu thu hai (RX2, sw/tools/rx2_host.c) tren PC.
%   R = rx2_offline(file)                type 1, comb 0
%   R = rx2_offline(file, type, comb)
%   file : *.bin (lenh D + XSCT, rx_log('d', 'xsct', true)) hoac log co RAW_BEGIN..RAW_END (lenh d, rx_log('d'))
%   type : loai ma thu truoc o moi buoc, 1 = FEC, 2 = REP2 (loai kia chi thu o buoc dau)
%   comb : 0 = tung khung mot (mac dinh), 1 = cong cac lan phat lai cua khung hong (chi dung cho van ban).
%          Khung thu (lenh k) phai de 0: cac khung chi khac nhau byte seq nen se bi cong nham.
%   opt.nstep (7; 6 = khong bam kenh, nhu app 4.1 ... 4.3)  opt.quiet (false)  opt.cc (''), opt.block ('auto'): xem rx2_host_build
%
%   R = bang, moi dong mot khung tim duoc:
%     start  mau dau khung (8 kHz)     t_s    = start / 8000   (tu khoi RX2 ban 3, app 4.3: tinh sau bo loc, tre 12 mau)
%     M      bo loc phoi hop 0..1      cfo_hz, snr_db (SNR moi song mang)
%     type   1 FEC / 2 REP2            how    buoc giai dung (0 A, 1-2 B, 3-5 huong quyet dinh,
%                                           6 bam kenh, luot dau; 7-14 bam kenh, vong lap; -1 khong buoc nao)
%     ncomb  so lan phat da cong       ok     CRC va phan dau khung dung
%     seq, total, len                  tu phan dau khung (NaN neu khung sai; total = 229 la khung thu)
%     chan_err, ber                    so bit kenh sai / 1792 truoc giai ma (NaN neu khung sai)
%   R.Properties.UserData: .file .type .comb .samples .ms (thoi gian giai tren PC) .block_src
if nargin < 2 || isempty(type), type = 1; end
if nargin < 3 || isempty(comb), comb = 0; end
if nargin < 4, opt = struct(); end
d = struct('nstep', 7, 'quiet', false, 'cc', '', 'block', 'auto');
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
assert(ismember(type, [1 2]), 'type: 1 (FEC) hoac 2 (REP2)');
assert(ismember(double(comb), [0 1]), 'comb: 0 hoac 1');
assert(ismember(opt.nstep, 1:7), 'opt.nstep: 1..7');
file = char(file);
assert(exist(file, 'file') == 2, 'Khong thay file %s', file);

B = rx2_host_build(struct('cc', opt.cc, 'block', opt.block));
[st, out] = system(sprintf('%s"%s" "%s" %d %d %d', B.pre, B.exe, file, type, comb, opt.nstep));
assert(st == 0, 'rx2_host loi (%d): %s', st, strtrim(out));
ln = regexp(strtrim(out), '\r?\n', 'split');
tt = sscanf(ln{end}, 'T %d %d %d %f');
assert(numel(tt) == 4 && numel(ln) == tt(2) + 1, 'Ket qua cua rx2_host khong day du:\n%s', strtrim(out));
V = zeros(tt(2), 12);
for i = 1:tt(2)
    v = sscanf(ln{i}, 'R %f %f %f %f %f %f %f %f %f %f %f %f');
    assert(numel(v) == 12, 'Dong la tu rx2_host: %s', ln{i});
    V(i, :) = v;
end
bad = V(:, 8) == 0;
V(bad, 9:12) = NaN;
R = array2table([V(:, 1), V(:, 1) / 8000, V(:, 2:12), V(:, 12) / 1792], 'VariableNames', ...
    {'start', 't_s', 'M', 'cfo_hz', 'snr_db', 'type', 'how', 'ncomb', 'ok', 'seq', 'total', 'len', 'chan_err', 'ber'});
R.ok = R.ok == 1;
R.Properties.UserData = struct('file', file, 'type', type, 'comb', comb, 'samples', tt(1), 'ms', tt(4), 'block_src', B.block_src);
if opt.quiet, return; end

%% tom tat
tn = {'FEC', 'REP2'};
[~, nm, ex] = fileparts(file);
fprintf('rx2_offline %s%s: %.1f s, thu %s truoc, gop %d\n', nm, ex, tt(1) / 8000, tn{type}, comb);
if tt(1) == 0, fprintf('  File khong co mau nao.\n'); return; end
if isempty(R), fprintf('  Khong tim thay khung nao.\n'); return; end
g = R(R.ok, :);
fprintf('  %d khung tim duoc, %d dung (FEC %d, REP2 %d; %d nho gop) | SNR trung vi %.1f dB | giai tren PC %.0f ms\n', ...
        height(R), height(g), sum(g.type == 1), sum(g.type == 2), sum(g.ncomb > 1), median(R.snr_db), tt(4));
if isempty(g), return; end
fprintf('  BER kenh (khung dung): trung binh %.2f %%, lon nhat %.2f %%\n', 100 * mean(g.ber), 100 * max(g.ber));
tx = g(g.total ~= 229, :);                                % 229 = 0xE5: khung thu
for n = unique(tx.total).'
    s = unique(tx.seq(tx.total == n));  miss = setdiff(0:n - 1, s);
    if isempty(miss), m = 'du'; else, m = ['thieu seq ' strtrim(sprintf('%d ', miss))]; end
    fprintf('  Ban tin %d khung: nhan %d/%d, %s\n', n, numel(s), n, m);
end
end

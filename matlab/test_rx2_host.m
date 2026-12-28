function T = test_rx2_host(opt)
% TEST_RX2_HOST  Hoi quy bo thu thu hai RX2 tren du lieu tho da ghi (docs/CLAUDE_TASK_RX2.md pha A muc 1).
%   T = test_rx2_host()     chay moi dong '== <file> <type> <comb>' cua docs/rx2/expected.txt, in bang PASS/FAIL
%   opt.cc ('')             trinh dich C ('' = tu tim)
%   opt.block ('auto')      khoi RX2: 'auto' = sw/ofdm33_app.c neu da co, chua co thi docs/rx2/rx2_block.c
%
%   Phai trung: so khung, <start> <type> <how> <ncomb> <ok> <seq> <total> <len> va dong T (mau, khung, dung; cot 4 = thoi gian, khong so).
%   Dung sai (ghi o dau expected.txt): M 0.01, CFO 0.1 Hz, SNR 0.1 dB, chan_err 3.
if nargin < 1, opt = struct(); end
d = struct('cc', '', 'block', 'auto');
f = fieldnames(d);
for i = 1:numel(f), if ~isfield(opt, f{i}), opt.(f{i}) = d.(f{i}); end, end
root = fileparts(fileparts(mfilename('fullpath')));
T = struct('name', {}, 'ok', {}, 'detail', {});
add = @(n, c, s) struct('name', n, 'ok', logical(c), 'detail', s);

B = rx2_host_build(struct('cc', opt.cc, 'block', opt.block, 'force', true));
fprintf('Khoi RX2 lay tu %s | %s\n', B.block_src, B.cc);
if ~isempty(B.warn), fprintf('Canh bao khi dich:\n%s\n', B.warn); end
T(end + 1) = add('Dich rx2_host.c + khoi RX2 + khoi FEC cua app, -Wall (tru ham thua)', isempty(B.warn), ifs(isempty(B.warn), 'khong canh bao', 'co canh bao'));
T(end + 1) = add('Khoi RX2 = docs/rx2/rx2_block.c nguyen van', B.same_as_docs, ['nguon: ' B.block_src]);

E = read_expected(fullfile(root, 'docs', 'rx2', 'expected.txt'));
IEX = [1 5 6 7 8 9 10 11];  ITO = [2 3 4 12];  TOL = [0.01 0.1 0.1 3];
fprintf('\n%-78s %7s %7s  %s\n', 'file (type comb)', 'khung', 'dung', 'ket qua');
nbad = 0;  nfr = 0;  nok = 0;  nexact = 0;  dmax = zeros(1, 4);  ms = 0;  smp = 0;  res = cell(numel(E), 1);
for i = 1:numel(E)
    e = E(i);
    why = {};
    [st, out] = system(sprintf('%s"%s" "%s" %d %d', B.pre, B.exe, fullfile(root, e.file), e.type, e.comb));
    [V, t] = parse_rows(regexp(out, '\r?\n', 'split'));
    if st ~= 0 || numel(t) < 3, why{end + 1} = sprintf('chay loi (%d): %s', st, strtrim(out(1:min(end, 80)))); t = nan(1, 4); end %#ok<AGROW>
    if ~isequal(t(1:3), e.t), why{end + 1} = sprintf('dong T: %s, can %s', mat2str(t(1:3)), mat2str(e.t)); end %#ok<AGROW>
    if size(V, 1) ~= size(e.V, 1)
        why{end + 1} = sprintf('%d khung, can %d', size(V, 1), size(e.V, 1)); %#ok<AGROW>
    elseif ~isempty(V)
        D = abs(V - e.V);
        k = find(any(D(:, IEX) ~= 0, 2) | any(D(:, ITO) > TOL + 1e-6, 2));
        for j = k(1:min(end, 3)).', why{end + 1} = sprintf('khung %d: %s, can %s', j, mat2str(V(j, :)), mat2str(e.V(j, :))); end %#ok<AGROW>
        if numel(k) > 3, why{end + 1} = sprintf('... %d khung lech', numel(k)); end %#ok<AGROW>
        dmax = max(dmax, max(D(:, ITO), [], 1));
        nexact = nexact + sum(all(D < 1e-6, 2));
    end
    res{i} = V;  nbad = nbad + ~isempty(why);  nfr = nfr + e.t(2);  nok = nok + e.t(3);
    if numel(t) >= 4 && ~isnan(t(4)), ms = ms + t(4);  smp = smp + t(1); end
    fprintf('%-78s %7d %7d  %s\n', sprintf('%s (%d %d)', e.file(max(1, end - 69):end), e.type, e.comb), size(V, 1), sum_ok(V), ifs(isempty(why), 'trung', 'LECH'));
    for j = 1:numel(why), fprintf('      %s\n', why{j}); end
end
T(end + 1) = add('rx2_host = expected.txt', nbad == 0 && ~isempty(E), ...
    sprintf('%d/%d lan chay trung; %d khung (%d dung), %d khung giong het', numel(E) - nbad, numel(E), nfr, nok, nexact));

%% tin hieu tong hop 5 khung x 3 lan phat: tac dung cua gop
is = @(c) find(endsWith({E.file}, 'text_rep2_x3.bin') & [E.comb] == c, 1);
a = is(0);  b = is(1);
if isempty(a) || isempty(b)
    T(end + 1) = add('text_rep2_x3.bin: khong gop / co gop', false, 'expected.txt thieu dong text_rep2_x3.bin');
else
    A = res{a};  C = res{b};  sq = [];
    if ~isempty(C), sq = C(C(:, 8) == 1, 9).'; end
    T(end + 1) = add('text_rep2_x3.bin: comb 0 dung 1/15, comb 1 du seq 0-4', ...          % ban 4: 1 khung khong can gop
        size(A, 1) == 15 && sum_ok(A) == 1 && isequal(unique(sq), 0:4), sprintf('comb 0: %d/%d; comb 1: seq %s', sum_ok(A), size(A, 1), mat2str(sq)));
end

fprintf('\n================ test_rx2_host: PASS/FAIL ================\n');
for i = 1:numel(T), fprintf('%-70s %-5s %s\n', T(i).name, ifs(T(i).ok, 'PASS', 'FAIL'), T(i).detail); end
fprintf('Lech lon nhat trong dung sai: M %.2f, CFO %.1f Hz, SNR %.1f dB, chan_err %d\n', dmax);
fprintf('Thoi gian giai tren PC: %.1f ms cho moi giay tin hieu (tham khao)\n', ms / (smp / 8000));
fprintf('==> %s\n', ifs(all([T.ok]), 'TAT CA PASS', 'CO MUC FAIL'));
end

%% ----------------------------------------------------------------------
function E = read_expected(p)
L = regexp(fileread(p), '\r?\n', 'split');
E = struct('file', {}, 'type', {}, 'comb', {}, 'V', {}, 't', {});
i = [find(startsWith(L, '== ')), numel(L) + 1];
for k = 1:numel(i) - 1
    c = strsplit(strtrim(L{i(k)}(4:end)));
    assert(numel(c) == 3, 'Dong la trong expected.txt: %s', L{i(k)});
    [V, t] = parse_rows(L(i(k) + 1:i(k + 1) - 1));
    if numel(t) == 4, t = t(1:3); end                     % cot 4 = ms giai tren may tao file: khong so
    assert(numel(t) == 3 && size(V, 1) == t(2) && sum_ok(V) == t(3), 'expected.txt khong nhat quan: %s', L{i(k)});
    E(end + 1) = struct('file', c{1}, 'type', str2double(c{2}), 'comb', str2double(c{3}), 'V', V, 't', t); %#ok<AGROW>
end
end

function [V, t] = parse_rows(L)
V = zeros(0, 12);  t = [];
for i = 1:numel(L)
    if startsWith(L{i}, 'R ')
        v = sscanf(L{i}(2:end), '%f').';
        assert(numel(v) == 12, 'Dong R la: %s', L{i});
        V(end + 1, :) = v; %#ok<AGROW>
    elseif startsWith(L{i}, 'T ')
        t = sscanf(L{i}(2:end), '%f').';
    end
end
end

function n = sum_ok(V), n = sum(V(:, 8) == 1); end
function s = ifs(c, a, b), if c, s = a; else, s = b; end, end

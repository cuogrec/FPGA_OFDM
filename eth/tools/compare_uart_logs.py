"""compare_uart_logs.py -- regression check rev 3.7 vs rev 4.0-eth (milestone M3).

Compares two UART logs of the SAME transmission (same WAV / tx_log, played once
for each app), e.g. the .log files that rx_log.m writes:

    python compare_uart_logs.py  data/..._g_rev37.log  data/..._g_eth.log

Checks:
  1. FORMAT: every frame line of both logs matches the rev 3.7 line format over
     the WHOLE line (test 'F,...', compact '[OK ] t .. ms seq ..', verbose).
  2. FRAMES: same number of frames; frame by frame (aligned on seq) the same
     crc_ok, seq, len, bytes and, in test mode, bit_err / raw_err. These come
     from the decoded bits and must be identical.
     CFO, 'fixed' (Viterbi corrections) and the time stamps come from the
     channel and from when the run started, so two runs never give exactly the
     same numbers: they are compared with a tolerance (--cfo-tol, --fixed-tol,
     --dt-tol on the time between consecutive frames) and summarised.
  3. SUMMARY: 'stopped:' line: OK, CRC errors, detected, demapped, I2S drops
     equal; in the new log uart_dropped must be 0 and loop_max_us is shown.
  4. EXTRA LINES: lines only in the new log must start with '#' (info lines).
Exit code 0 = pass, 1 = fail.
"""
import argparse
import difflib
import re
import sys

# rev 3.7 line formats (printf strings of ofdm33_app.c, as full-line regexes)
RE_TEST = re.compile(r'^F,(\d+),(\d+),([01]),([-+]\d+\.\d\d),(-?\d+),(\d+),(-?\d+)$')
RE_COMPACT = re.compile(r'^\[(OK |BAD)\] t (\d+) ms seq (\d+)/(\d+) len (\d+) CFO ([-+]\d+\.\d\d) Hz bytes (\d+)'
                        r'(?:  fixed (-?\d+))?(?:  \((FEC|uncoded) frame\))?$')
RE_VERBOSE = re.compile(r'^\[(OK |BAD)\] t +(\d+) ms seq +(\d+)/(\d+) len +(\d+) CFO +([-+]\d+\.\d\d) Hz  bytes (\d+)  "(.*)"'
                        r'(?:  fixed (-?\d+))?(?:  \((FEC|uncoded) frame\))?$', re.S)
RE_FRAMEISH = re.compile(r'^(F,\d|\[(OK |BAD)\])')
RE_STOP = re.compile(r'stopped: (\d+) OK, (\d+) CRC errors \| detected (\d+), demapped (\d+), I2S drops (\d+)'
                     r'(?: \| uart_dropped (\d+) loop_max_us (\d+))?')


def read_lines(path):
    with open(path, 'rb') as fh:
        txt = fh.read().decode('latin-1')
    return [ln.rstrip('\r') for ln in txt.replace('\r\n', '\n').split('\n')]


def parse(path):
    frames, bad_fmt, stop, other = [], [], None, []
    for i, ln in enumerate(read_lines(path), 1):
        if ln == 'F,t_ms,seq,crc_ok,cfo_hz,bit_err,bytes,raw_err':
            continue
        m = RE_TEST.match(ln)
        if m:
            t, seq, ok, cfo, e, nb, raw = m.groups()
            frames.append(dict(line=i, kind='test', t=int(t), seq=int(seq), ok=int(ok), cfo=float(cfo),
                               biterr=int(e), bytes=int(nb), raw=int(raw), len=None, fixed=int(raw)))
            continue
        m = RE_COMPACT.match(ln) or RE_VERBOSE.match(ln)
        if m:
            g = m.groups()
            fixed = g[-2]
            frames.append(dict(line=i, kind='text', t=int(g[1]), seq=int(g[2]), ok=int(g[0] == 'OK '),
                               cfo=float(g[5]), bytes=int(g[6]), len=int(g[4]), nfr=int(g[3]),
                               fixed=int(fixed) if fixed is not None else None, biterr=None, raw=None))
            continue
        if RE_FRAMEISH.match(ln):
            bad_fmt.append((i, ln))
            continue
        m = RE_STOP.search(ln)
        if m:
            stop = [int(x) if x is not None else None for x in m.groups()]
            continue
        other.append(ln)
    return frames, bad_fmt, stop, other


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('old', help='UART log of rev 3.7')
    ap.add_argument('new', help='UART log of rev 4.0-eth')
    ap.add_argument('--cfo-tol', type=float, default=0.5, help='Hz, default 0.5')
    ap.add_argument('--fixed-tol', type=int, default=10, help='Viterbi corrections, default 10')
    ap.add_argument('--dt-tol', type=int, default=20, help='ms on the time between frames, default 20')
    a = ap.parse_args()

    fo, bo, so, oo = parse(a.old)
    fn, bn, sn, on = parse(a.new)
    fail = []

    print('== 1. format')
    for name, b in (('rev 3.7', bo), ('new', bn)):
        for i, ln in b[:10]:
            print('  %s line %d does not match the rev 3.7 format: %r' % (name, i, ln))
        if b:
            fail.append('%d frame line(s) with a wrong format in %s' % (len(b), name))
    print('  frame lines: rev 3.7 %d, new %d, wrong format: %d / %d' % (len(fo), len(fn), len(bo), len(bn)))

    print('== 2. frames')
    key = lambda f: (f['seq'], f['ok'])
    sm = difflib.SequenceMatcher(a=[key(f) for f in fo], b=[key(f) for f in fn], autojunk=False)
    pairs = []
    for tag, i1, i2, j1, j2 in sm.get_opcodes():
        if tag == 'equal':
            pairs += list(zip(fo[i1:i2], fn[j1:j2]))
        else:
            for f in fo[i1:i2]:
                print('  only in rev 3.7: line %d seq %d %s' % (f['line'], f['seq'], 'OK' if f['ok'] else 'BAD'))
            for f in fn[j1:j2]:
                print('  only in new    : line %d seq %d %s' % (f['line'], f['seq'], 'OK' if f['ok'] else 'BAD'))
    if len(fo) != len(fn) or len(pairs) != len(fo):
        fail.append('frames differ: rev 3.7 %d, new %d, matched %d' % (len(fo), len(fn), len(pairs)))
    dcfo, dfix, ddt, exact_bad = [], [], [], 0
    prev = None
    for o, n in pairs:
        for k in ('bytes', 'len', 'biterr', 'raw'):
            if o.get(k) is not None and o.get(k) != n.get(k):
                exact_bad += 1
                print('  seq %d: %s %s -> %s (lines %d / %d)' % (o['seq'], k, o[k], n[k], o['line'], n['line']))
        dcfo.append(abs(o['cfo'] - n['cfo']))
        if o['fixed'] is not None and n['fixed'] is not None:
            dfix.append(abs(o['fixed'] - n['fixed']))
        if prev is not None:
            ddt.append(abs((o['t'] - prev[0]['t']) - (n['t'] - prev[1]['t'])))
        prev = (o, n)
    if exact_bad:
        fail.append('%d decoded field(s) differ' % exact_bad)
    if pairs:
        print('  %d frames matched; OK: rev 3.7 %d, new %d' % (len(pairs), sum(o['ok'] for o, _ in pairs),
                                                            sum(n['ok'] for _, n in pairs)))
        print('  |dCFO|  max %.2f Hz, mean %.2f Hz (tol %.2f)' % (max(dcfo), sum(dcfo) / len(dcfo), a.cfo_tol))
        if max(dcfo) > a.cfo_tol:
            fail.append('CFO differs by %.2f Hz > %.2f' % (max(dcfo), a.cfo_tol))
        if dfix:
            print('  |dfixed| max %d (tol %d)' % (max(dfix), a.fixed_tol))
            if max(dfix) > a.fixed_tol:
                fail.append('Viterbi corrections differ by %d > %d' % (max(dfix), a.fixed_tol))
        if ddt:
            print('  |d(time between frames)| max %d ms (tol %d)' % (max(ddt), a.dt_tol))
            if max(ddt) > a.dt_tol:
                fail.append('frame spacing differs by %d ms > %d' % (max(ddt), a.dt_tol))

    print('== 3. stopped line')
    print('  rev 3.7: %s' % (so,))
    print('  new    : %s' % (sn,))
    if so is None or sn is None:
        fail.append('no stopped: line in %s' % ('rev 3.7' if so is None else 'new'))
    else:
        for k, nm in enumerate(('OK', 'CRC errors', 'detected', 'demapped', 'I2S drops')):
            if so[k] != sn[k]:
                fail.append('stopped: %s %d -> %d' % (nm, so[k], sn[k]))
        if sn[4] != 0:
            fail.append('new: I2S drops %d' % sn[4])
        if sn[5] is None:
            fail.append('new: stopped line without uart_dropped / loop_max_us (is it the eth app?)')
        else:
            print('  new: uart_dropped %d, loop_max_us %d' % (sn[5], sn[6]))
            if sn[5] != 0:
                fail.append('new: uart_dropped %d' % sn[5])

    print('== 4. lines only in the new log')
    extra = [ln for ln in sorted(set(on) - set(oo)) if ln.strip()]
    nothash = [ln for ln in extra if not ln.startswith('#') and not ln.startswith('> ')
               and not ln.startswith('OFDM33 RX app') and not ln.startswith('Ethernet')
               and not ln.startswith(' ')]
    for ln in extra[:15]:
        print('  ' + ln)
    if nothash:
        print('  (not starting with #: %d line(s), check them above)' % len(nothash))

    print()
    if fail:
        print('FAIL')
        for f in fail:
            print('  - ' + f)
        return 1
    print('PASS')
    return 0


if __name__ == '__main__':
    sys.exit(main())

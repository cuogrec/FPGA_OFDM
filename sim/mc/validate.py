"""Mandatory checks before the Monte Carlo runs -> results/validation.txt
   V1: Python chain on the ADC vectors of the 5 XSim cases vs the XSim outputs
   V2: genie receiver on AWGN vs QPSK theory (in-band SNR definition)
   V3: FEC encode -> decode without noise; cross-check with MATLAB ofdm_fec_unframe.m with errors
usage: python validate.py [--nomatlab] [--v2frames N]"""
import math, os, subprocess, sys, time
import numpy as np
from multiprocessing import Pool

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mc_chain as C          # noqa: E402
import rtl_model as RM        # noqa: E402
import fec                    # noqa: E402
from scipy.special import erfc, erfcinv   # noqa: E402

ROOT = RM.ROOT
VIV = os.path.join(ROOT, 'sim', 'vivado', 'build', 'chain')
RES = os.path.join(HERE, 'results')
MATLAB = r'C:\Program Files\MATLAB\R2024b\bin\matlab.exe'
out = []


def P(s=''):
    print(s); out.append(s)


def qfunc(x):
    return 0.5 * erfc(x / math.sqrt(2))


def ber_qpsk(snr_db):
    """QPSK hard decision, Es/N0 per data subcarrier = in-band SNR (see README)"""
    return qfunc(math.sqrt(10 ** (snr_db / 10)))


def snr_for_ber(ber):
    return 10 * math.log10((math.sqrt(2) * erfcinv(2 * ber)) ** 2)


# ------------------------------------------------------------------ V1
def v1():
    P('V1  Python chain (rtl_model) on the ADC vectors of the XSim runs (sim/vivado/build/chain)')
    P('    case               frame  n0 py/xsim   cfo_phase py/xsim  words diff  bits diff  raw err py/xsim')
    ok_all = True
    cases = sorted(d for d in os.listdir(os.path.join(VIV, 'vec')) if d.startswith('c'))
    if not cases:
        P('    NO XSim vectors found -- run sim/vivado/run_chain.tcl'); return False
    for c in cases:
        adc = np.array([RM.R.sx(int(l, 16), 24) for l in open(os.path.join(VIV, 'vec', c, 'adc.hex'))], np.int64)
        ref = np.load(os.path.join(VIV, 'vec', c, 'bits_ref.npy')).reshape(-1, 1792)
        ev = [list(map(int, l.split())) for l in open(os.path.join(VIV, 'out', c, 'sync_ev.txt')) if l.strip()]
        xw = [int(l.split()[0], 16) for l in open(os.path.join(VIV, 'out', c, 'words_out.txt')) if l.strip()]
        frames, _ = RM.receive(adc, 0)
        if len(frames) != len(ev):
            P('    %-18s frame count %d (py) vs %d (xsim)  FAIL' % (c, len(frames), len(ev))); ok_all = False
        for i, (f, e) in enumerate(zip(frames, ev)):
            pw = [w for w, _ in f['words']]
            xs = xw[i * 56:(i + 1) * 56]
            wd = sum(1 for a, b in zip(pw, xs) if a != b)
            bd = sum(bin(a ^ b).count('1') for a, b in zip(pw, xs))
            xbits = RM.R.bits_from_words(xs)
            ep = int(np.sum(f['bits'] != ref[i])); ex = int(np.sum(xbits != ref[i]))
            ok = (f['n0'] == e[3]) and abs(f['phi'] - e[4]) <= 1 and abs(ep - ex) <= 5
            ok_all &= ok
            P('    %-18s %5d  %5d/%-5d   %6d/%-6d     %4d/56    %5d     %4d/%-4d  %s' %
              (c, i, f['n0'], e[3], f['phi'], e[4], wd, bd, ep, ex, 'ok' if ok else 'FAIL'))
    P('    criterion: n0 equal, |cfo_phase diff| <= 1, |raw error diff| <= 5 bits per frame')
    P('    V1 %s' % ('PASS' if ok_all else 'FAIL'))
    return ok_all


# ------------------------------------------------------------------ V2
def _genie_only(args):
    snr, seed = args
    rng = np.random.default_rng(seed)
    info = fec.make_info(rng.integers(0, 256, 109).astype(np.uint8))
    bits, fr, bb, tx = C.build_tx(info, 0)
    clean = C.channel(tx, 'awgn', 0)
    a0, a1 = C.frame_span(len(fr), 0)
    rx, _ = C.add_noise(clean, snr, a0, a1, rng)
    gb = C.genie_bits(rx, clean, len(tx), bits, 0)
    return int(np.sum(gb != bits))


def v2(nfr, pool):
    P('V2  genie receiver, AWGN 1 path, 0 ppm, %d frames per point (1792 bits/frame)' % nfr)
    P('    theory: BER = Q(sqrt(SNR)), SNR = in-band SNR (4 kHz) = Es/N0 of every subcarrier:')
    P('    all 64 active subcarriers carry the same power (QPSK data |x|=1, pilots 1, LTF +-1,')
    P('    SC preamble 32 even bins x sqrt2), the CP has the same power as the symbol and the')
    P('    signal power is averaged over the whole frame, so Es/N0 = SNR * (4000 Hz * 16 ms) / 64 = SNR.')
    P('    (pilot and CP overhead only reduce the bit rate, not the per-subcarrier SNR.)')
    P('    SNR dB   BER genie    errors   BER theory   SNR_eff dB  loss dB')
    ok_all = True; rows = []
    for snr in (6, 7, 8, 9, 10, 11, 12):
        errs = pool.map(_genie_only, [(snr, 1000 * snr + k) for k in range(nfr)])
        ne = sum(errs); nb = 1792 * nfr; ber = ne / nb; th = ber_qpsk(snr)
        eff = snr_for_ber(ber) if ne > 0 else float('nan')
        loss = snr - eff
        inr = 1e-4 <= th <= 1e-2
        ok = (abs(loss) <= 0.3) if inr else True
        ok_all &= ok
        rows.append((snr, ber, th))
        P('    %5.1f   %.3e   %6d    %.3e     %6.2f     %+5.2f %s' %
          (snr, ber, ne, th, eff, loss, ('ok' if ok else 'FAIL') if inr else '(outside 1e-2..1e-4)'))
    P('    criterion: |SNR loss| <= 0.3 dB where the theoretical BER is in 1e-2..1e-4')
    P('    V2 %s' % ('PASS' if ok_all else 'FAIL'))
    return ok_all


# ------------------------------------------------------------------ V3
def v3(use_matlab):
    P('V3  FEC (fec.py = matlab/ofdm_fec_frame.m + sw/ofdm33_app.c fec_decode)')
    rng = np.random.default_rng(7)
    infos = [fec.make_info(rng.integers(0, 256, 109).astype(np.uint8)) for _ in range(300)]
    txb = np.stack([fec.tx_bits(i) for i in infos])
    dinfo, ok, nraw = fec.viterbi(txb)
    good = all(np.array_equal(dinfo[k], infos[k]) for k in range(len(infos))) and ok.all() and (nraw == 0).all()
    P('    noiseless: %d frames, info identical %s, CRC ok %d/%d, corrected bits all 0: %s' %
      (len(infos), good, int(ok.sum()), len(infos), bool((nraw == 0).all())))
    # frames with errors (decoded by Python, optionally by MATLAB)
    nerr = [0, 20, 40, 60, 80, 100, 140, 200]
    rx = []
    for k, ne in enumerate(nerr):
        b = txb[k].copy()
        pos = rng.choice(1792, ne, replace=False); b[pos] ^= 1
        rx.append(b)
    rx = np.stack(rx)
    pi, pok, pn = fec.viterbi(rx)
    mat_ok = None
    if use_matlab and os.path.exists(MATLAB):
        d = os.path.join(RES, 'v3_matlab'); os.makedirs(d, exist_ok=True)
        coded = np.stack([fec.bits_to_bytes(r ^ fec.WHITEN) for r in rx])     # de-whitened bytes
        np.savetxt(os.path.join(d, 'coded.txt'), coded, fmt='%d')
        script = ("addpath('%s'); C = load('%s'); R = zeros(size(C,1), 113);"
                  "for k = 1:size(C,1), [i, ok, n] = ofdm_fec_unframe(uint8(C(k,:))); R(k,:) = [double(i), ok, n]; end;"
                  "writematrix(R, '%s', 'Delimiter', ' ');") % (
            os.path.join(ROOT, 'matlab').replace('\\', '/'), os.path.join(d, 'coded.txt').replace('\\', '/'),
            os.path.join(d, 'matlab_out.txt').replace('\\', '/'))
        try:
            subprocess.run([MATLAB, '-batch', script], check=True, capture_output=True, timeout=600)
            M = np.loadtxt(os.path.join(d, 'matlab_out.txt'))
            mat_ok = True
            for k in range(len(nerr)):
                same = (np.array_equal(M[k, :111].astype(np.uint8), pi[k]) and bool(M[k, 111]) == bool(pok[k])
                        and int(M[k, 112]) == int(pn[k]))
                mat_ok &= same
                P('    %3d channel errors: python CRC %-5s corrected %3d | MATLAB CRC %-5s corrected %3d | info %s' %
                  (nerr[k], bool(pok[k]), pn[k], bool(M[k, 111]), int(M[k, 112]),
                   'identical' if np.array_equal(M[k, :111].astype(np.uint8), pi[k]) else 'DIFFERENT'))
        except Exception as e:      # noqa: BLE001
            P('    MATLAB cross-check failed: %s' % e); mat_ok = False
    else:
        for k in range(len(nerr)):
            P('    %3d channel errors: CRC %-5s corrected %3d' % (nerr[k], bool(pok[k]), pn[k]))
    res = good and (mat_ok is not False)
    P('    V3 %s%s' % ('PASS' if res else 'FAIL', '' if mat_ok is None else ' (MATLAB cross-check %s)' % ('identical' if mat_ok else 'DIFFERENT')))
    return res


if __name__ == '__main__':
    os.makedirs(RES, exist_ok=True)
    t0 = time.time()
    nfr = 300
    if '--v2frames' in sys.argv:
        nfr = int(sys.argv[sys.argv.index('--v2frames') + 1])
    P('Validation of the Monte Carlo receiver model (%s)' % time.strftime('%Y-%m-%d %H:%M'))
    P('=' * 96)
    r1 = v1(); P()
    with Pool(min(14, os.cpu_count())) as pool:
        r2 = v2(nfr, pool)
    P()
    r3 = v3('--nomatlab' not in sys.argv); P()
    P('RESULT: V1 %s, V2 %s, V3 %s  (%.0f s)' % ('PASS' if r1 else 'FAIL', 'PASS' if r2 else 'FAIL',
                                               'PASS' if r3 else 'FAIL', time.time() - t0))
    with open(os.path.join(RES, 'validation.txt'), 'w') as fh:
        fh.write('\n'.join(out) + '\n')
    sys.exit(0 if (r1 and r2 and r3) else 1)

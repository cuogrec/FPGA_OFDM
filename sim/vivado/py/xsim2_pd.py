"""xsim2 C: detection probability Pd vs SNR of ofdm_sync_sc, bit-exact model (sim/mc/rtl_model.sync),
   on exactly the stimulus used by the XSim cases (xsim2_vec.link_bb: frame of the link, AWGN with the
   in-band SNR of sim/mc, ADC -6 dBFS, bit-exact DDC), for thr 180 / 150 / 128 (nb on, rmin 4000).
   Every trial runs the three thresholds on the same noisy baseband (paired comparison).
   Detection: a frame with |n0 - (LEAD + 27)| <= 64 (as sim/mc/mc_run.py).
   False alarms: noise-only baseband (peak -6 dBFS), 500 ms per segment.
usage: python xsim2_pd.py [ntrials=1000] [nnoise=400]
out:   results/xsim2_pd.dat (one row per SNR x thr), results/xsim2_pd_fa.txt
"""
import os, sys, time
import numpy as np
from multiprocessing import Pool

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import xsim2_vec as V                                         # noqa: E402
sys.path.insert(0, os.path.join(V.ROOT, 'sim', 'mc'))
import rtl_model as RM                                        # noqa: E402

RES = os.path.normpath(os.path.join(HERE, '..', 'results'))
THRS = (180, 150, 128)
SNRS = list(range(0, 11))
NOM = 777 + 27
CFO_LSB = 8000.0 / (2 * 64) / 8192.0


def trial(args):
    snr, seed = args
    re, im, meta = V.link_bb(seed, float(snr), 0.0)
    out = []
    for t in THRS:
        fr = RM.sync(re, im, thr=t)
        hit = [f for f in fr if abs(f['n0'] - NOM) <= 64]
        f = hit[0] if hit else None
        out.append(dict(thr=t, det=bool(hit), nfalse=len(fr) - len(hit),
                        dn0=(f['n0'] - meta['n0_true']) if (f and meta['n0_true'] is not None) else None,
                        cfo=f['phi'] * CFO_LSB if f else None, plat=(f['d2'] - f['d1'] + 1) if f else None))
    return snr, seed, out


def noise(seed):
    re, im, meta = V.link_bb(seed, None, 0.0, noise_only_ms=500)
    res = {}
    for t in THRS:
        fr, tr = RM.sync(re, im, thr=t, want_trace=True)
        M = 2.0 * tr['pabs'][200:] / np.maximum(tr['R'][200:], 1)
        res[t] = (len(fr), float(M.max()))
    return res


def wilson(k, n, z=1.96):
    if n == 0:
        return (np.nan, np.nan)
    p = k / n; d = 1 + z * z / n
    c = (p + z * z / (2 * n)) / d; h = z * np.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
    return max(0.0, c - h), min(1.0, c + h)


def main():
    nt = int(sys.argv[1]) if len(sys.argv) > 1 else 1000
    nn = int(sys.argv[2]) if len(sys.argv) > 2 else 400
    t0 = time.time()
    jobs = [(s, 1000003 * (s + 1) + k) for s in SNRS for k in range(nt)]
    with Pool(max(1, (os.cpu_count() or 2) - 2)) as pool:
        recs = pool.map(trial, jobs, chunksize=20)
        fa = pool.map(noise, [9000000 + k for k in range(nn)], chunksize=10)
    rows = []
    for s in SNRS:
        for i, t in enumerate(THRS):
            r = [o[i] for (sn, _, o) in recs if sn == s]
            k = sum(x['det'] for x in r); n = len(r)
            lo, hi = wilson(k, n)
            dn = np.array([x['dn0'] for x in r if x['det'] and x['dn0'] is not None], float)
            cf = np.array([x['cfo'] for x in r if x['det']], float)
            pl = np.array([x['plat'] for x in r if x['det']], float)
            rows.append((s, t, n, k, k / n, lo, hi, sum(x['nfalse'] for x in r),
                         np.nanstd(dn) if len(dn) else np.nan, np.nanmean(np.abs(dn)) if len(dn) else np.nan,
                         np.sqrt(np.mean(cf ** 2)) if len(cf) else np.nan, np.mean(pl) if len(pl) else np.nan))
    os.makedirs(RES, exist_ok=True)
    with open(os.path.join(RES, 'xsim2_pd.dat'), 'w') as fh:
        fh.write('# xsim2_pd.py: Pd of ofdm_sync_sc (bit-exact model), stimulus = xsim2_vec.link_bb, CFO 0, '
                 'nb on, rmin 4000; %d trials per SNR, paired over thr\n' % nt)
        fh.write('snr thr n ndet pd pd_lo pd_hi nfalse n0err_std n0err_meanabs cfo_rms_hz plateau_mean\n')
        for r in rows:
            fh.write('%d %d %d %d %.4f %.4f %.4f %d %.3f %.3f %.3f %.1f\n' % r)
    with open(os.path.join(RES, 'xsim2_pd_fa.txt'), 'w') as fh:
        fh.write('# false alarms, noise only (peak -6 dBFS), %d x 500 ms = %.0f s\n' % (nn, nn * 0.5))
        fh.write('thr detections rate_per_hour max_metric\n')
        for t in THRS:
            d = sum(x[t][0] for x in fa); m = max(x[t][1] for x in fa)
            fh.write('%d %d %.2f %.4f\n' % (t, d, d / (nn * 0.5) * 3600, m))
    print(open(os.path.join(RES, 'xsim2_pd.dat')).read())
    print(open(os.path.join(RES, 'xsim2_pd_fa.txt')).read())
    print('time %.0f s' % (time.time() - t0))


if __name__ == '__main__':
    main()

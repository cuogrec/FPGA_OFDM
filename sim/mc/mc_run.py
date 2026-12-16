"""Monte Carlo runs R1..R4 of the 33 kHz OFDM receiver model.
usage: python mc_run.py [--quick] [--workers N] [--only R1,R2,R3,R4] [--budget-min 120] [--seed S]
Outputs in results/: ber_awgn.dat ber_4tap.dat sync.dat falsealarm.txt ltf_rep.dat doppler.dat
                     summary.md trials_*.jsonl run_log.txt, quick-look PNGs (via MATLAB, if present)"""
import argparse, json, math, os, subprocess, sys, time, warnings
import numpy as np
from multiprocessing import Pool

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mc_chain as C                      # noqa: E402
from scipy.special import erfc, erfcinv   # noqa: E402
from scipy.stats import beta              # noqa: E402

RES = os.path.join(HERE, 'results')
warnings.filterwarnings('ignore', category=RuntimeWarning)   # nan statistics of points with Pd = 0
MATLAB = r'C:\Program Files\MATLAB\R2024b\bin\matlab.exe'
LOG = []


def log(s=''):
    print(s, flush=True); LOG.append(s)


# ------------------------------------------------------------------ statistics
def wilson(k, n, z=1.96):
    if n == 0:
        return float('nan'), float('nan')
    p = k / n; d = 1 + z * z / n
    c = (p + z * z / (2 * n)) / d; h = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
    return max(0.0, c - h), min(1.0, c + h)


def clopper(k, n, a=0.05):
    if n == 0:
        return float('nan'), float('nan')
    lo = 0.0 if k == 0 else beta.ppf(a / 2, k, n - k + 1)
    hi = 1.0 if k == n else beta.ppf(1 - a / 2, k + 1, n - k)
    return lo, hi


def upper95_zero(n):
    return 1 - 0.05 ** (1.0 / n) if n else float('nan')     # ~ 3/n


def qpsk_theory(snr_db):
    return 0.5 * erfc(math.sqrt(10 ** (snr_db / 10)) / math.sqrt(2))


def cross(x, y, target, log_y=True):
    """first x where y falls below target (linear interp. in log y); None if never"""
    for i in range(1, len(x)):
        y0, y1 = y[i - 1], y[i]
        if y0 is None or y1 is None or not np.isfinite(y0) or not np.isfinite(y1):
            continue
        if y0 >= target > y1 or (y1 == 0 and y0 >= target):
            if y1 <= 0:
                return x[i]
            if log_y:
                a, b, t = math.log10(y0), math.log10(y1), math.log10(target)
            else:
                a, b, t = y0, y1, target
            return x[i - 1] + (x[i] - x[i - 1]) * (a - t) / (a - b)
    return None


# ------------------------------------------------------------------ workers
def _trial(args):
    cfg, seed = args
    r = C.trial(cfg, seed)
    r['cfg'] = cfg
    return r


def _noise(args):
    sigma, nsec, seed = args
    return C.noise_only_segment(sigma, nsec, seed)


def _genie(args):
    """genie receiver only (no RTL chain): (raw errors, coded errors, frame ok)"""
    chan, ppm, snr, seed = args
    rng = np.random.default_rng(seed)
    info = C.fec.make_info(rng.integers(0, 256, 109).astype(np.uint8))
    bits, fr, bb, tx = C.build_tx(info, 0)
    clean = C.channel(tx, chan, ppm)
    a0, a1 = C.frame_span(len(fr), ppm)
    rx, _ = C.add_noise(clean, snr, a0, a1, rng)
    gb = C.genie_bits(rx, clean, len(tx), bits, 0)
    gi, ok, _ = C.fec.viterbi(gb[None, :])
    ce = int(np.sum(C.fec.bytes_to_bits(gi[0]) != C.fec.bytes_to_bits(info)))
    return int(np.sum(gb != bits)), ce, bool(ok[0]) and ce == 0


def run_point(pool, cfg, seed0, nmin, nmax, nerr_stop, batch):
    recs = []; k = 0
    while True:
        n = min(batch, nmax - k)
        recs += pool.map(_trial, [(cfg, seed0 + k + j) for j in range(n)], chunksize=2)
        k += n
        fe = sum(1 for r in recs if (not r['det']) or (not r['crc_ok']) or r['undetected'])
        if k >= nmax or (k >= nmin and fe >= nerr_stop):
            return recs


def point_stats(recs, snr):
    n = len(recs); det = [r for r in recs if r['det']]
    nd = len(det)
    nb_raw = 1792 * nd; ne_raw = sum(r['raw_err'] for r in det)
    nb_cod = 888 * nd; ne_cod = sum(r['coded_err'] for r in det)
    fe = sum(1 for r in recs if (not r['det']) or (not r['crc_ok']) or r['undetected'])
    und = sum(1 for r in recs if r['undetected'])
    g_ne = sum(r['g_raw_err'] for r in recs); g_nb = 1792 * n
    g_fe = sum(1 for r in recs if not r['g_crc_ok'] or r['g_coded_err'] > 0)
    g_cod = sum(r['g_coded_err'] for r in recs)
    lo, hi = wilson(ne_raw, nb_raw)
    ber_cod = ne_cod / nb_cod if nb_cod else float('nan')
    cod_hi = wilson(ne_cod, nb_cod)[1] if ne_cod else upper95_zero(nb_cod)
    fer = fe / n; flo, fhi = clopper(fe, n)
    pd = nd / n; plo, phi = clopper(nd, n)
    return dict(snr=snr, ber_raw=ne_raw / nb_raw if nb_raw else float('nan'), ber_raw_lo=lo, ber_raw_hi=hi,
                ber_coded=ber_cod, ber_coded_hi=cod_hi, fer=fer, fer_lo=flo, fer_hi=fhi if fe else upper95_zero(n),
                pd=pd, pd_lo=plo, pd_hi=phi, ber_genie=g_ne / g_nb, ber_genie_coded=g_cod / (888 * n),
                fer_genie=g_fe / n, nframes=n, ndet=nd, nbits=nb_raw, nerr_raw=ne_raw, nerr_coded=ne_cod,
                nfer=fe, n_undetected=und, n_false=sum(r['n_false'] for r in recs))


def write_dat(path, rows, cols, theory=False):
    with open(path, 'w') as fh:
        fh.write(' '.join(cols) + '\n')
        for r in rows:
            vals = []
            for c in cols:
                v = r.get(c, float('nan'))
                if c == 'ber_theory':
                    v = qpsk_theory(r['snr']) if theory else float('nan')
                vals.append(('%d' % v) if isinstance(v, (int, np.integer)) and not isinstance(v, bool) else '%.6g' % v)
            fh.write(' '.join(vals) + '\n')


BER_COLS = ['snr', 'ber_raw', 'ber_raw_lo', 'ber_raw_hi', 'ber_coded', 'ber_coded_hi', 'fer', 'pd', 'ber_genie',
            'ber_theory', 'nframes', 'nbits', 'nerr_raw', 'nerr_coded',
            'fer_lo', 'fer_hi', 'pd_lo', 'pd_hi', 'fer_genie', 'ber_genie_coded', 'ndet', 'nfer', 'n_undetected', 'n_false']


# ------------------------------------------------------------------ main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--quick', action='store_true')
    ap.add_argument('--workers', type=int, default=max(1, min(14, (os.cpu_count() or 2) - 2)))
    ap.add_argument('--only', default='R1,R2,R3,R4')
    ap.add_argument('--budget-min', type=float, default=120.0)
    ap.add_argument('--seed', type=int, default=20261201)
    a = ap.parse_args()
    only = set(a.only.split(','))
    os.makedirs(RES, exist_ok=True)
    q = a.quick
    t_start = time.time()
    log('mc_run %s  seed %d  workers %d  quick %s  (%s)' % (a.only, a.seed, a.workers, q, time.strftime('%Y-%m-%d %H:%M')))

    # ---- plan ----
    # AWGN: the requested 0..14 dB, extended to 30 dB so that the RTL chain reaches raw BER 1e-3 / 1e-4
    R1 = [('awgn', 0, list(range(0, 15, 2)) if q else list(range(0, 21)) + list(range(22, 31, 2))),
          ('4tap', 40, list(range(6, 33, 4 if q else 2)))]
    G_GRID = {'awgn': np.arange(3.0, 14.01, 1.0 if q else 0.5), '4tap': np.arange(6.0, 24.01, 2.0 if q else 0.5)}
    G_N = 100 if q else 1000
    NMIN, NMAX, NSTOP, BATCH = (30, 60, 10, 30) if q else (300, 1000, 50, 100)
    R3_F, R3_M, R3_N = [0.0, 0.5, 1.0, 2.0], [0, 8, 4], (20 if q else 200)
    R4_P = [-3000, -2500, -2000, -1900, -1850, -1750, -1500, -1000, -500, 0, 500, 1000, 1500, 1750, 1850, 1900, 2000, 2500, 3000]
    R4_N = 15 if q else 100
    FA_SEC = 20 if q else 300
    with Pool(a.workers) as pool:
        # throughput calibration
        t0 = time.time()
        pool.map(_trial, [(dict(chan='4tap', snr=20, ppm=40), 999000000 + k) for k in range(2 * a.workers)])
        rate = 2 * a.workers / (time.time() - t0)
        n_max = 0
        if 'R1' in only:
            n_max += sum(len(s) for _, _, s in R1) * NMAX
        if 'R3' in only:
            n_max += len(R3_F) * len(R3_M) * R3_N
        if 'R4' in only:
            n_max += len(R4_P) * R4_N
        est = n_max / rate / 60
        log('throughput %.1f trials/s -> worst case %d trials = %.1f min (+ false alarm ~%d s noise x 5 levels)' %
            (rate, n_max, est, FA_SEC))
        if est > a.budget_min and not q:
            scale = a.budget_min / est
            NMAX = max(NMIN, int(NMAX * scale)); R3_N = max(100, int(R3_N * scale)); R4_N = max(50, int(R4_N * scale))
            log('  over budget (%.0f min): max frames reduced to R1 %d, R3 %d, R4 %d' % (a.budget_min, NMAX, R3_N, R4_N))

        stats = {}; gstats = {}
        # ---------------- R1 ----------------
        if 'R1' in only:
            for ci, (chan, ppm, snrs) in enumerate(R1):
                rows = []; allrecs = []
                for si, snr in enumerate(snrs):
                    tp = time.time()
                    cfg = dict(chan=chan, snr=float(snr), ppm=ppm)
                    recs = run_point(pool, cfg, a.seed + 10 ** 7 * (ci + 1) + 10 ** 4 * si, NMIN, NMAX, NSTOP, BATCH)
                    st = point_stats(recs, snr); rows.append(st); allrecs += recs
                    log('R1 %-4s %4.1f dB: %4d fr  Pd %.3f  BERraw %.2e (genie %.2e)  BERcod %.2e  FER %.3f (genie %.3f)  undet %d  %.0fs'
                        % (chan, snr, st['nframes'], st['pd'], st['ber_raw'], st['ber_genie'], st['ber_coded'],
                           st['fer'], st['fer_genie'], st['n_undetected'], time.time() - tp))
                stats[chan] = (rows, allrecs)
                write_dat(os.path.join(RES, 'ber_%s.dat' % chan), rows, BER_COLS, theory=(chan == 'awgn'))
                with open(os.path.join(RES, 'trials_R1_%s.jsonl' % chan), 'w') as fh:
                    for r in allrecs:
                        fh.write(json.dumps(r) + '\n')
                # genie-only fine sweep (0.5 dB) for accurate reference crossings
                grows = []; tp = time.time()
                for gi_, snr in enumerate(G_GRID[chan]):
                    rr = pool.map(_genie, [(chan, ppm, float(snr), a.seed + 7 * 10 ** 8 + 10 ** 7 * ci + 10 ** 4 * gi_ + k)
                                           for k in range(G_N)], chunksize=8)
                    ne = sum(r[0] for r in rr); nc = sum(r[1] for r in rr); nf = sum(1 for r in rr if not r[2])
                    grows.append(dict(snr=float(snr), ber_raw=ne / (1792.0 * G_N), ber_coded=nc / (888.0 * G_N),
                                      fer=nf / G_N, fer_hi=clopper(nf, G_N)[1] if nf else upper95_zero(G_N),
                                      nframes=G_N, nerr_raw=ne, nerr_coded=nc, nfer=nf))
                write_dat(os.path.join(RES, 'genie_%s.dat' % chan), grows,
                          ['snr', 'ber_raw', 'ber_coded', 'fer', 'fer_hi', 'nframes', 'nerr_raw', 'nerr_coded', 'nfer'])
                gstats[chan] = grows
                log('R1 %-4s genie sweep %.1f..%.1f dB step %.1f, %d frames/point: %.0fs' %
                    (chan, G_GRID[chan][0], G_GRID[chan][-1], G_GRID[chan][1] - G_GRID[chan][0], G_N, time.time() - tp))

        # ---------------- R2: sync from R1 frames + false alarms ----------------
        sync_rows = []
        if 'R1' in only:
            for code, chan in ((0, 'awgn'), (1, '4tap')):
                rows, recs = stats[chan]
                for st in rows:
                    rr = [r for r in recs if r['cfg']['snr'] == st['snr']]
                    det = [r for r in rr if r['det']]
                    ce = np.array([r['cfo_hz'] - r['cfo_true_hz'] for r in det]) if det else np.array([np.nan])
                    dn = np.array([r['n0'] - r['n0_ref'] for r in det if r['n0_ref'] is not None]) if det else np.array([np.nan])
                    sync_rows.append(dict(chan=code, snr=st['snr'], pd=st['pd'], pd_lo=st['pd_lo'], pd_hi=st['pd_hi'],
                                          cfo_rms_hz=float(np.sqrt(np.nanmean(ce ** 2))), cfo_mean_hz=float(np.nanmean(ce)),
                                          cfo_maxabs_hz=float(np.nanmax(np.abs(ce))), n0_mean=float(np.nanmean(dn)),
                                          n0_std=float(np.nanstd(dn)), n0_min=float(np.nanmin(dn)), n0_max=float(np.nanmax(dn)),
                                          nframes=st['nframes'], ndet=st['ndet'], n_false=st['n_false']))
            write_dat(os.path.join(RES, 'sync.dat'), sync_rows,
                      ['chan', 'snr', 'pd', 'pd_lo', 'pd_hi', 'cfo_rms_hz', 'cfo_mean_hz', 'cfo_maxabs_hz',
                       'n0_mean', 'n0_std', 'n0_min', 'n0_max', 'nframes', 'ndet', 'n_false'])
        fa = []
        if 'R2' in only:
            # noise levels: ADC noise of frame trials at these SNRs (AWGN, -6 dBFS normalisation), and
            # a "silence with full AGC" level (noise peak at -6 dBFS)
            levels = []
            for snr in (0, 10, 20, 30):
                rr = [C.trial(dict(chan='awgn', snr=float(snr), ppm=0), 888000 + k, genie=False) for k in range(4)]
                levels.append(('as SNR %d dB' % snr, float(np.median([math.sqrt(r['sig2']) * r['adc_scale'] for r in rr]))))
            levels.append(('noise peak -6 dBFS', 0.5 * 2 ** 23 / 5.0))
            seg = 10.0
            for li, (name, sg) in enumerate(levels):
                tp = time.time()
                nseg = int(math.ceil(FA_SEC / seg))
                res = pool.map(_noise, [(sg, seg, a.seed + 5 * 10 ** 8 + 1000 * li + k) for k in range(nseg)])
                ndet = sum(r['n_det'] for r in res)
                fa.append(dict(name=name, sigma=sg, sec=nseg * seg, ndet=ndet, rmean=np.mean([r['rmean'] for r in res]),
                               rmax=max(r['rmax'] for r in res), n_above=sum(r['n_above'] for r in res),
                               mmax=max(r['metric_max'] for r in res)))
                log('R2 false alarm %-20s sigma_adc %9.1f LSB: %4.0f s, detections %d, samples above %d, max 2|P|/R %.3f, '
                    'mean R %.0f (rmin 4000)  %.0fs' % (name, sg, nseg * seg, ndet, fa[-1]['n_above'], fa[-1]['mmax'],
                                                         fa[-1]['rmean'], time.time() - tp))
            with open(os.path.join(RES, 'falsealarm.txt'), 'w') as fh:
                fh.write('# false alarms: noise only at the ADC (no frame), thr 180 (2|P|/R >= 0.703), rmin 4000\n')
                fh.write('level sigma_adc_lsb seconds detections rate_per_hour samples_above max_metric mean_R\n')
                for r in fa:
                    fh.write('"%s" %.1f %.0f %d %.3g %d %.4f %.0f\n' % (r['name'], r['sigma'], r['sec'], r['ndet'],
                             r['ndet'] / r['sec'] * 3600, r['n_above'], r['mmax'], r['rmean']))

        # ---------------- R3: repeated LTF under fading ----------------
        r3 = []
        if 'R3' in only:
            for fi, fd in enumerate(R3_F):
                for mi, Mr in enumerate(R3_M):
                    tp = time.time()
                    cfg = dict(chan='4tap', snr=20.0, ppm=40, fade=fd, ltf_rep=Mr)
                    recs = pool.map(_trial, [(cfg, a.seed + 3 * 10 ** 8 + 10 ** 5 * (fi * 3 + mi) + k) for k in range(R3_N)],
                                    chunksize=2)
                    det = [r for r in recs if r['det']]
                    b = np.array([r['raw_err'] / 1792 for r in det]) if det else np.array([np.nan])
                    fe = sum(1 for r in recs if (not r['det']) or (not r['crc_ok']) or r['undetected'])
                    flo, fhi = clopper(fe, len(recs))
                    per = C.frame_syms(Mr) * 0.020 + 0.150
                    row = dict(fade=fd, M=Mr, ber_raw_mean=float(np.mean(b)), ber_raw_p95=float(np.percentile(b, 95)),
                               ber_raw_worst=float(np.max(b)), fer=fe / len(recs), fer_lo=flo,
                               fer_hi=fhi if fe else upper95_zero(len(recs)), pd=len(det) / len(recs),
                               frame_s=per, goodput_bps=(1 - fe / len(recs)) * 106 * 8 / per,
                               ber_genie=np.mean([r['g_raw_err'] / 1792 for r in recs]), nframes=len(recs))
                    r3.append(row)
                    log('R3 fade %.1f Hz M %d: BERraw mean %.2e p95 %.2e worst %.2e  FER %.3f  goodput %.0f b/s  %.0fs' %
                        (fd, Mr, row['ber_raw_mean'], row['ber_raw_p95'], row['ber_raw_worst'], row['fer'],
                         row['goodput_bps'], time.time() - tp))
            write_dat(os.path.join(RES, 'ltf_rep.dat'), r3,
                      ['fade', 'M', 'ber_raw_mean', 'ber_raw_p95', 'ber_raw_worst', 'fer', 'fer_lo', 'fer_hi', 'pd',
                       'frame_s', 'goodput_bps', 'ber_genie', 'nframes'])

        # ---------------- R4: clock offset ----------------
        r4 = []
        if 'R4' in only:
            for pi_, ppm in enumerate(R4_P):
                tp = time.time()
                cfg = dict(chan='4tap', snr=25.0, ppm=ppm)
                recs = pool.map(_trial, [(cfg, a.seed + 4 * 10 ** 8 + 10 ** 5 * pi_ + k) for k in range(R4_N)], chunksize=2)
                det = [r for r in recs if r['det']]
                fe = sum(1 for r in recs if (not r['det']) or (not r['crc_ok']) or r['undetected'])
                ce = np.array([r['cfo_hz'] - r['cfo_true_hz'] for r in det]) if det else np.array([np.nan])
                row = dict(ppm=ppm, v_mps=ppm * 1e-6 * 1500, cfo_true_hz=ppm * 1e-6 * 33000, pd=len(det) / len(recs),
                           ber_raw=(sum(r['raw_err'] for r in det) / (1792 * len(det))) if det else float('nan'),
                           fer=fe / len(recs), cfo_rms_hz=float(np.sqrt(np.nanmean(ce ** 2))),
                           ber_genie=np.mean([r['g_raw_err'] / 1792 for r in recs]), nframes=len(recs))
                r4.append(row)
                log('R4 %+5d ppm (v %+.2f m/s, CFO %+.1f Hz): Pd %.2f  BERraw %.2e  FER %.2f  CFO err rms %.2f Hz  %.0fs' %
                    (ppm, row['v_mps'], row['cfo_true_hz'], row['pd'], row['ber_raw'], row['fer'], row['cfo_rms_hz'],
                     time.time() - tp))
            write_dat(os.path.join(RES, 'doppler.dat'), r4,
                      ['ppm', 'v_mps', 'cfo_true_hz', 'pd', 'ber_raw', 'fer', 'cfo_rms_hz', 'ber_genie', 'nframes'])

    elapsed = time.time() - t_start
    log('total %.1f min' % (elapsed / 60))
    write_summary(a, stats, gstats, sync_rows, fa, r3, r4, elapsed, NMIN, NMAX, NSTOP)
    with open(os.path.join(RES, 'run_log.txt'), 'w') as fh:
        fh.write('\n'.join(LOG) + '\n')
    make_plots()


# ------------------------------------------------------------------ summary
def write_summary(a, stats, gstats, sync_rows, fa, r3, r4, elapsed, NMIN, NMAX, NSTOP):
    L = []
    L.append('# Monte Carlo -- bo thu OFDM thuy am 33 kHz (mo hinh trung bit voi XSim)\n')
    L.append('- seed %d, %s, chay %.1f phut, %d tien trinh%s' % (a.seed, time.strftime('%Y-%m-%d %H:%M'), elapsed / 60,
             a.workers, ' (**--quick**)' if a.quick else ''))
    L.append('- R1: moi diem >= %d khung, dung som khi >= %d khung loi sau giai ma, toi da %d khung' % (NMIN, NSTOP, NMAX))
    L.append('- SNR = SNR trong bang 4 kHz (cong suat tin hieu tren thoi gian khung / nhieu trong bang chiem dung); '
             'xem README ve quy doi sang SNR danh dinh cua gen_vectors.py')
    v = os.path.join(RES, 'validation.txt')
    if os.path.exists(v):
        lines = open(v).read().splitlines()
        L.append('\n## Kiem tra V1-V3 (results/validation.txt)\n')
        L += ['    ' + l for l in lines if l.strip().startswith(('V1 ', 'V2 ', 'V3 ', 'RESULT'))]
    if stats:
        L.append('\n## R1 -- BER / FER\n')
        L.append('| kenh | ton that thuc hien @ BER tho 1e-3 | @ FER 1e-2 | do loi ma @ BER 1e-4 (cung SNR / theo Eb/N0) | SNR cho Pd >= 99% |')
        L.append('|---|---|---|---|---|')
        for chan, (rows, _) in stats.items():
            x = [r['snr'] for r in rows]
            s_raw = cross(x, [r['ber_raw'] for r in rows], 1e-3)
            s_fer = cross(x, [r['fer'] for r in rows], 1e-2)
            if chan in gstats:                     # genie from the 0.5 dB sweep (zero-error points: 95 % bound)
                gx = [r['snr'] for r in gstats[chan]]
                s_graw = cross(gx, [r['ber_raw'] for r in gstats[chan]], 1e-3)
                s_gfer = cross(gx, [r['fer'] if r['nfer'] else r['fer_hi'] for r in gstats[chan]], 1e-2)
            else:
                s_graw = cross(x, [r['ber_genie'] for r in rows], 1e-3); s_gfer = cross(x, [r['fer_genie'] for r in rows], 1e-2)
            s_u = cross(x, [r['ber_raw'] if r['nerr_raw'] else r['ber_raw_hi'] for r in rows], 1e-4)
            s_c = cross(x, [r['ber_coded'] if r['nerr_coded'] else r['ber_coded_hi'] for r in rows], 1e-4)
            pd99 = None
            for r in rows:
                if r['pd'] >= 0.99:
                    pd99 = r['snr']; break

            def f(v):
                return '%.1f dB' % v if v is not None else 'n/a'
            loss1 = f(s_raw - s_graw) if (s_raw is not None and s_graw is not None) else 'n/a (%s / genie %s)' % (f(s_raw), f(s_graw))
            loss2 = f(s_fer - s_gfer) if (s_fer is not None and s_gfer is not None) else 'n/a (%s / genie %s)' % (f(s_fer), f(s_gfer))
            cg = ('%.1f dB / %.1f dB' % (s_u - s_c, s_u - s_c - 3.01)) if (s_u is not None and s_c is not None) else \
                 'n/a (BER tho 1e-4 o %s, BER ma 1e-4 o %s)' % (f(s_u), f(s_c))
            L.append('| %s | %s (chuoi %s, genie %s) | %s (chuoi %s, genie %s) | %s | %s |' %
                     (chan, loss1, f(s_raw), f(s_graw), loss2, f(s_fer), f(s_gfer), cg, f(pd99)))
        L.append('\nSo khung CRC dung nhung sai bit (khong phat hien duoc): ' +
                 ', '.join('%s %d' % (c, sum(r['n_undetected'] for r in rows)) for c, (rows, _) in stats.items()))
    if sync_rows:
        L.append('\n## R2 -- dong bo\n')
        L.append('| kenh | SNR | Pd | CFO rms (Hz) | n0 - n0_ref: TB / std / min / max |')
        L.append('|---|---|---|---|---|')
        for r in sync_rows:
            if r['snr'] in (0, 4, 6, 8, 10, 12, 14, 16, 20, 24, 30) or r['chan'] == 1 and r['snr'] in (10, 20, 30):
                L.append('| %s | %g | %.3f | %.3f | %.2f / %.2f / %.0f / %.0f |' % ('AWGN' if r['chan'] == 0 else '4 tia 40ppm',
                         r['snr'], r['pd'], r['cfo_rms_hz'], r['n0_mean'], r['n0_std'], r['n0_min'], r['n0_max']))
        L.append('\nSai so CFO hieu dung: ' + ', '.join(
            '%s %g dB: %.3f Hz' % ('AWGN' if r['chan'] == 0 else '4 tia', r['snr'], r['cfo_rms_hz'])
            for r in sync_rows if r['snr'] in (10, 20, 30)))
    if fa:
        L.append('\n## R2 -- bao dong gia (chi co nhieu)\n')
        L.append('| muc nhieu | sigma ADC (LSB) | thoi gian | so lan phat hien | mau "above" | max 2abs(P)/R | R trung binh |')
        L.append('|---|---|---|---|---|---|---|')
        for r in fa:
            L.append('| %s | %.0f | %.0f s | %d | %d | %.3f | %.0f |' % (r['name'], r['sigma'], r['sec'], r['ndet'],
                     r['n_above'], r['mmax'], r['rmean']))
    if r3:
        L.append('\n## R3 -- lap LTF (4 tia, 40 ppm, 20 dB, tia phan xa dao dong cos(2 pi f t + phase ngau nhien))\n')
        L.append('| f dao dong | M | BER tho TB | p95 | xau nhat | FER | Pd | toc do co ich (b/s) |')
        L.append('|---|---|---|---|---|---|---|---|')
        for r in r3:
            L.append('| %s | %d | %.2e | %.2e | %.2e | %.3f | %.3f | %.0f |' % ('tinh' if r['fade'] == 0 else '%.1f Hz' % r['fade'],
                     r['M'], r['ber_raw_mean'], r['ber_raw_p95'], r['ber_raw_worst'], r['fer'], r['pd'], r['goodput_bps']))
        L.append('\nToc do co ich = (1 - FER) x 106 byte van ban x 8 / (so ky hieu x 20 ms + 150 ms khoang cach), nhu test_ltf.m.')
    if r4:
        L.append('\n## R4 -- lech dong ho (4 tia, 25 dB)\n')
        L.append('| ppm | v (m/s) | CFO that (Hz) | Pd | BER tho | FER | CFO rms err (Hz) |')
        L.append('|---|---|---|---|---|---|---|')
        for r in r4:
            L.append('| %+d | %+.2f | %+.1f | %.2f | %.2e | %.2f | %.2f |' % (r['ppm'], r['v_mps'], r['cfo_true_hz'], r['pd'],
                     r['ber_raw'], r['fer'], r['cfo_rms_hz']))
        ok = [r for r in r4 if r['fer'] <= 0.01 and r['pd'] >= 0.99]
        if ok:
            pos = max([r['ppm'] for r in ok if r['ppm'] >= 0] or [0]); neg = min([r['ppm'] for r in ok if r['ppm'] <= 0] or [0])
            L.append('\nGioi han (FER <= 1%% va Pd >= 99%% tren luoi diem): %+d ... %+d ppm, tuong ung v = %.2f ... %.2f m/s '
                     '(v = ppm x 1e-6 x 1500 m/s). Gioi han ly thuyet cua uoc luong CFO Schmidl-Cox: |df| < 62.5 Hz '
                     '<=> |ppm| < 1894.' % (neg, pos, neg * 1.5e-3, pos * 1.5e-3))
    with open(os.path.join(RES, 'summary.md'), 'w', encoding='utf-8') as fh:
        fh.write('\n'.join(L) + '\n')


# ------------------------------------------------------------------ quick-look plots (MATLAB)
PLOT_M = r"""
function mc_plots(d)
f = figure('Visible','off','Position',[0 0 1200 500]);
for k = 1:2
  nm = {'awgn','4tap'};  fn = fullfile(d, ['ber_' nm{k} '.dat']);
  if ~isfile(fn), continue; end
  T = readtable(fn, 'FileType','text', 'Delimiter',' ');
  subplot(1,2,k);
  semilogy(T.snr, T.ber_raw, 'o-', T.snr, T.ber_genie, 's--', T.snr, T.ber_coded, 'd-', T.snr, T.fer, '^-'); hold on;
  lg = {'BER raw','BER genie (R1 frames)','BER coded','FER'};
  if k == 1, semilogy(T.snr, T.ber_theory, 'k:'); lg{end+1} = 'QPSK theory'; end
  gf = fullfile(d, ['genie_' nm{k} '.dat']);
  if isfile(gf)
    G = readtable(gf, 'FileType','text', 'Delimiter',' ');
    semilogy(G.snr, G.ber_raw, 'k--', G.snr, max(G.fer, 1e-6), 'k-.'); lg = [lg, {'genie BER (0.5 dB)','genie FER'}];
  end
  grid on; xlabel('SNR (dB, 4 kHz)'); ylim([1e-6 1]); title(['R1 ' nm{k}]);
  legend(lg, 'Location','southwest');
end
exportgraphics(f, fullfile(d, 'R1_ber.png')); close(f);
fn = fullfile(d, 'sync.dat');
if isfile(fn)
  T = readtable(fn, 'FileType','text', 'Delimiter',' ');
  f = figure('Visible','off','Position',[0 0 1200 400]);
  for c = 0:1
    S = T(T.chan == c, :);
    subplot(1,3,1); plot(S.snr, S.pd, 'o-'); hold on; grid on; title('Pd'); xlabel('SNR');
    subplot(1,3,2); semilogy(S.snr, S.cfo_rms_hz, 'o-'); hold on; grid on; title('CFO rms err (Hz)'); xlabel('SNR');
    subplot(1,3,3); errorbar(S.snr, S.n0_mean, S.n0_std, 'o-'); hold on; grid on; title('n0 - n0ref'); xlabel('SNR');
  end
  legend({'AWGN','4 tap'}); exportgraphics(f, fullfile(d, 'R2_sync.png')); close(f);
end
fn = fullfile(d, 'ltf_rep.dat');
if isfile(fn)
  T = readtable(fn, 'FileType','text', 'Delimiter',' ');
  f = figure('Visible','off','Position',[0 0 1200 400]);
  fs = unique(T.fade); Ms = [0 8 4];
  B = zeros(numel(fs), 3); F = B;
  for i = 1:numel(fs), for j = 1:3, r = T(T.fade == fs(i) & T.M == Ms(j), :); B(i,j) = r.ber_raw_mean; F(i,j) = r.fer; end, end
  subplot(1,2,1); bar(categorical(string(fs)), B); set(gca,'YScale','log'); grid on; title('R3 BER raw mean'); legend('M=0','M=8','M=4');
  subplot(1,2,2); bar(categorical(string(fs)), F); grid on; title('R3 FER'); legend('M=0','M=8','M=4');
  exportgraphics(f, fullfile(d, 'R3_ltf.png')); close(f);
end
fn = fullfile(d, 'doppler.dat');
if isfile(fn)
  T = readtable(fn, 'FileType','text', 'Delimiter',' ');
  f = figure('Visible','off','Position',[0 0 900 400]);
  yyaxis left; plot(T.ppm, T.pd, 'o-', T.ppm, T.fer, 's-'); ylabel('Pd / FER');
  yyaxis right; semilogy(T.ppm, max(T.ber_raw, 1e-5), 'd-'); ylabel('BER raw');
  grid on; xlabel('ppm'); title('R4 clock offset, 25 dB, 4 tap');
  exportgraphics(f, fullfile(d, 'R4_doppler.png')); close(f);
end
end
"""


def make_plots():
    if not os.path.exists(MATLAB):
        log('MATLAB not found: no PNG'); return
    with open(os.path.join(RES, 'mc_plots.m'), 'w') as fh:
        fh.write(PLOT_M)
    try:
        subprocess.run([MATLAB, '-batch', "cd('%s'); mc_plots('%s')" % (RES.replace('\\', '/'), RES.replace('\\', '/'))],
                       check=True, capture_output=True, timeout=900)
        log('PNG: ' + ', '.join(f for f in os.listdir(RES) if f.endswith('.png')))
    except Exception as e:      # noqa: BLE001
        log('plotting failed: %s' % e)


if __name__ == '__main__':
    main()

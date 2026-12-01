"""Check the integrated XSim run (real Xilinx IP) and write the result table.
   usage: python check_vivado.py <build/chain> <results.txt> <fir_dec.mif> <case> [<case> ...]

   Per case:
     * bit errors of every demapped frame vs the transmitted frame (bits_ref.npy)
     * sync: d1, d2, n0, cfo_phase (CORDIC IP) vs theory 2*df*L/fs_bb*2^13 and vs the
       bit-exact sync model run on the IP baseband (atan2 model for the CORDIC)
     * IP vs Python model, block by block, using the data captured at each IP port:
         DDC   : FIR output vs (a) sim/gen_vectors.py DDC model, (b) model with the IP's
                 own quantisation (coefficients from fir_dec.mif, accumulator >> 19)
         CORDIC rotate : output vs float rotation of its captured input
         FFT   : output vs numpy FFT of its captured input (unscaled)
         eq_ctrl + cmpy + demap : captured Z and words vs the bit-exact Python models fed
                 with the captured FFT output
     * latency: last sample of the last data-symbol window entering ofdm_sync_sc
       (and the ADC sample that produced it) -> last word (TLAST) out of the demapper
"""
import os, sys, math
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ref_model as R

bdir, res_path, mif_path = sys.argv[1], sys.argv[2], sys.argv[3]
cases = sys.argv[4:]
NFW = 56


def rd_lines(p):
    if not os.path.exists(p):
        return []
    return [l.split() for l in open(p) if l.strip()]


def rd_kv(p):
    d = {}
    for t in rd_lines(p):
        if len(t) >= 2:
            d[t[0]] = t[1]
    return d


def hexcol(p, col=0):
    return [int(t[col], 16) for t in rd_lines(p)]


def s(x, w):
    return R.sx(x, w)


def fir_q():
    q = []
    for t in rd_lines(mif_path):
        q.append(s(int(t[0], 16) & 0xFFFF, 16))
    if len(q) == 36:                      # symmetric: half stored
        q = q + q[::-1]
    return np.array(q, dtype=np.int64)


def ddc_model(adc, q, shift, k=1, ip_lut=True):
    """DDC: i2s_ch_sel gain 0 -> cmpy 16x16 (33 bit, keep [32:17]) with the DDS (PINC 43008)
    -> FIR (integer coefficients q, acc >> shift), full rate (decimate later).
    ip_lut: DDS Compiler LUT = round(32766*cos(2*pi*(phase+1/2)/2^16)) (found bit-exact);
            else the sim/gen_vectors.py LUT round(32767*cos(2*pi*phase/2^16)).
    k: phase index of the first DDS sample consumed (the IP starts at 1*PINC)."""
    x16 = adc >> 8
    ph = ((np.arange(len(x16)) + k) * 43008) & 0xFFFF
    if ip_lut:
        t = 2 * np.pi * (ph + 0.5) / 65536; amp = 32766
    else:
        t = 2 * np.pi * ph / 65536; amp = 32767
    cs = np.round(np.cos(t) * amp).astype(np.int64); sn = np.round(np.sin(t) * amp).astype(np.int64)
    mr = (x16 * cs) >> 17; mi = (x16 * sn) >> 17
    return np.convolve(mr, q) >> shift, np.convolve(mi, q) >> shift


out_lines = []
def P(x=""):
    print(x); out_lines.append(x)


summary_rows = []
q = fir_q()
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', 'model'))
import ofdm_ref as M
R_fir = M.fir_coeffs()
P("Integrated XSim simulation with the real Xilinx IP -- results")
P("=" * 100)
for case in cases:
    vd = os.path.join(bdir, 'vec', case); od = os.path.join(bdir, 'out', case)
    meta = rd_kv(os.path.join(vd, 'meta.txt')); summ = rd_kv(os.path.join(od, 'summary.txt'))
    snr, ppm, nfr = float(meta['snr']), float(meta['ppm']), int(meta['nframes'])
    phi_th = float(meta['phi_theory']); df = float(meta['df_hz'])
    P("\n### %s : SNR %g dB, %+g ppm (df = %+.3f Hz), %d frames, seed %s" % (case, snr, ppm, df, nfr, meta['seed']))
    if not summ:
        P("  NO RESULT (simulation did not finish) -- see %s" % os.path.join(od, 'xsim.log'))
        summary_rows.append((case, snr, ppm, nfr, 0, 0, None, [], [], phi_th, None, None))
        continue
    P("  sim: SAMPLE_PERIOD %s, %s ADC samples, %s baseband samples, wall time %s s" %
      (summ['sample_period'], summ['adc_samples'], summ['bb_samples'],
       open(os.path.join(od, 'runtime.txt')).read().strip() if os.path.exists(os.path.join(od, 'runtime.txt')) else '?'))
    P("  status: sync frames %s, demap frames %s, words %s, i2s drop_cnt %s, FFT events tlast_unexpected %s / "
      "tlast_missing %s / halt cycles %s" % (summ['sync_frames'], summ['demap_frames'], summ['words'],
       summ['i2s_drop_cnt'], summ['fft_tlast_unexpected'], summ['fft_tlast_missing'], summ['fft_halt_cycles']))

    # ---------------- bits ----------------
    ref = np.load(os.path.join(vd, 'bits_ref.npy')).reshape(-1, 1792)
    W = rd_lines(os.path.join(od, 'words_out.txt'))
    words = [int(a, 16) for a, _ in W]; lasts = [int(b) for _, b in W]
    nf_out = len(words) // NFW
    errs = []
    for f in range(nf_out):
        b = R.bits_from_words(words[f * NFW:(f + 1) * NFW])
        e = [int(np.sum(b != r)) for r in ref]
        k = int(np.argmin(e)); errs.append((k, e[k]))
        P("  frame %d -> TX frame %d: %d bit errors / 1792 (BER %.2e), TLAST %s" %
          (f, k, e[k], e[k] / 1792.0, "ok" if lasts[(f + 1) * NFW - 1] == 1 else "MISSING"))
    tot_e = sum(e for _, e in errs)

    # ---------------- sync ----------------
    ev = [list(map(int, t)) for t in rd_lines(os.path.join(od, 'sync_ev.txt'))]
    bb = hexcol(os.path.join(od, 'bb_ip.hex'))
    bre = np.array([s(v, 16) for v in bb], dtype=np.int64); bim = np.array([s(v >> 16, 16) for v in bb], dtype=np.int64)
    mf, _ = R.sync_model(bre, bim, thr=180, rmin=4000, toffs=0, bb_shift=2)
    phis = []
    for i, e in enumerate(ev):
        _, d1, d2, n0, phi, cx, cy, mag, tns = e
        phis.append(phi)
        line = "  sync %d: d1=%d d2=%d n0=%d  cfo_phase=%d (theory %.1f, diff %+.1f = %+.3f Hz)" % (
            i, d1, d2, n0, phi, phi_th, phi - phi_th, (phi - phi_th) / 131.072)
        if i < len(mf):
            m = mf[i]
            line += " | model on IP bb: n0=%d (%+d) phi=%d (CORDIC IP %+d)" % (m['n0'], n0 - m['n0'], m['phi'], phi - m['phi'])
        P(line)

    # ---------------- DDC ----------------
    gre, gim = R.load_bb_hex(os.path.join(vd, 'bb_in.hex'))
    adc = np.array([s(v, 24) for v in hexcol(os.path.join(vd, 'adc.hex'))], dtype=np.int64)
    # (a) IP-faithful model: DDS LUT of the IP, first DDS sample = 1*PINC, mif coefficients, acc >> 19
    best = None
    for kk in (0, 1, 2):
        fr, fi = ddc_model(adc, q, 19, k=kk, ip_lut=True)
        for p_ in range(12):
            dr, di = fr[p_::12], fi[p_::12]
            m = min(len(bre), len(dr))
            mis = int(np.count_nonzero((bre[:m] != dr[:m]) | (bim[:m] != di[:m])))
            if best is None or mis < best[0]:
                dmax = int(max(np.max(np.abs(bre[:m] - dr[:m])), np.max(np.abs(bim[:m] - di[:m]))))
                best = (mis, kk, p_, m, dmax)
    mis, kk, p_, m, dmax = best
    P("  DDC (DDS+cmpy+FIR) vs IP-quantised model (DDS LUT, mif coeffs, acc>>19, first DDS phase %d*PINC, "
      "output m after input 12m+%d): %d / %d samples differ (max |diff| %d LSB)" % (kk, p_, mis, m, dmax))
    ddc_ok = (mis, m, dmax)
    # (b) sim/gen_vectors.py model: gain and residual after aligning the DDS phase / decimation phase
    hq = np.round(R_fir / np.max(np.abs(R_fir)) * 32767).astype(np.int64)
    sh = int(np.ceil(np.log2(np.sum(np.abs(hq)) * 32768))) + 1 - 16
    gr_, gi_ = ddc_model(adc, hq, sh, k=kk, ip_lut=False)
    g = gr_[p_::12][:m] + 1j * gi_[p_::12][:m]; a = bre[:m] + 1j * bim[:m]
    sc = np.vdot(g, a) / np.vdot(g, g); res = a - sc * g
    snr_res = 10 * np.log10(np.real(np.vdot(a, a)) / max(np.real(np.vdot(res, res)), 1e-30))
    P("  DDC vs sim/gen_vectors.py model (same DDS/decimation phase): IP = %.4f x model (%+.2f dB, angle %+.2f deg), "
      "residual %.1f dB below signal" % (abs(sc), 20 * np.log10(abs(sc)), np.degrees(np.angle(sc)), snr_res))
    P("      (gen_vectors.py: coefficients scaled to max 32767 + shift %d -> DC gain %.3f; IP: round(h*2^18), "
      "acc>>19 -> DC gain %.3f; gen_vectors.py also starts the DDS at phase 0 and keeps input 12m)"
      % (sh, np.sum(hq) / 2.0 ** sh, np.sum(q) / 2.0 ** 19))
    ddc_gain = abs(sc)

    # ---------------- CORDIC rotate ----------------
    ri = hexcol(os.path.join(od, 'rot_in.hex')); pi_ = hexcol(os.path.join(od, 'ph_in.hex')); ro = hexcol(os.path.join(od, 'rot_out.hex'))
    k = min(len(ri), len(pi_), len(ro))
    if k:
        xr = np.array([s(v, 16) for v in ri[:k]], float); xi = np.array([s(v >> 16, 16) for v in ri[:k]], float)
        th = np.array([s(v, 16) for v in pi_[:k]], float) / 8192.0 * np.pi
        yr = xr * np.cos(th) - xi * np.sin(th); yi = xr * np.sin(th) + xi * np.cos(th)
        orr = np.array([s(v, 16) for v in ro[:k]], float); ori = np.array([s(v >> 16, 16) for v in ro[:k]], float)
        er = np.concatenate([orr - yr, ori - yi])
        tl_ok = all(((ri[i] >> 32) & 1) == ((ro[i] >> 32) & 1) for i in range(k))
        P("  CORDIC rotate vs float rotation: %d samples, error mean %+.2f, rms %.2f, max %.2f LSB (of +-8191), TLAST passed %s"
          % (k, er.mean(), np.sqrt((er ** 2).mean()), np.abs(er).max(), "ok" if tl_ok else "MISMATCH"))
        rot_err = np.abs(er).max()
    else:
        rot_err = None

    # ---------------- FFT ----------------
    fo = hexcol(os.path.join(od, 'fft_out.hex'))
    nsym = min(len(fo), len(ro)) // 128
    fft_rel = []; idx_ok = True; tl_ok = True
    ip_syms = []
    for sy in range(nsym):
        x = np.array([s(v, 16) + 1j * s(v >> 16, 16) for v in ro[sy * 128:(sy + 1) * 128]])
        X = np.fft.fft(x)
        blk = fo[sy * 128:(sy + 1) * 128]
        Y = np.array([s(v, 24) + 1j * s(v >> 24, 24) for v in blk])
        idx = [(v >> 48) & 0xFF for v in blk]
        if idx != list(range(128)):
            idx_ok = False
        if ((blk[-1] >> 56) & 1) != 1 or any((v >> 56) & 1 for v in blk[:-1]):
            tl_ok = False
        fft_rel.append(np.linalg.norm(Y - X) / max(np.linalg.norm(X), 1e-30))
        ip_syms.append(Y)
    if nsym:
        fr_db = 20 * np.log10(max(max(fft_rel), 1e-12))
        P("  FFT vs numpy FFT of its input: %d symbols, worst error %.1f dB below signal, xk_index natural order %s, TLAST %s"
          % (nsym, fr_db, "ok" if idx_ok else "WRONG", "ok" if tl_ok else "WRONG"))
    else:
        fr_db = None

    # ---------------- eq_ctrl + cmpy + demap ----------------
    nsym_fr = (nsym // 17) * 17
    if nsym_fr:
        H, sh, ab = R.eq_model(ip_syms[:nsym_fr])
        zm = R.cmpy_model(ab)
        zi = hexcol(os.path.join(od, 'z_out.hex'))
        k = min(len(zm), len(zi))
        zmis = sum(1 for i in range(k) if zm[i][0] != (zi[i] & ((1 << 48) - 1)) or zm[i][1] != ((zi[i] >> 48) & 0xFF)
                   or zm[i][2] != ((zi[i] >> 56) & 1))
        wm = R.demap_model(zm)
        kk = min(len(wm), len(words))
        wmis = sum(1 for i in range(kk) if wm[i][0] != words[i] or wm[i][1] != lasts[i])
        P("  eq_ctrl+cmpy (Z) vs bit-exact model: %d / %d differ (sh = %s); demap words vs model: %d / %d differ"
          % (zmis, k, sh, wmis, kk))
        eqd = (zmis, wmis)
    else:
        eqd = None

    # Python reference chain on the gen_vectors.py baseband (what the old Icarus flow predicts)
    pf, _ = R.sync_model(gre, gim, thr=180, rmin=4000, toffs=0, bb_shift=2)
    perr = []
    for m in pf:
        if not m['complete']:
            continue
        Hh, shh, abh = R.eq_model(R.rot_fft(m['out']))
        wp = R.demap_model(R.cmpy_model(abh))
        b = R.bits_from_words([w for w, _ in wp[:NFW]])
        perr.append(min(int(np.sum(b != r)) for r in ref))
    P("  Python reference chain on the gen_vectors.py baseband: %d frames, bit errors %s, cfo_phase %s"
      % (len(perr), perr, [m['phi'] for m in pf if m['complete']]))

    # ---------------- latency ----------------
    lat = [list(map(int, t)) for t in rd_lines(os.path.join(od, 'latency.txt'))]
    sp = int(summ['sample_period'])
    for t in lat:
        f, nl, tbb, tadc, tw, cbb, cadc = t
        P("  latency frame %d: last window sample n=%d entered sync at %.3f ms -> TLAST word at %.3f ms: %d clk = %.2f us "
          "(from its ADC sample: %d clk = %.2f us)" % (f, nl, tbb / 1e3, tw / 1e3, cbb, cbb * 0.01, cadc, cadc * 0.01))
    summary_rows.append((case, snr, ppm, nfr, int(summ['sync_frames']), nf_out, tot_e, errs, phis, phi_th,
                         [t[5] for t in lat], [t[6] for t in lat]))

# ---------------- table ----------------
P("\n" + "=" * 100)
P("SUMMARY (thr 180, rmin 4000, toffs 0, bb_shift 2, nb_off 0, ltf_rep 0, gain_shift 0)")
P("%-17s %5s %6s %5s %5s %-17s %9s  %-15s %8s  %s" % ("case", "SNR", "ppm", "sync", "out", "bit errors/frame", "BER",
                                                         "cfo_phase meas", "theory", "latency clk (us)"))
for r in summary_rows:
    case, snr, ppm, nfr, ns, no, te, errs, phis, phi_th, lbb, ladc = r
    if te is None:
        P("%-17s %5g %+6g  NOT FINISHED" % (case, snr, ppm)); continue
    eb = ",".join(str(e) for _, e in errs) if errs else "-"
    ber = te / (1792.0 * max(no, 1)) if no else float('nan')
    lt = ",".join("%d (%.1f)" % (c, c * 0.01) for c in lbb) if lbb else "-"
    P("%-17s %5g %+6g %3d/%d %3d/%d %-17s %9.2e  %-15s %8.1f  %s" % (case, snr, ppm, ns, nfr, no, nfr, eb, ber,
                                                                 ",".join(str(p) for p in phis), phi_th, lt))
P("\ncfo_phase unit: 2^13 = pi (angle of P over L = 64 samples at 8 kHz); theory = 2*df*64/8000*8192, df = 33 kHz * ppm.")
P("latency: from the last sample of the last data-symbol FFT window (n0 + 17*160 + 127) entering ofdm_sync_sc to the")
P("TLAST word leaving ofdm_qpsk_demap (100 MHz clocks). After that sample the chain is clock-bound, so the value is the")
P("same at real time (SAMPLE_PERIOD 1042); add the FIR group delay (35.5 ADC samples = 0.37 ms real time) for ADC->bits.")
P("'from its ADC sample' = from the last ADC sample accepted before that baseband sample; valid only when SAMPLE_PERIOD")
P("exceeds the FIR computation time (~26 clk): at SP=100 it is 1327 clk, at SP<=26 later ADC samples arrive first.")
with open(res_path, 'w') as fh:
    fh.write("\n".join(out_lines) + "\n")

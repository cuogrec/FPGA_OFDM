"""Check the soft_en = 1 runs of the integrated XSim simulation (rev 5, docs/CLAUDE_TASK_SOFT.md phase B).
   usage: python check_soft_chain.py <build/chain> <results.txt> <have_hard 0|1> <case> [<case> ...]

   Per case (soft run in out/<case>_soft, hard run of the same vectors in out/<case>):
     * 448 words per frame, TLAST only on the last word of each frame
     * every lambda byte vs the bit-exact model sim/mc/soft_model.py (demap_soft, 'nrmf', SOFT_SH 16)
       fed with the Z captured at the demapper input of the same run
     * sign of every lambda vs the hard bits of the soft_en = 0 run (must be 100 % equal)
     * Z at the demapper input identical in both runs (soft_en must not change anything upstream)
     * bit errors (sign) vs the transmitted frames
"""
import os, sys
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(1, os.path.join(HERE, '..', '..', 'mc'))
import ref_model as R          # noqa: E402
import soft_model as SM        # noqa: E402

SOFT_SH = 16
bdir, res_path, have_hard = sys.argv[1], sys.argv[2], sys.argv[3] == '1'
cases = sys.argv[4:]


def rd_lines(p):
    if not os.path.exists(p):
        return []
    return [l.split() for l in open(p) if l.strip()]


def rd_kv(p):
    return {t[0]: t[1] for t in rd_lines(p) if len(t) >= 2}


def zlist(p):
    z = []
    for t in rd_lines(p):
        v = int(t[0], 16)
        z.append((v & ((1 << 48) - 1), (v >> 48) & 0xFF, (v >> 56) & 1))
    return z


out = []
def P(x=""):
    print(x); out.append(x)


P("Integrated XSim simulation, soft_en = 1 (ofdm_qpsk_demap rev 5, SOFT_SH %d, nrmf) -- results" % SOFT_SH)
P("=" * 100)
nfail = 0; rows = []
for case in cases:
    vd = os.path.join(bdir, 'vec', case)
    od = os.path.join(bdir, 'out', case + '_soft'); oh = os.path.join(bdir, 'out', case)
    meta = rd_kv(os.path.join(vd, 'meta.txt')); summ = rd_kv(os.path.join(od, 'summary.txt'))
    P("\n### %s_soft : SNR %s dB, %s ppm, %s frames" % (case, meta.get('snr'), meta.get('ppm'), meta.get('nframes')))
    if not summ:
        P("  NO RESULT (simulation did not finish) -- see %s" % os.path.join(od, 'xsim.log'))
        nfail += 1; rows.append((case, None)); continue
    W = rd_lines(os.path.join(od, 'words_out.txt'))
    words = [int(a, 16) for a, _ in W]; lasts = [int(b) for _, b in W]
    nfr = len(words) // 448
    P("  sim: soft %s, sync frames %s, demap frames %s (frame_cnt raw 0x%04x), words %d, i2s drop_cnt %s" %
      (summ.get('soft'), summ['sync_frames'], summ['demap_frames'], int(summ.get('demap_frames_raw', 0)),
       len(words), summ['i2s_drop_cnt']))
    ok_cnt = len(words) == 448 * nfr and nfr > 0 and \
        all(lasts[i] == (1 if i % 448 == 447 else 0) for i in range(len(lasts)))
    P("  words: %d = %d frames x 448, TLAST only on word 447 of each frame: %s" % (len(words), nfr, "ok" if ok_cnt else "WRONG"))
    by = np.array([(w >> (8 * j)) & 0xFF for w in words for j in range(4)], dtype=np.int64)
    by = np.where(by > 127, by - 256, by)
    # model on the captured Z
    zs = zlist(os.path.join(od, 'z_out.hex'))
    o = SM.demap_soft(zs, SOFT_SH, 'nrmf')
    mw = o['words']
    k = min(len(mw), len(words))
    wmis = sum(1 for i in range(k) if mw[i][0] != words[i] or mw[i][1] != lasts[i])
    bm = np.array([(w >> (8 * j)) & 0xFF for w, _ in mw[:k] for j in range(4)], dtype=np.int64)
    bm = np.where(bm > 127, bm - 256, bm)
    bmis = int(np.sum(bm != by[:4 * k]))
    sh = sorted(set(s for _, _, s in o['info'])); ps = sorted(set(p for p, _, _ in o['info']))
    ms = sorted(set(m for _, m, _ in o['info']))
    P("  lambda vs sim/mc/soft_model.py on the captured Z: %d / %d words differ, %d / %d bytes differ "
      "(model: %d words; psh %s, m %s, sh %s)" % (wmis, len(words), bmis, 4 * k, len(mw), ps, ms, sh))
    sat = int(np.sum(np.abs(by) == 127)); P("  |lambda| = 127 (saturated): %d / %d" % (sat, len(by)))
    # sign vs hard run
    sgn = (by < 0).astype(np.int64)
    smis = zmis = None
    if have_hard:
        Wh = rd_lines(os.path.join(oh, 'words_out.txt'))
        hb = R.bits_from_words([int(a, 16) for a, _ in Wh]).astype(np.int64)
        n = min(len(hb), len(sgn))
        smis = int(np.sum(hb[:n] != sgn[:n]))
        P("  sign(lambda) vs hard bits of the soft_en = 0 run: %d / %d differ (hard run %d bits)" % (smis, n, len(hb)))
        zh = zlist(os.path.join(oh, 'z_out.hex'))
        zmis = sum(1 for a, b in zip(zh, zs) if a != b) + abs(len(zh) - len(zs))
        P("  Z at the demapper input, soft run vs hard run: %d / %d differ" % (zmis, len(zs)))
        if smis or zmis or len(hb) != len(sgn):
            nfail += 1
    ref = np.load(os.path.join(vd, 'bits_ref.npy')).reshape(-1, 1792)
    errs = []
    for f in range(nfr):
        b = sgn[f * 1792:(f + 1) * 1792]
        errs.append(min(int(np.sum(b != r)) for r in ref))
    P("  bit errors (sign of lambda) vs TX frames: %s / 1792 each" % errs)
    if not ok_cnt or wmis or bmis:
        nfail += 1
    rows.append((case, (nfr, wmis, bmis, smis, zmis, errs, sat)))

P("\n" + "=" * 100)
P("SUMMARY soft_en = 1")
P("%-20s %6s %14s %14s %18s %10s %12s" % ("case", "frames", "words!=model", "bytes!=model", "sign!=hard run", "Z differ", "bit errors"))
for case, r in rows:
    if r is None:
        P("%-20s  NO RESULT" % case); continue
    nfr, wmis, bmis, smis, zmis, errs, sat = r
    P("%-20s %6d %14d %14d %18s %10s %12s" % (case, nfr, wmis, bmis, '-' if smis is None else smis,
                                               '-' if zmis is None else zmis, errs))
P("RESULT check_soft_chain: %s" % ("PASS" if nfail == 0 else "FAIL (%d cases)" % nfail))
open(res_path, 'w').write("\n".join(out) + "\n")
sys.exit(1 if nfail else 0)

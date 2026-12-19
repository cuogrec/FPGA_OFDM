"""Vectors + bit-exact expected results for the unit testbenches.
   usage: python gen_unit_vectors.py <outdir> [seed snr ppm nfr]
   Defaults: seed 1, SNR 30 dB, 40 ppm, 2 frames, thr 180, rmin 4000, toffs 0, bb_shift 2."""
import os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_vec, ref_model as R

out = sys.argv[1] if len(sys.argv) > 1 else 'vec'
seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
snr = float(sys.argv[3]) if len(sys.argv) > 3 else 30.0
ppm = float(sys.argv[4]) if len(sys.argv) > 4 else 40.0
nfr = int(sys.argv[5]) if len(sys.argv) > 5 else 2
THR, RMIN, TOFFS, BBSH = 180, 4000, 0, 2

ns = gen_vec.run_gen(out, seed=seed, snr=snr, ppm=ppm, nfr=nfr)
re, im = R.load_bb_hex(os.path.join(out, 'bb_in.hex'))
bits_ref = np.load(os.path.join(out, 'bits_ref.npy')).reshape(-1, 1792)

frames, tr = R.sync_model(re, im, thr=THR, rmin=RMIN, toffs=TOFFS, bb_shift=BBSH, trace=True)
frames = [f for f in frames if f['complete']]
print("sync: %d frames" % len(frames))
with open(os.path.join(out, 'sync_ref.txt'), 'w') as fh:
    for i, f in enumerate(frames):
        fh.write("%d %d %d %d %d %d %d %d %d %d\n" % (i, f['d1'], f['d2'], f['n0'], f['Pbr'], f['Pbi'],
                                                    f['cfo_x'], f['cfo_y'], f['phi'], f['n_last']))
        print("  frame %d: d1=%d d2=%d n0=%d P=(%d,%d) cfo_in=(%d,%d) phi=%d n_last=%d" %
              (i, f['d1'], f['d2'], f['n0'], f['Pbr'], f['Pbi'], f['cfo_x'], f['cfo_y'], f['phi'], f['n_last']))
with open(os.path.join(out, 'sync_out.hex'), 'w') as fh:
    for f in frames:
        for w, ph, tl in f['out']:
            fh.write("%013x\n" % ((tl << 48) | ((ph & 0xFFFF) << 32) | w))
# metric trace (for plots / debugging)
np.savez_compressed(os.path.join(out, 'sync_trace.npz'), **{k: np.array(v, dtype=object if k in ('Pr', 'Pi', 'R', 'Qr', 'Qi', 'pabs', 'qabs') else np.int64) for k, v in tr.items()})

# FFT-domain vectors (float model of CORDIC rotate + xFFT)
syms = []
for f in frames:
    syms += R.rot_fft(f['out'])
with open(os.path.join(out, 'fft_in.hex'), 'w') as fh:
    for Y in syms:
        for k in range(128):
            yr, yi = int(Y[k].real), int(Y[k].imag)
            assert -2**23 <= yr < 2**23 and -2**23 <= yi < 2**23
            fh.write("%015x\n" % ((int(k == 127) << 56) | (k << 48) | ((yi & 0xFFFFFF) << 24) | (yr & 0xFFFFFF)))

H_list, sh_list, ab = R.eq_model(syms)
with open(os.path.join(out, 'eq_H.hex'), 'w') as fh:
    for H in H_list:
        for hr, hi in H:
            fh.write("%012x\n" % (((hi & 0xFFFFFF) << 24) | (hr & 0xFFFFFF)))
with open(os.path.join(out, 'eq_sh.txt'), 'w') as fh:
    fh.write(" ".join(str(s) for s in sh_list) + "\n")
with open(os.path.join(out, 'eq_ab.hex'), 'w') as fh:
    for a, tu, tl, b in ab:
        fh.write("%019x\n" % ((tl << 72) | (tu << 64) | (b << 32) | a))
print("eq: %d LTF, sh=%s, %d A/B words" % (len(H_list), sh_list, len(ab)))

z = R.cmpy_model(ab)
with open(os.path.join(out, 'demap_in.hex'), 'w') as fh:
    for w, tu, tl in z:
        fh.write("%015x\n" % ((tl << 56) | (tu << 48) | w))
words = R.demap_model(z)
with open(os.path.join(out, 'demap_words.hex'), 'w') as fh:
    for w, tl in words:
        fh.write("%09x\n" % ((tl << 32) | w))
nfw = 56
with open(os.path.join(out, 'tx_words.hex'), 'w') as fh:       # transmitted bits, LSB-first words
    for fb in bits_ref:
        for wi in range(nfw):
            fh.write("%08x\n" % sum(int(fb[wi * 32 + i]) << i for i in range(32)))
for fi in range(len(words) // nfw):
    b = R.bits_from_words([w for w, _ in words[fi * nfw:(fi + 1) * nfw]])
    errs = [int(np.sum(b != r)) for r in bits_ref]
    print("demap model frame %d: bit errors vs TX frames %s" % (fi, errs))

# ---- soft output of ofdm_qpsk_demap (rev 5, soft_en = 1) -------------------------------
# Z and the expected lambda bytes come from sim/mc/results/soft_vectors.mat (sim/mc/soft_selftest.py,
# bit-exact model sim/mc/soft_model.py, mode 'nrmf', SOFT_SH = 16), not from a model run here.
import scipy.io as sio
SOFT_SH = 16
mat = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'mc', 'results', 'soft_vectors.mat')
V = sio.loadmat(mat)
Zs = V['Z']                                     # (nfr, 1024, 3): word48, tuser, tlast
lam = V['lam_nrmf_%d' % SOFT_SH].astype(int)    # (nfr, 1792)
bbrms = V['bbrms'].ravel()
nsf = Zs.shape[0]


def soft_words(l):
    ws = []
    for k in range(0, 1792, 4):
        ws.append((sum((int(v) & 0xFF) << (8 * j) for j, v in enumerate(l[k:k + 4])), int(k == 1788)))
    return ws


hard_w = []
with open(os.path.join(out, 'soft_in.hex'), 'w') as fz, open(os.path.join(out, 'soft_exp.hex'), 'w') as fe, \
        open(os.path.join(out, 'soft_hard.hex'), 'w') as fh_, open(os.path.join(out, 'soft_lvl.txt'), 'w') as fl:
    for k in range(nsf):
        z = [(int(w), int(tu), int(tl)) for w, tu, tl in Zs[k]]
        for w, tu, tl in z:
            fz.write("%015x\n" % ((tl << 56) | (tu << 48) | w))
        hw = R.demap_model(z)
        assert len(hw) == 56
        hard_w.append(hw)
        for w, tl in hw:
            fh_.write("%09x\n" % ((tl << 32) | w))
        sw = soft_words(lam[k])
        for w, tl in sw:
            fe.write("%09x\n" % ((tl << 32) | w))
        hb = R.bits_from_words([w for w, _ in hw])
        assert np.array_equal(hb, (lam[k] < 0).astype(int)), "soft_vectors.mat: sign(lam) != hard bits, frame %d" % k
        fl.write("%d\n" % int(round(bbrms[k])))
# switching test: frames 0..7 again with soft_en per frame (0 = hard words expected)
SW_MODES = [0, 1, 1, 0, 1, 0, 0, 1]
with open(os.path.join(out, 'soft_sw_mode.txt'), 'w') as fm, open(os.path.join(out, 'soft_sw_exp.hex'), 'w') as fe:
    for k, md in enumerate(SW_MODES):
        fm.write("%d\n" % md)
        for w, tl in (soft_words(lam[k]) if md else hard_w[k]):
            fe.write("%09x\n" % ((tl << 32) | w))
print("soft vectors: %d frames from %s (nrmf, SOFT_SH %d), |bb| rms %s LSB; switching test modes %s" %
      (nsf, os.path.normpath(mat), SOFT_SH, sorted(set(int(round(b)) for b in bbrms)), SW_MODES))
print("files written to", os.path.abspath(out))

"""Self test of soft_model.py and export of vectors for the MATLAB port (matlab/ofdm_soft_q.m).

    python soft_selftest.py            -> results/soft_selftest.txt, results/soft_vectors.mat

Frames: mc_chain transmitter + channel + bit-exact DDC/sync (rtl_model), at the sim/mc ADC level
(-6 dBFS, high level: eq sh > 0, psh > 0) and at board-like levels (ADC scaled down so that the
baseband rms is ~10..60 LSB, eq sh = 0, psh = 0).
Checks:
  T1  sign(lam) == hard bits of ref_model.demap_model, every bit, every mode / SS
  T2  packing: byte n of the soft words == lam[n]; TLAST only on word 447 of each frame
  T3  hard decisions unchanged: soft_model hard == demap_model bits
"""
import os, sys, time
import numpy as np
import scipy.io as sio

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import rtl_model as RM          # noqa: E402
import ref_model as R           # noqa: E402
import mc_chain as MC           # noqa: E402
import fec                      # noqa: E402
import soft_model as SM         # noqa: E402

OUT = os.path.join(HERE, 'results')


def frames_for(chan, snr, scale, seed):
    """scale: ADC scale factor, or 'L<n>' = scale chosen so that the baseband rms is ~n LSB"""
    if isinstance(scale, str):
        target = float(scale[1:])
        ref = frames_for(chan, snr, 1.0, seed)
        if not ref:
            return []
        return frames_for(chan, snr, target / ref[0][2], seed)
    rng = np.random.default_rng(seed)
    info = fec.make_info(rng.integers(0, 256, 109).astype(np.uint8))
    bits, fr, bb, tx = MC.build_tx(info, 0)
    clean = MC.channel(tx, chan, 40)
    a0, a1 = MC.frame_span(len(fr), 40)
    rx, _ = MC.add_noise(clean, snr, a0, a1, rng)
    adc = np.round(MC.to_adc(rx) * scale).astype(np.int64)
    bre, bim = RM.ddc_ip(adc)
    out = []
    for f in RM.sync(bre, bim, rmin=64):
        if f['complete']:
            out.append((RM.rot_fft(f), bits, float(np.sqrt(np.mean(bre[a0 // 12:a1 // 12] ** 2 + bim[a0 // 12:a1 // 12] ** 2)))))
    return out


def main():
    t0 = time.time()
    lines = []
    # last four: board levels used by tb_qpsk_demap (phase B): |bb| ~45 and ~15 LSB
    cases = [('awgn', 20, 1.0), ('4tap', 12, 1.0), ('awgn', 8, 2 ** -2), ('4tap', 15, 2 ** -3),
             ('4tap', 10, 2 ** -3), ('awgn', 14, 2 ** -4), ('4tap', 6, 2 ** -5),
             ('awgn', 10, 'L45'), ('4tap', 12, 'L45'), ('awgn', 14, 'L15'), ('4tap', 10, 'L15')]
    SS = (8, 12, 16, 20)
    nbit = nfr = 0; fails = 0
    vec = dict(Y=[], Z=[], lam={}, ss=np.array(SS), modes=np.array(SM.MODES, dtype=object), bbrms=[], case=[])
    for k, (chan, snr, sc) in enumerate(cases):
        for seed in range(3):
            for Y, bits, bbrms in frames_for(chan, snr, sc, 100 * k + seed):
                _, _, ab = RM.eq(Y)
                z = R.cmpy_model(ab)
                hw = R.demap_model(z)
                hard_ref = R.bits_from_words([w for w, _ in hw]).astype(np.uint8)
                nfr += 1; nbit += 1792
                vec['Y'].append(np.array(Y)); vec['bbrms'].append(bbrms)
                vec['Z'].append(np.array(z, dtype=np.int64))            # demap input (word48, tuser, tlast)
                vec['case'].append(f'{chan} {snr} dB {sc if isinstance(sc, str) else "x%g" % sc}')
                for mode in SM.MODES:
                    for ss in SS:
                        o = SM.demap_soft(z, ss, mode)
                        lam = o['lam'][0].astype(int)
                        t1 = np.array_equal((lam < 0).astype(np.uint8), hard_ref)
                        by = np.array([(w >> (8 * j)) & 0xFF for w, _ in o['words'] for j in range(4)])
                        by = np.where(by > 127, by - 256, by)
                        tl = [t for _, t in o['words']]
                        t2 = np.array_equal(by, lam) and len(tl) == 448 and tl[-1] == 1 and sum(tl) == 1
                        t3 = np.array_equal(o['hard'][0], hard_ref)
                        if not (t1 and t2 and t3):
                            fails += 1
                            lines.append(f'FAIL {chan} {snr} dB scale {sc} mode {mode} SS {ss}: T1 {t1} T2 {t2} T3 {t3}')
                        vec['lam'].setdefault(f'{mode}_{ss}', []).append(lam.astype(np.int8))
                psh = [p for p, _, _ in SM.demap_soft(z, 16, 'sym')['info']]
                m = [mm for _, mm, _ in SM.demap_soft(z, 16, 'sym')['info']]
                scs = f'{sc:>5s}' if isinstance(sc, str) else f'2^{np.log2(sc):+.0f}'
                lines.append(f'{chan:5s} {snr:3d} dB  ADC scale {scs}  bb rms {bbrms:8.1f} LSB  '
                             f'psh {min(psh)}..{max(psh)}  m {min(m)}..{max(m)}  raw BER {np.mean(hard_ref ^ bits):.3f}')
    head = [f'soft_model self test ({time.strftime("%Y-%m-%d %H:%M")}): {nfr} frames, {nbit} channel bits, '
            f'modes {SM.MODES}, SS {SS}',
            f'T1 sign(lam) == hard, T2 packing/TLAST, T3 hard unchanged: {"PASS" if fails == 0 else f"FAIL ({fails})"}', '']
    txt = '\n'.join(head + lines) + f'\n\n{time.time() - t0:.0f} s\n'
    open(os.path.join(OUT, 'soft_selftest.txt'), 'w').write(txt)
    print(txt)
    m = dict(Y=np.stack(vec['Y']), Z=np.stack(vec['Z']), ss=vec['ss'], modes=list(SM.MODES),
             bbrms=np.array(vec['bbrms']), case=np.array(vec['case'], dtype=object))
    for k, v in vec['lam'].items():
        m['lam_' + k] = np.stack(v)
    sio.savemat(os.path.join(OUT, 'soft_vectors.mat'), m, do_compression=True)
    return fails


if __name__ == '__main__':
    sys.exit(1 if main() else 0)

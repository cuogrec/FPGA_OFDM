"""Vectors for the integrated XSim run (real Xilinx IP).
   usage: python gen_chain_vectors.py <outdir> <seed> <snr_db> <ppm> <nframes>
   Writes: adc.hex (24-bit ADC samples, 96 kHz, BEFORE the DDC -- input of i2s_ch_sel),
           bb_in.hex (Python DDC model of sim/gen_vectors.py, for comparison),
           bits_ref.npy, tx_words.hex, meta.txt"""
import os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_vec

out = sys.argv[1]
seed, snr, ppm, nfr = int(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4]), int(sys.argv[5])
ns = gen_vec.run_gen(out, seed=seed, snr=snr, ppm=ppm, nfr=nfr)
adc = ns['adc']
assert adc.min() >= -2**23 and adc.max() < 2**23
with open(os.path.join(out, 'adc.hex'), 'w') as fh:
    for v in adc:
        fh.write("%06x\n" % (int(v) & 0xFFFFFF))
bits = np.load(os.path.join(out, 'bits_ref.npy')).reshape(-1, 1792)
with open(os.path.join(out, 'tx_words.hex'), 'w') as fh:
    for fb in bits:
        for wi in range(56):
            fh.write("%08x\n" % sum(int(fb[wi * 32 + i]) << i for i in range(32)))
df = 33000.0 * ppm * 1e-6                       # carrier offset from the clock mismatch
phi_th = df * 2 * 64 / 8000.0 * 8192.0          # P angle = 2 pi df L / fs_bb, 2^13 = pi
with open(os.path.join(out, 'meta.txt'), 'w') as fh:
    fh.write("seed %d\nsnr %g\nppm %g\nnframes %d\nn_adc %d\ndf_hz %.4f\nphi_theory %.2f\n" %
             (seed, snr, ppm, nfr, len(adc), df, phi_th))
print("case seed=%d snr=%g ppm=%g frames=%d: %d ADC samples, df=%.3f Hz, phi_theory=%.1f" %
      (seed, snr, ppm, nfr, len(adc), df, phi_th))

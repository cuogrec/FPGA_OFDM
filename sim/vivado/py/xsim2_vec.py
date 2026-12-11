"""Stimulus vectors for the xsim2 test benches (run_xsim2.tcl).
   usage: python xsim2_vec.py <case> <outdir>
   Part A (tb_ddc_ip): writes x16.hex (i2s_ch_sel output, gain 0 = ADC[23:8]) + adc24.npy + meta.json
     A1_tone : 120 zero samples, then sin 33.25 kHz at -6 dBFS (0.5 * 2^23), 96 kHz, 3000 samples
     A2_ofdm : segment of a frame of the link (sim/mc/mc_chain.py = sim/gen_vectors.py model, AWGN 30 dB,
               ADC -6 dBFS): 1440 samples before the SC preamble + 7200 samples
"""
import json, os, sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'sim', 'mc'))

FS = 96000


def w16(path, v):
    with open(path, 'w') as fh:
        for x in v:
            fh.write("%04x\n" % (int(x) & 0xFFFF))


def case_A1(out):
    n0, n = 120, 3000
    k = np.arange(n)
    a = 0.5 * 2 ** 23
    x = np.where(k >= n0, np.round(a * np.sin(2 * np.pi * 33250.0 * (k - n0) / FS)), 0).astype(np.int64)
    return x, dict(f_in=33250.0, amp24=a, lead=n0, desc='sin 33.25 kHz, -6 dBFS, 120 zero samples first')


def case_A2(out):
    import mc_chain as MC
    import fec
    rng = np.random.default_rng(7)
    info = fec.make_info(rng.integers(0, 256, 109).astype(np.uint8))
    bits, fr, bb, tx = MC.build_tx(info, 0)
    clean = MC.channel(tx, 'awgn', 0)
    a0, a1 = MC.frame_span(len(fr), 0)
    rx, _ = MC.add_noise(clean, 30.0, a0, a1, rng)
    adc = MC.to_adc(rx)
    s0 = a0 - 1440
    x = adc[s0:s0 + 1440 + 7200]
    return x, dict(lead=1440, frame_start_adc=int(a0), seg_start_adc=int(s0), snr_db=30.0,
                   desc='OFDM frame (SC preamble, LTF, data), AWGN 30 dB, -6 dBFS; 1440 samples before the preamble')


CASES = {'A1_tone': case_A1, 'A2_ofdm': case_A2}

if __name__ == '__main__':
    case, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    x24, meta = CASES[case](out)
    assert x24.min() >= -2 ** 23 and x24.max() < 2 ** 23
    x16 = np.asarray(x24, np.int64) >> 8                      # i2s_ch_sel, gain_shift 0
    w16(os.path.join(out, 'x16.hex'), x16)
    np.save(os.path.join(out, 'adc24.npy'), np.asarray(x24, np.int64))
    meta.update(case=case, n=int(len(x24)))
    json.dump(meta, open(os.path.join(out, 'meta.json'), 'w'), indent=1)
    print("case %s: %d samples (%s)" % (case, len(x24), meta['desc']))

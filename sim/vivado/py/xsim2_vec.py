"""Stimulus vectors for the xsim2 test benches (run_xsim2.tcl).
   usage: python xsim2_vec.py <case> <outdir>
   Part A (tb_ddc_ip): writes x16.hex (i2s_ch_sel output, gain 0 = ADC[23:8]) + adc24.npy + meta.json
     A1_tone : 120 zero samples, then sin 33.25 kHz at -6 dBFS (0.5 * 2^23), 96 kHz, 3000 samples
     A2_ofdm : segment of a frame of the link (sim/mc/mc_chain.py = sim/gen_vectors.py model, AWGN 30 dB,
               ADC -6 dBFS): 1440 samples before the SC preamble + 7200 samples
   Part B (tb_cordic_ip): atan_in.hex | rot_in.hex + rot_ph.hex + meta.json
     B1_atan : 16 angles k*22.5 deg x amplitudes 8191, 4096, 1024, 128 (fix16_14 input)
     B2_p20 / B2_m50 : baseband tone A = 6000 with CFO +20 / -50 Hz, 2176 samples; phase input = the
               accumulated compensation phase computed like ofdm_sync_sc (inc 2^21 = pi, >> 8, 14 bit)
   Parts B3 / C (tb_sync_rot): bb.hex = {im, re} 8 kHz baseband = sim/mc/rtl_model.ddc_ip (bit-exact DDC)
               of an ADC stream (frame of the link, pure carrier offset applied to the analytic passband
               signal, AWGN with the in-band SNR of sim/mc, ADC -6 dBFS) + meta.json (true n0, CFO, ...)
     B3_p20 / B3_m50 / B3_m30 : CFO +20 / -50 / -30 Hz, SNR 25 dB
     C1_25/15/10/05 : CFO 0, SNR 25/15/10/5 dB              C2_noise : noise only, 500 ms, peak -6 dBFS
     C3_15 : SNR 15 dB, ADC scaled x0.011 (-45 dBFS) -> plateau R ~ 1500 (run with rmin 2000 and 500)
     C4_tone : SNR 20 dB, 25 ms in-band tone burst (33.5 kHz = +500 Hz baseband, rms 2x the frame rms)
               ending 150 ms before the SC preamble (run with nb on / off)
     C5_06 : SNR 6 dB (run with thr 180 / 150 / 128)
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


# ------------------------------------------------------------------ part B: CORDIC
def w32(path, re, im):
    with open(path, 'w') as fh:
        for a, b in zip(re, im):
            fh.write("%08x\n" % (((int(b) & 0xFFFF) << 16) | (int(a) & 0xFFFF)))


def case_B1(out):
    amps = [8191, 4096, 1024, 128]
    th = np.arange(16) * 2 * np.pi / 16
    x, y, A, T = [], [], [], []
    for a in amps:
        for t in th:
            x.append(int(round(a * np.cos(t)))); y.append(int(round(a * np.sin(t)))); A.append(a); T.append(t)
    w32(os.path.join(out, 'atan_in.hex'), x, y)
    return dict(desc='16 angles x amplitudes %s' % amps, amps=amps, x=x, y=y, amp=A, theta=T, n=len(x), mode='atan')


def sync_phase(n, inc):
    """phase channel of ofdm_sync_sc: sx(sx(n * inc, 34) >> 8, 14), 2^13 = pi"""
    def sx(v, w):
        v = int(v) & ((1 << w) - 1)
        return v - (1 << w) if v >> (w - 1) else v
    return [sx(sx(k * inc, 34) >> 8, 14) for k in n]


def case_B2(out, df):
    n = np.arange(2176)
    a, ph0 = 6000.0, 0.3
    z = a * np.exp(1j * (2 * np.pi * df / 8000.0 * n + ph0))
    re, im = np.round(z.real).astype(int), np.round(z.imag).astype(int)
    inc = int(round(-df / 8000.0 * 2 ** 22))              # 2^21 = pi per sample
    ph = sync_phase(n, inc)
    w32(os.path.join(out, 'rot_in.hex'), re, im)
    with open(os.path.join(out, 'rot_ph.hex'), 'w') as fh:
        for p in ph:
            fh.write("%04x\n" % (p & 0xFFFF))
    return dict(desc='tone A=6000, CFO %+g Hz, 2176 samples, compensation phase inc %d (2^21 = pi)' % (df, inc),
                df=df, amp=a, ph0=ph0, inc=inc, n=len(n), mode='rot')


# ------------------------------------------------------------------ parts B3 / C: baseband for ofdm_sync_sc
def link_bb(seed, snr, df=0.0, pre=0, post=0, scale=1.0, burst=None, nframes=1, noise_only_ms=None):
    """ADC stream of the link -> bit-exact DDC -> 16-bit baseband. pre/post: extra ADC zeros (before noise).
    burst = (start_adc, len_adc, f_hz, rms_ratio): tone burst (passband) relative to the frame rms.
    Returns (re, im, meta)."""
    import mc_chain as MC, fec, rtl_model as RM
    import scipy.signal as ss
    rng = np.random.default_rng(seed)
    txs = []
    for k in range(nframes):
        info = fec.make_info(rng.integers(0, 256, 109).astype(np.uint8))
        bits, fr, bb, tx = MC.build_tx(info, 0)
        txs.append(tx)
    tx = np.concatenate([np.zeros(pre)] + txs + [np.zeros(post)])
    if noise_only_ms is not None:
        tx = np.zeros(int(noise_only_ms * 96))
        fr = np.zeros(0)
    nfr = len(fr)
    a0 = pre + int(round(MC.LEAD * MC.DEC)); a1 = a0 + nfr * MC.DEC
    if df:
        n = np.arange(len(tx))
        tx = np.real(ss.hilbert(tx) * np.exp(2j * np.pi * df / FS * n))
    clean = tx.copy()
    if burst is not None:
        b0, bl, fb, ratio = burst
        rms = np.sqrt(np.mean(clean[a0:a1] ** 2))
        k = np.arange(bl)
        win = np.minimum(1, np.minimum(k, bl - 1 - k) / 96.0)        # 1 ms ramps
        clean[b0:b0 + bl] += ratio * rms * np.sqrt(2) * win * np.cos(2 * np.pi * fb / FS * k)
    if noise_only_ms is not None:
        sig2 = 1.0
        rx = rng.normal(0, 1.0, len(clean))
    else:
        p = np.mean(tx[a0:a1] ** 2)
        sig2 = p / 10 ** (snr / 10) * (FS / 2) / 4000.0
        rx = clean + rng.normal(0, np.sqrt(sig2), len(clean))
    adc = MC.to_adc(rx)
    if scale != 1.0:
        adc = np.round(adc * scale).astype(np.int64)
    re, im = RM.ddc_ip(adc)
    meta = dict(snr_db=snr, cfo_hz=df, seed=seed, pre_adc=pre, n_adc=int(len(adc)), scale=scale,
                adc_peak=int(np.max(np.abs(adc))), frame_adc=[int(a0), int(a1)])
    if noise_only_ms is None:
        # true n0: bit-exact sync on the noiseless stream (same scaling as the noisy one); the frame found
        # nearest to the nominal SC position (the FFT-based Hilbert transform leaves tiny pre-echoes)
        cadc = np.round(clean / np.max(np.abs(rx)) * 0.5 * 2 ** 23 * scale).astype(np.int64)
        cr, ci = RM.ddc_ip(cadc)
        nom = a0 // 12 + 27
        _, tr = RM.sync(cr, ci, rmin=1, want_trace=True)
        fr0, tr = RM.sync(cr, ci, rmin=max(1, int(tr['R'].max() // 100)), want_trace=True)
        fr0 = [f for f in fr0 if abs(f['n0'] - nom) <= 64]
        meta['n0_nominal'] = int(nom)
        meta['n0_true'] = int(fr0[0]['n0']) if fr0 else None
        meta['frame_bb'] = [int(a0 // 12), int(a1 // 12)]
        meta['R_plateau_clean'] = int(tr['R'][fr0[0]['n0'] - 8 + 127]) if fr0 else None
        if burst is not None:
            meta['burst_bb'] = [int(burst[0] // 12), int((burst[0] + burst[1]) // 12)]
    return re, im, meta


def write_bb(out, re, im, meta, desc):
    w32(os.path.join(out, 'bb.hex'), re, im)
    meta.update(desc=desc, n=int(len(re)), mode='bb')
    return meta


def bbcase(seed, snr, df, desc, **kw):
    def f(out):
        re, im, meta = link_bb(seed, snr, df, **kw)
        return write_bb(out, re, im, meta, desc)
    return f


C5_SEED = 79          # illustration: first seed >= 70 where the model misses with thr 180 and detects with 150


def tone_burst_case(out):
    # preamble starts at a0 = pre + LEAD*12; burst [a0 - 175 ms, a0 - 150 ms)
    pre = 9600
    a0 = pre + 777 * 12
    b0 = a0 - int(0.175 * FS); bl = int(0.025 * FS)
    re, im, meta = link_bb(61, 20.0, 0.0, pre=pre, burst=(b0, bl, 33500.0, 2.0))
    return write_bb(out, re, im, meta, 'frame SNR 20 dB + 25 ms tone burst 33.5 kHz (2x frame rms) 150 ms before the preamble')


CASES = {'A1_tone': case_A1, 'A2_ofdm': case_A2, 'B1_atan': case_B1,
         'B2_p20': lambda o: case_B2(o, 20.0), 'B2_m50': lambda o: case_B2(o, -50.0),
         'B3_p20': bbcase(31, 25.0, 20.0, 'frame, CFO +20 Hz, SNR 25 dB'),
         'B3_m50': bbcase(32, 25.0, -50.0, 'frame, CFO -50 Hz, SNR 25 dB'),
         'B3_m30': bbcase(33, 25.0, -30.0, 'frame, CFO -30 Hz, SNR 25 dB'),
         'C1_25': bbcase(41, 25.0, 0.0, 'frame, SNR 25 dB'),
         'C1_15': bbcase(42, 15.0, 0.0, 'frame, SNR 15 dB'),
         'C1_10': bbcase(43, 10.0, 0.0, 'frame, SNR 10 dB'),
         'C1_05': bbcase(44, 5.0, 0.0, 'frame, SNR 5 dB'),
         'C2_noise': bbcase(45, None, 0.0, 'noise only, 500 ms, peak -6 dBFS', noise_only_ms=500),
         'C3_15': bbcase(51, 15.0, 0.0, 'frame, SNR 15 dB, ADC x0.011 (-45 dBFS)', scale=0.011),
         'C4_tone': tone_burst_case,
         'C5_06': bbcase(C5_SEED, 6.0, 0.0, 'frame, SNR 6 dB'),
         }

if __name__ == '__main__':
    case, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    r = CASES[case](out)
    if isinstance(r, tuple):                                  # part A: ADC samples
        x24, meta = r
        assert x24.min() >= -2 ** 23 and x24.max() < 2 ** 23
        x16 = np.asarray(x24, np.int64) >> 8                  # i2s_ch_sel, gain_shift 0
        w16(os.path.join(out, 'x16.hex'), x16)
        np.save(os.path.join(out, 'adc24.npy'), np.asarray(x24, np.int64))
        meta.update(n=int(len(x24)))
    else:
        meta = r
    meta.update(case=case)
    json.dump(meta, open(os.path.join(out, 'meta.json'), 'w'), indent=1)
    print("case %s: %d samples (%s)" % (case, meta['n'], meta['desc']))

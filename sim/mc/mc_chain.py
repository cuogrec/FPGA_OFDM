"""One Monte Carlo trial of the 33 kHz OFDM link: TX (FEC frame) -> channel -> RX model.

TX     : 109 random payload bytes + CRC-16 -> fec.tx_bits (K=7 R=1/2, interleaver, PN9)
         -> model/ofdm_ref.build_frame (SC preamble, LTF, [repeated LTF], 16 QPSK symbols + pilots)
         -> [777 zero samples | frame | 400 zero samples] at 8 kHz (as sim/gen_vectors.py)
         -> ofdm_ref.upconvert (33 kHz, 96 kHz)
Channel: as sim/gen_vectors.py: time scaling by (1 + ppm) (scipy.signal.resample), multipath
         '4tap' h[0]=1, h[37]=0.5, h[90]=-0.3, h[150]=0.15 (up to 1.56 ms) or 'awgn' (h = 1),
         optional fading of the reflections: cos(2 pi fade t + phase) (gen_vectors 'fade';
         the phase is random per trial here), AWGN.
         SNR = in-band SNR: signal power measured over the frame, noise power inside the 4 kHz
         occupied band (sigma^2 = p_frame / SNR * (FS/2) / 4000). See README for the relation to
         the nominal SNR of gen_vectors.py.
ADC    : 24 bit, peak at -6 dBFS (round(rx / max|rx| * 0.5 * 2^23)), as gen_vectors.py.
RX     : rtl_model.receive (bit-exact DDC / sync / eq / cmpy / demap, approx. CORDIC / FFT),
         thr 180, rmin 4000, gain_shift 0, bb_shift 2, toffs 0, nb_off 0.
Decode : fec.viterbi (= sw/ofdm33_app.c fec_decode + CRC check).
Genie  : float receiver on the same noisy signal: exact resampling back (1+ppm), float DDC,
         exact symbol timing, true channel per subcarrier and per symbol (from the noiseless
         signal through the same processing), Z = Y conj(H), same QPSK slicer and Viterbi.
"""
import math, os, sys
import numpy as np
import scipy.signal as ss

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import rtl_model as RM          # noqa: E402
import fec                      # noqa: E402
import ofdm_ref as M            # noqa: E402  (model/ofdm_ref.py, path added by rtl_model)

LEAD, GAP = 777, 400
FS, DEC, FC = M.FS, M.DEC, M.FC
H4 = np.zeros(151); H4[0] = 1; H4[37] = 0.5; H4[90] = -0.3; H4[150] = 0.15
H_FLOAT = M.fir_coeffs()
CFO_UNIT_HZ = 8000.0 / (2 * 64) / 8192.0          # 1 LSB of cfo_phase = 0.00763 Hz
FRAME_SYMS = {0: 18, 8: 19, 4: 21}


def frame_syms(ltf_rep):
    return RM.n_out_syms(ltf_rep) + 1                # + SC preamble


def build_tx(info, ltf_rep):
    bits = fec.tx_bits(info)
    fr = M.build_frame(bits.astype(np.int64), ltf_rep)   # uint8 would wrap in 1 - 2*b
    bb = np.concatenate([np.zeros(LEAD), fr, np.zeros(GAP)])
    return bits, fr, bb, M.upconvert(bb)


def channel(tx, chan, ppm, fade=0.0, fade_ph=0.5):
    """noiseless received passband signal (gen_vectors.py model)"""
    if ppm:
        tx = ss.resample(tx, int(round(len(tx) / (1 + ppm * 1e-6))))
    if chan == 'awgn':
        return tx.copy()
    rx_direct = tx.copy()                                     # h[0] = 1
    refl = np.convolve(tx, H4 - np.eye(1, len(H4), 0)[0])[:len(tx)]
    if fade:
        t = np.arange(len(tx)) / FS
        return rx_direct + np.cos(2 * np.pi * fade * t + fade_ph) * refl
    return rx_direct + refl


def frame_span(nfr, ppm):
    a0 = int(round(LEAD * DEC / (1 + ppm * 1e-6)))
    a1 = int(round((LEAD + nfr) * DEC / (1 + ppm * 1e-6)))
    return a0, a1


def add_noise(clean, snr_db, a0, a1, rng):
    p = np.mean(clean[a0:a1] ** 2)
    sig2 = p / 10 ** (snr_db / 10) * (FS / 2) / 4000.0
    return clean + rng.normal(0, np.sqrt(sig2), len(clean)), sig2


def to_adc(rx):
    return np.round(rx / np.max(np.abs(rx)) * 0.5 * 2 ** 23).astype(np.int64)


# ------------------------------------------------------------------ genie receiver
def _float_bb(y, ntx):
    if len(y) != ntx:
        y = ss.resample(y, ntx)                               # undo the time scaling exactly
    n = np.arange(len(y))
    z = y * np.exp(-2j * np.pi * FC / FS * n)
    return np.convolve(z, H_FLOAT)[:len(y)][::DEC]


def symbol_X(bits, ltf_rep):
    """frequency-domain values of every symbol after the preamble (LTF / data), 128 bins"""
    q = M.qpsk_map(bits.astype(np.int64)).reshape(M.NSYM, len(M.DATA))
    ltf = np.zeros(128, complex)
    for f, x in zip(M.ACTIVE, M.LTF):
        ltf[f % 128] = x
    out, types = [ltf], ['L']
    for s in range(M.NSYM):
        if ltf_rep and s and s % ltf_rep == 0:
            out.append(ltf); types.append('L')
        X = np.zeros(128, complex)
        for f, x in zip(M.DATA, q[s]):
            X[f % 128] = x
        for p in M.PILOTS:
            X[p % 128] = 1.0
        out.append(X); types.append('D')
    return np.array(out), types


DATA_BINS = np.array([f % 128 for f in M.DATA])


def genie_bits(rx_noisy, rx_clean, ntx, bits, ltf_rep):
    Xs, types = symbol_X(bits, ltf_rep)
    yn = _float_bb(rx_noisy, ntx); yc = _float_bb(rx_clean, ntx)
    out = []
    for j, (X, ty) in enumerate(zip(Xs, types)):
        if ty != 'D':
            continue
        st = LEAD + 160 * (j + 1) + 32                        # useful part of symbol j (after SC)
        Yn = np.fft.fft(yn[st:st + 128]); Yc = np.fft.fft(yc[st:st + 128])
        H = Yc[DATA_BINS] / X[DATA_BINS]
        Z = Yn[DATA_BINS] * np.conj(H)
        out.append(np.stack([(Z.real < 0), (Z.imag < 0)], 1).reshape(-1))
    return np.concatenate(out).astype(np.uint8)


# ------------------------------------------------------------------ reference n0 (noiseless)
_N0REF = {}


def n0_ref(chan, ppm, fade, fade_ph, ltf_rep):
    key = (chan, ppm, fade, round(fade_ph, 6), ltf_rep)
    if key not in _N0REF:
        info = fec.make_info(np.zeros(109, np.uint8))
        _, fr, bb, tx = build_tx(info, ltf_rep)
        clean = channel(tx, chan, ppm, fade, fade_ph)
        frames, _ = RM.receive(to_adc(clean), ltf_rep)
        _N0REF[key] = frames[0]['n0'] if frames else None
    return _N0REF[key]


# ------------------------------------------------------------------ one trial
def trial(cfg, seed, genie=True):
    """cfg: dict(chan, snr, ppm, fade=0, ltf_rep=0). Returns a result dict."""
    rng = np.random.default_rng(seed)
    chan, snr, ppm = cfg['chan'], cfg['snr'], cfg.get('ppm', 0)
    fade, ltf_rep = cfg.get('fade', 0.0), cfg.get('ltf_rep', 0)
    fade_ph = rng.uniform(0, 2 * np.pi) if fade else 0.5
    payload = rng.integers(0, 256, 109).astype(np.uint8)
    info = fec.make_info(payload)
    bits, fr, bb, tx = build_tx(info, ltf_rep)
    clean = channel(tx, chan, ppm, fade, fade_ph)
    a0, a1 = frame_span(len(fr), ppm)
    rx, sig2 = add_noise(clean, snr, a0, a1, rng)
    adc = to_adc(rx)
    frames, _ = RM.receive(adc, ltf_rep)
    ref = n0_ref(chan, ppm, fade, fade_ph, ltf_rep)
    exp_n0 = ref if ref is not None else LEAD + 27
    hit = [f for f in frames if abs(f['n0'] - exp_n0) <= 64]
    res = dict(seed=seed, n_sync=len(frames), n_false=len(frames) - (1 if hit else 0), n0_ref=ref,
               cfo_true_hz=ppm * 1e-6 * FC, sig2=sig2, adc_scale=0.5 * 2 ** 23 / np.max(np.abs(rx)))
    if hit:
        f = hit[0]
        dinfo, ok, nraw = fec.viterbi(f['bits'][None, :])
        cerr = int(np.sum(fec.bytes_to_bits(dinfo[0]) != fec.bytes_to_bits(info)))
        res.update(det=True, n0=f['n0'], phi=f['phi'], cfo_hz=f['phi'] * CFO_UNIT_HZ,
                   raw_err=int(np.sum(f['bits'] != bits)), coded_err=cerr, crc_ok=bool(ok[0]),
                   nraw=int(nraw[0]), undetected=bool(ok[0]) and cerr > 0)
    else:
        res.update(det=False, raw_err=None, coded_err=None, crc_ok=False, undetected=False)
    if genie:
        gb = genie_bits(rx, clean, len(tx), bits, ltf_rep)
        ginfo, gok, _ = fec.viterbi(gb[None, :])
        res.update(g_raw_err=int(np.sum(gb != bits)),
                   g_coded_err=int(np.sum(fec.bytes_to_bits(ginfo[0]) != fec.bytes_to_bits(info))),
                   g_crc_ok=bool(gok[0]))
    return res


def noise_only_segment(sigma_adc, nsec, seed):
    """false-alarm test: noise only (no frame) at the ADC, nsec seconds of real time"""
    rng = np.random.default_rng(seed)
    n = int(nsec * FS)
    adc = np.clip(np.round(rng.normal(0, sigma_adc, n)), -2 ** 23, 2 ** 23 - 1).astype(np.int64)
    bre, bim = RM.ddc_ip(adc)
    frames, tr = RM.sync(bre, bim, want_trace=True)
    return dict(n_det=len(frames), n0=[f['n0'] for f in frames], nbb=len(bre),
                rmax=int(tr['R'].max()), rmean=float(tr['R'][256:].mean()),
                n_above=int(tr['above'].sum()),
                metric_max=float(np.max(tr['pabs'][256:] * 2.0 / np.maximum(tr['R'][256:], 1))))

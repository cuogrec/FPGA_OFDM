"""Receiver model used by the Monte Carlo runs.

Bit-exact (proven against XSim / the real IP in sim/vivado):
  * ddc_ip()      : i2s_ch_sel (gain 0) + DDS Compiler + cmpy + FIR Compiler (the IP-faithful
                    model of sim/vivado/py/check_vivado.py: DDS LUT round(32766 cos(2pi(ph+1/2)/2^16)),
                    first DDS sample = 1*PINC, coefficients round(h*2^18), acc >> 19, output m
                    after input 12m+11)
  * sync()        : ofdm_sync_sc -- vectorised version of ref_model.sync_model (same integers),
                    extended with ltf_rep exactly like the RTL output reader
  * eq()          : ofdm_eq_ctrl -- ref_model.eq_model extended with ltf_rep (RTL counters)
  * cmpy / demap  : ref_model.cmpy_model / ref_model.demap_model (imported unchanged)
Approximate (as in check_vivado.py; XSim showed <= 1 LSB / -55 dB differences):
  * CORDIC translate: trunc(atan2(y, x)/pi * 2^13)
  * CORDIC rotate   : floor of the float rotation;  FFT: numpy FFT, rounded
"""
import math, os, re, sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'sim', 'vivado', 'py'))
sys.path.insert(0, os.path.join(ROOT, 'model'))
import ref_model as R          # noqa: E402  (sim/vivado/py/ref_model.py, unchanged)

NFFT, NCP, NSYM = 128, 32, 16
L = NFFT // 2
SYML = NFFT + NCP
HOLD = NCP // 2
MAXP = 4 * NCP + 2 * L


# ------------------------------------------------------------------ FIR coefficients
def _bd_coeffs():
    """CoefficientVector of fir_dec in tcl/ofdm33_rx_bd.tcl, quantised like FIR Compiler
    (Quantize_Only, 16 bit, 18 fractional bits -> round(h * 2^18))"""
    txt = open(os.path.join(ROOT, 'tcl', 'ofdm33_rx_bd.tcl')).read()
    m = re.search(r'CoefficientVector\s+\{([^}]*)\}', txt)
    h = np.array([float(v) for v in m.group(1).split(',')])
    return np.round(h * 2 ** 18).astype(np.int64)


Q_FIR = _bd_coeffs()
_mif = os.path.join(ROOT, 'sim', 'vivado', 'build', 'chain', 'proj', 'ip', 'fir_dec', 'fir_dec.mif')
if os.path.exists(_mif):                       # cross-check with the file the IP generated
    q = [R.s16(int(l.split()[0], 16)) for l in open(_mif) if l.strip()]
    assert np.array_equal(np.array(q + q[::-1]), Q_FIR), "fir_dec.mif != round(h*2^18)"


# ------------------------------------------------------------------ DDC (IP-faithful)
def ddc_ip(adc24):
    """24-bit ADC samples (int) -> complex 16-bit baseband (re, im int64 arrays), 8 kHz"""
    x16 = np.asarray(adc24, np.int64) >> 8                     # i2s_ch_sel, gain_shift 0
    ph = ((np.arange(len(x16)) + 1) * 43008) & 0xFFFF          # first DDS sample = 1*PINC
    t = 2 * np.pi * (ph + 0.5) / 65536
    cs = np.round(np.cos(t) * 32766).astype(np.int64)
    sn = np.round(np.sin(t) * 32766).astype(np.int64)
    mr = (x16 * cs) >> 17; mi = (x16 * sn) >> 17               # cmpy 16x16 -> [32:17]
    fr = np.convolve(mr, Q_FIR) >> 19; fi = np.convolve(mi, Q_FIR) >> 19
    n = len(x16)
    return fr[11:n:12].copy(), fi[11:n:12].copy()             # output m after input 12m+11


# ------------------------------------------------------------------ helpers
def sx(x, w):
    x = np.asarray(x, np.int64) & ((1 << w) - 1)
    return np.where(x >> (w - 1), x - (1 << w), x)


def _shift(v, k):
    out = np.zeros_like(v)
    if k < len(v):
        out[k:] = v[:len(v) - k]
    return out


def _pq_abs(a, b):
    a = np.abs(a); b = np.abs(b)
    return np.maximum(a, b) + (np.minimum(a, b) >> 1)


def cart_sat(v, bb_shift):
    t = (np.asarray(v, np.int64) << bb_shift) >> 2
    return np.clip(t, -8191, 8191)


def n_out_syms(ltf_rep, nsym=NSYM):
    """symbols sent by ofdm_sync_sc after the SC preamble: LTF + data + repeated LTFs"""
    nx = (int(math.ceil(nsym / ltf_rep)) - 1) if ltf_rep else 0
    return 1 + nsym + nx


def out_sym_types(ltf_rep, nsym=NSYM):
    """list of 'L'/'D' in the order the RTL output reader produces them"""
    seq = ['L']; odc = 0; omc = 0; o_ltf = False
    while True:
        if o_ltf:
            seq.append('L'); o_ltf = False; omc = 0; continue
        seq.append('D')
        if odc == nsym - 1:
            break
        odc += 1
        if ltf_rep and omc == ltf_rep - 1:
            o_ltf = True
        else:
            omc += 1
    return seq


# ------------------------------------------------------------------ ofdm_sync_sc
def sync(re, im, thr=180, rmin=4000, toffs=0, nb_off=0, bb_shift=2, ltf_rep=0, nsym=NSYM,
         atan=R.cordic_atan, want_trace=False):
    """Vectorised ofdm_sync_sc. Returns list of frames (dicts like ref_model.sync_model,
    'out' replaced by arrays cart_re, cart_im, phase) and optionally the metric trace."""
    re = np.asarray(re, np.int64); im = np.asarray(im, np.int64)
    n = len(re)
    ar, ai = _shift(re, L), _shift(im, L)
    cr, ci = _shift(re, 2 * L), _shift(im, 2 * L)
    er, ei = _shift(re, L // 2), _shift(im, L // 2)
    fr, fi = _shift(re, 3 * L // 2), _shift(im, 3 * L // 2)
    Pr = np.cumsum((ar * re + ai * im) - (cr * ar + ci * ai))
    Pi = np.cumsum((ar * im - ai * re) - (cr * ai - ci * ar))
    Rr = np.cumsum((re * re + im * im) - (cr * cr + ci * ci))
    Qr = np.cumsum((er * re + ei * im) - (fr * ar + fi * ai))
    Qi = np.cumsum((er * im - ei * re) - (fr * ai - fi * ar))
    pabs = _pq_abs(Pr, Pi); qabs = _pq_abs(Qr, Qi)
    nb_ok = np.ones(n, bool) if nb_off else (qabs * 8 < pabs * 5)
    above = (pabs * 512 >= Rr * thr) & (Rr >= rmin) & (Rr > 0) & nb_ok
    toffs_s = toffs - 256 if toffs & 0x80 else toffs
    nout = n_out_syms(ltf_rep, nsym)
    frames = []
    ab = above.tolist(); pa = pabs.tolist()
    st = 0; below = 0; d1 = d2 = 0; best = 0; k = 0
    while k < n:                                   # detection FSM (same as the RTL)
        a = ab[k]; met_d = k - (2 * L - 1)
        if st == 0:                                # WAITLOW
            if a:
                below = 0
            elif below == HOLD - 1:
                below = 0; st = 1
            else:
                below += 1
        elif st == 1:                              # ARM
            if a:
                d1 = d2 = met_d; below = 0; best = k; st = 2
        else:                                      # PLAT
            old = below
            if a:
                d2 = met_d; below = 0
                if pa[k] > pa[best]:
                    best = k
            else:
                below += 1
            if ((met_d - d1) & 0xFFFFFFFF) > MAXP:
                st = 0; below = 0
            elif (not a) and old == HOLD - 1:
                n0 = ((d1 + d2) >> 1) + NCP // 4 + toffs_s
                x, y = int(Pr[best]), int(Pi[best])
                while x > 8191 or x < -8191 or y > 8191 or y < -8191:
                    x >>= 1; y >>= 1
                cx, cy = R.s16(x), R.s16(y)
                phi = atan(cx, cy)
                inc = int(sx(-(int(sx(phi, 16)) << 2), 22))
                s_idx = np.arange(nout)[:, None]; i_idx = np.arange(NFFT)[None, :]
                ooff = (SYML * (s_idx + 1) + i_idx).reshape(-1)
                addr = n0 + ooff
                valid = (addr >= 0) & (addr < n)
                aa = np.clip(addr, 0, n - 1)
                vr = np.where(valid, re[aa], 0); vi = np.where(valid, im[aa], 0)
                ph = sx(sx(ooff * inc, 34) >> 8, 14)
                n_last = n0 + SYML * nout + NFFT - 1
                frames.append(dict(d1=d1, d2=d2, n0=n0, Pbr=int(Pr[best]), Pbi=int(Pi[best]),
                                   pbest=int(pabs[best]), cfo_x=cx, cfo_y=cy, phi=phi, n_last=n_last,
                                   complete=n_last < n, cart_re=cart_sat(vr, bb_shift),
                                   cart_im=cart_sat(vi, bb_shift), phase=ph))
                k = n_last + 1; st = 0; below = 0       # metric ignored until the frame is out
                continue
        k += 1
    if want_trace:
        return frames, dict(Pr=Pr, Pi=Pi, R=Rr, Qr=Qr, Qi=Qi, pabs=pabs, qabs=qabs, above=above)
    return frames


def frame_out_words(f):
    """cart/phase/tlast list in the ref_model format (for cross-checks)"""
    w = ((f['cart_im'] & 0xFFFF) << 16) | (f['cart_re'] & 0xFFFF)
    return [(int(a), int(b), int(i % NFFT == NFFT - 1)) for i, (a, b) in enumerate(zip(w, f['phase']))]


# ------------------------------------------------------------------ CORDIC rotate + FFT (approx.)
def rot_fft(f):
    """float CORDIC rotate (truncated) + unscaled FFT (rounded) -> (nsym, 128) complex int"""
    th = f['phase'].astype(float) / 8192.0 * np.pi
    xr = f['cart_re'].astype(float); xi = f['cart_im'].astype(float)
    yr = np.floor(xr * np.cos(th) - xi * np.sin(th)); yi = np.floor(xr * np.sin(th) + xi * np.cos(th))
    Y = np.fft.fft((yr + 1j * yi).reshape(-1, NFFT), axis=1)
    return np.round(Y.real) + 1j * np.round(Y.imag)


# ------------------------------------------------------------------ ofdm_eq_ctrl (with ltf_rep)
LTF_BITS = R.LTF_BITS


def eq(fft_syms, ltf_rep=0, nsym=NSYM):
    """bit-exact ofdm_eq_ctrl incl. repeated LTFs: returns (H_list, sh_list, ab) like ref_model"""
    H_list, sh_list, ab = [], [], []
    H = [(0, 0)] * 64
    sh = 0; is_ltf = True; dcnt = 0; mcnt = 0; Mq = 0; maxabs = 0
    for Y in fft_syms:
        yrs = Y.real.astype(np.int64); yis = Y.imag.astype(np.int64)
        for k in list(range(1, 33)) + list(range(96, 128)):
            yr, yi = int(yrs[k]), int(yis[k])
            ai = k - 1 if k <= 32 else k - 64
            if is_ltf:
                jj = k + 31 if k <= 32 else k - 96
                neg = (LTF_BITS >> jj) & 1
                H[ai] = (R.sx(-yr, 24), R.sx(-yi, 24)) if neg else (yr, yi)
                maxabs = max(maxabs, abs(yr), abs(yi))
            else:
                hr, hi = H[ai]
                a = (R._sat16(yi, sh) << 16) | R._sat16(yr, sh)
                b = (R._sat16(R.sx(-hi, 24), sh) << 16) | R._sat16(hr, sh)
                tu = ((1 if dcnt == nsym - 1 else 0) << 7) | (ai & 0x3F)
                ab.append((a, tu, int(ai == 63), b))
        if is_ltf:                                  # TLAST of an LTF
            m = R._msb(maxabs)
            sh = m - 13 if m > 13 else 0
            if dcnt == 0:
                Mq = ltf_rep
            H_list.append(list(H)); sh_list.append(sh)
            is_ltf = False; mcnt = 0
        elif dcnt == nsym - 1:                      # frame done
            dcnt = 0; is_ltf = True; maxabs = 0
        else:
            dcnt += 1
            if Mq != 0 and mcnt == Mq - 1:
                is_ltf = True; maxabs = 0
            else:
                mcnt += 1
    return H_list, sh_list, ab


def demap_bits(fft_syms, ltf_rep=0):
    """eq_ctrl -> cmpy -> qpsk_demap -> 1792 channel bits (LSB-first word order)"""
    _, sh, ab = eq(fft_syms, ltf_rep)
    words = R.demap_model(R.cmpy_model(ab))
    return R.bits_from_words([w for w, _ in words]).astype(np.uint8), words, sh


def receive(adc24, ltf_rep=0, thr=180, rmin=4000, bb=None):
    """full receiver on an ADC stream -> list of decoded frames (sync info + channel bits)"""
    if bb is None:
        bb = ddc_ip(adc24)
    frames = sync(bb[0], bb[1], thr=thr, rmin=rmin, ltf_rep=ltf_rep)
    out = []
    for f in frames:
        if not f['complete']:
            continue
        bits, words, sh = demap_bits(rot_fft(f), ltf_rep)
        f = dict(f); f['bits'] = bits; f['words'] = words; f['sh'] = sh
        del f['cart_re'], f['cart_im'], f['phase']
        out.append(f)
    return out, bb

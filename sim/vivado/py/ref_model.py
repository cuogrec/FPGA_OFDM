"""Bit-exact Python reference of the custom RTL blocks (rtl/*.v), used by the XSim
testbenches in sim/vivado.  Integer arithmetic follows the Verilog line by line:

  sync_model   : ofdm_sync_sc  (P, R, Q recursions, 'above', detection FSM, n0,
                 P normalisation for CORDIC translate, output stream cart/phase)
  cordic_atan  : behavioural CORDIC translate (same as sim/tb_rx.v: trunc(atan2/pi*2^13))
  rot_fft      : float model of CORDIC rotate + xFFT unscaled (produces FFT vectors)
  eq_model     : ofdm_eq_ctrl  (H, sh, A/B operand stream)
  cmpy_model   : Complex Multiplier 16x16 -> 33 bit, 24 MSB (truncate)
  demap_model  : ofdm_qpsk_demap (pilot interpolation, hard decision, LSB-first words)
"""
import math
import numpy as np

NFFT, NCP, NSYM = 128, 32, 16
L = NFFT // 2
SYML = NFFT + NCP
HOLD = NCP // 2
MAXP = 4 * NCP + 2 * L
LTF_BITS = 0xE78B72904CE8FBC1          # ofdm_eq_ctrl parameter


def s16(x):
    x &= 0xFFFF
    return x - 0x10000 if x & 0x8000 else x


def sx(x, w):
    x &= (1 << w) - 1
    return x - (1 << w) if x >> (w - 1) else x


def load_bb_hex(path):
    re, im = [], []
    for ln in open(path):
        ln = ln.strip()
        if not ln:
            continue
        v = int(ln, 16)
        re.append(s16(v)); im.append(s16(v >> 16))
    return np.array(re, dtype=np.int64), np.array(im, dtype=np.int64)


def cordic_atan(x, y):
    """behavioural CORDIC translate: phase in scaled radians, 2^13 == pi, truncated"""
    return int(math.atan2(float(y), float(x)) / math.pi * 8192.0)


def _abs48(v):
    return -v if v < 0 else v


def _pq_abs(a, b):
    a, b = _abs48(a), _abs48(b)
    mx, mn = (a, b) if a > b else (b, a)
    return mx + (mn >> 1)


def sync_model(re, im, thr=180, rmin=4000, toffs=0, nb_off=0, bb_shift=2,
               nsym=NSYM, atan=cordic_atan, trace=False):
    """Returns (frames, tr).  frames: list of dicts with d1,d2,n0,Pbr,Pbi (best P),
    cfo_x,cfo_y (normalised CORDIC input), phi, out (list of (cart_word, phase, tlast)).
    tr (if trace): dict of per-sample arrays (met_d, Pr, Pi, R, Qr, Qi, pabs, qabs, above)."""
    n = len(re)
    def smp(k):
        return (int(re[k]), int(im[k])) if k >= 0 else (0, 0)
    Pr = Pi = R = Qr = Qi = 0
    st = 'WAITLOW'; below = 0
    frames = []
    d1 = d2 = 0; Pbr = Pbi = 0; pbest = 0
    skip_until = -1
    tr = {k: [] for k in ('met_d', 'Pr', 'Pi', 'R', 'Qr', 'Qi', 'pabs', 'qabs', 'above')} if trace else None
    toffs_s = toffs - 256 if toffs & 0x80 else toffs
    for k in range(n):
        br, bi = smp(k); ar, ai = smp(k - L); cr, ci = smp(k - 2 * L)
        er, ei = smp(k - L // 2); fr, fi = smp(k - 3 * L // 2)
        Pr += (ar * br + ai * bi) - (cr * ar + ci * ai)
        Pi += (ar * bi - ai * br) - (cr * ai - ci * ar)
        R += (br * br + bi * bi) - (cr * cr + ci * ci)
        Qr += (er * br + ei * bi) - (fr * ar + fi * ai)
        Qi += (er * bi - ei * br) - (fr * ai - fi * ar)
        met_d = k - (2 * L - 1)
        pabs = _pq_abs(Pr, Pi); qabs = _pq_abs(Qr, Qi)
        nb_ok = nb_off or (qabs * 8 < pabs * 5)
        above = (pabs * 512 >= R * thr) and (R >= rmin) and (R > 0) and nb_ok
        if trace:
            for key, v in (('met_d', met_d), ('Pr', Pr), ('Pi', Pi), ('R', R), ('Qr', Qr),
                           ('Qi', Qi), ('pabs', pabs), ('qabs', qabs), ('above', int(above))):
                tr[key].append(v)
        if k <= skip_until:          # D_NORM .. D_OUT: metric ignored
            continue
        if st == 'WAITLOW':
            if above:
                below = 0
            elif below == HOLD - 1:
                below = 0; st = 'ARM'
            else:
                below += 1
        elif st == 'ARM':
            if above:
                d1 = d2 = met_d; below = 0; Pbr, Pbi, pbest = Pr, Pi, pabs; st = 'PLAT'
        elif st == 'PLAT':
            old_below = below
            if above:
                d2 = met_d; below = 0
                if pabs > pbest:
                    Pbr, Pbi, pbest = Pr, Pi, pabs
            else:
                below += 1
            if ((met_d - d1) & 0xFFFFFFFF) > MAXP:
                st = 'WAITLOW'; below = 0
            elif (not above) and old_below == HOLD - 1:
                n0 = ((d1 + d2) >> 1) + NCP // 4 + toffs_s
                x, y = Pbr, Pbi
                while x > 8191 or x < -8191 or y > 8191 or y < -8191:
                    x >>= 1; y >>= 1
                cx, cy = s16(x), s16(y)
                phi = atan(cx, cy)
                inc = sx(-(sx(phi, 16) << 2), 22)
                out = []
                for s in range(nsym + 1):                 # LTF + data
                    for i in range(NFFT):
                        a = n0 + SYML * (s + 1) + i
                        ooff = SYML * (s + 1) + i
                        v_re, v_im = smp(a) if a < n else (0, 0)
                        theta = sx(ooff * inc, 34)
                        ph = sx(theta >> 8, 14)
                        out.append((((cart_sat(v_im, bb_shift) & 0xFFFF) << 16) |
                                    (cart_sat(v_re, bb_shift) & 0xFFFF), ph, int(i == NFFT - 1)))
                n_last = n0 + SYML * (nsym + 1) + NFFT - 1
                frames.append(dict(d1=d1, d2=d2, n0=n0, Pbr=Pbr, Pbi=Pbi, pbest=pbest,
                                   cfo_x=cx, cfo_y=cy, phi=phi, n_last=n_last, out=out,
                                   complete=n_last < n))
                skip_until = n_last
                st = 'WAITLOW'; below = 0
    return frames, tr


def cart_sat(v, bb_shift):
    t = (v << bb_shift) >> 2
    return 8191 if t > 8191 else (-8191 if t < -8191 else t)


def rot_fft(out):
    """float model: CORDIC rotate (unity gain, truncate) + unscaled FFT (rounded).
    out: list of (cart_word, phase, tlast) for whole symbols -> list of 128-bin arrays"""
    syms = []
    for s0 in range(0, len(out) - NFFT + 1, NFFT):
        x = np.zeros(NFFT, complex)
        for i in range(NFFT):
            w, ph, _ = out[s0 + i]
            xr, xi = s16(w), s16(w >> 16)
            th = ph / 8192.0 * math.pi
            c, s = math.cos(th), math.sin(th)
            x[i] = math.floor(xr * c - xi * s) + 1j * math.floor(xr * s + xi * c)
        X = np.fft.fft(x)
        syms.append(np.round(X.real).astype(np.int64) + 1j * np.round(X.imag).astype(np.int64))
    return syms


def _absv24(v):
    return -v if v < 0 else v


def _msb(v):
    return v.bit_length() - 1 if v > 0 else 0


def _sat16(v, s):
    t = v >> s
    return 0x7FFF if t > 32767 else (0x8001 if t < -32767 else t & 0xFFFF)


def eq_model(fft_syms, nsym=NSYM):
    """fft_syms: list of 128-bin complex-int arrays, (1 LTF + nsym data) per frame.
    Returns (H_list, sh_list, ab) with ab = list of (a_word, a_tuser, a_tlast, b_word)."""
    H_list, sh_list, ab = [], [], []
    H = [(0, 0)] * 64
    sh = 0; is_ltf = True; dcnt = 0; maxabs = 0
    for Y in fft_syms:
        for k in range(NFFT):
            yr, yi = int(Y[k].real), int(Y[k].imag)
            act = (1 <= k <= 32) or (k >= 96)
            ai = k - 1 if k <= 32 else k - 64
            jj = k + 31 if k <= 32 else k - 96
            if not act:
                continue
            if is_ltf:
                neg = (LTF_BITS >> jj) & 1
                H[ai] = (sx(-yr, 24), sx(-yi, 24)) if neg else (yr, yi)
                maxabs = max(maxabs, max(_absv24(yr), _absv24(yi)))
            else:
                hr, hi = H[ai]
                a = (_sat16(yi, sh) << 16) | _sat16(yr, sh)
                b = (_sat16(sx(-hi, 24), sh) << 16) | _sat16(hr, sh)
                tu = ((1 if dcnt == nsym - 1 else 0) << 7) | (ai & 0x3F)
                ab.append((a, tu, int(ai == 63), b))
        if is_ltf:
            m = _msb(maxabs)
            sh = m - 13 if m > 13 else 0
            H_list.append(list(H)); sh_list.append(sh)
            is_ltf = False
        elif dcnt == nsym - 1:
            dcnt = 0; is_ltf = True; maxabs = 0
        else:
            dcnt += 1
    return H_list, sh_list, ab


def cmpy_model(ab):
    """eq_mult: Z = A*B, full 33-bit, keep [32:9] (truncate). Returns (z_word48, tuser, tlast)"""
    z = []
    for a, tu, tl, b in ab:
        ar, ai = s16(a), s16(a >> 16); br, bi = s16(b), s16(b >> 16)
        pr = ar * br - ai * bi; pi = ar * bi + ai * br
        zr, zi = sx(pr >> 9, 24), sx(pi >> 9, 24)
        z.append((((zi & 0xFFFFFF) << 24) | (zr & 0xFFFFFF), tu, tl))
    return z


PILOTS = (-28, -20, -12, -4, 4, 12, 20, 28)


def _f2i(f):
    return f - 1 if f > 0 else f + 64


def _pil_a(f):
    return (-28 if f < -20 else -20 if f < -12 else -12 if f < -4 else
            -4 if f < 4 else 4 if f < 12 else 12 if f < 20 else 20)


def demap_model(z):
    """z: list of (word48, tuser, tlast) -> list of (word32, tlast)"""
    Z = [(0, 0)] * 64
    words = []; word = 0; bcnt = 0
    for w, tu, tl in z:
        Z[tu & 0x3F] = (sx(w, 24), sx(w >> 24, 24))
        if not tl:
            continue
        last_sym = (tu >> 7) & 1
        pmax = 0
        for fp in PILOTS:
            pr, pi = Z[_f2i(fp)]
            pmax = max(pmax, max(_absv24(pr), _absv24(pi)))
        m = _msb(pmax); psh = m - 12 if m > 12 else 0
        for f in range(-32, 33):
            if f == 0 or f in PILOTS:
                continue
            fa = _pil_a(f); fb = fa + 8
            wb = min(max(f - fa, 0), 8); wa = 8 - wb
            zar, zai = Z[_f2i(fa)][0] >> psh, Z[_f2i(fa)][1] >> psh
            zbr, zbi = Z[_f2i(fb)][0] >> psh, Z[_f2i(fb)][1] >> psh
            Cr = s16((zar * wa + zbr * wb) >> 3); Ci = s16((zai * wa + zbi * wb) >> 3)
            zr, zi = Z[_f2i(f)]
            dre = zr * Cr + zi * Ci; dim = zi * Cr - zr * Ci
            word |= (1 if dre < 0 else 0) << bcnt
            word |= (1 if dim < 0 else 0) << (bcnt + 1)
            if bcnt == 30:
                words.append((word, int(last_sym and f == 32)))
                word = 0; bcnt = 0
            else:
                bcnt += 2
        if last_sym and bcnt != 0:
            words.append((word, 1)); word = 0; bcnt = 0
    return words


def bits_from_words(words):
    return np.array([(w >> i) & 1 for w in words for i in range(32)])

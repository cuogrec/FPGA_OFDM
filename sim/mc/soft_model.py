"""Bit-exact model of the soft output planned for ofdm_qpsk_demap (docs/ben_soft_design.md 1.2-1.3,
docs/CLAUDE_TASK_SOFT.md phase A).  Reference for tb_qpsk_demap (phase B) and for the MATLAB port
matlab/ofdm_soft_q.m (checked against this file by soft_selftest.py).

Per data subcarrier the RTL already computes (ref_model.demap_model, rtl/ofdm_qpsk_demap.v):
    C   = interpolation of the two pilots, (Z_pilot >>> psh), s16           (unchanged)
    dre = zr*Cr + zi*Ci,  dim = zi*Cr - zr*Ci                     41 bit signed
    hard bits b0 = dre < 0, b1 = dim < 0
Soft value (new):
    lam = sat8(d >>> sh),  sat to [-127, +127],  lam < 0  <=>  hard bit 1
    so the sign bit of lam is exactly the hard bit (d >>> sh keeps the sign, floor).

The shift sh (clamped to 0..47) -- four variants, C is ALWAYS computed with the per-symbol psh
(hard decisions bit-identical to soft_en = 0):
    'sym'  : sh = psh + SS                          design 1.2 as written (psh per symbol)
    'frame': sh = 2*psh_f - psh + SS                design 1.3 "psh_frame": psh_f latched at the
                                                    first data symbol of the frame; the 2*psh_f - psh
                                                    form keeps the scale of lam constant in the frame
                                                    although C still uses the per-symbol psh
    'nrm'  : sh = 2*m - psh + SS - 24               m = msb(max pilot |Z|) of the symbol: lam scaled
                                                    by 1/pmax^2 at every level (= 'sym' when m >= 12)
    'nrmf' : sh = 2*m_f - psh + SS - 24             same, m latched at the first data symbol
Why 'nrm': psh = max(m - 12, 0) normalises only when |pilot Z| >= 2^13.  At the levels seen on the
board (|bb| ~ 10..100 LSB, eq_ctrl sh = 0) m is 6..12, psh = 0, d grows like level^4 and a fixed SS
cannot fit both a strong and a weak frame into 8 bits.

Byte order (design 1.2): byte n of the DMA buffer = lam of channel bit n = 112 s + 2 i + q,
word = {lamQ(f2), lamI(f2), lamQ(f1), lamI(f1)}, 28 words / symbol, 448 / frame, TLAST on the last.
"""
import numpy as np
import ref_model as R          # sim/vivado/py (path set up by rtl_model)

MODES = ('sym', 'frame', 'nrm', 'nrmf')
SAT = 127


def sat8(v, lim=SAT):
    return lim if v > lim else (-lim if v < -lim else v)


def demap_soft(z, ss, mode='sym', lim=SAT):
    """z: list of (word48, tuser, tlast) as from ref_model.cmpy_model (one or more frames).
    Returns dict:
      words : list of (word32, tlast)   soft output words
      lam   : list of np.int8 arrays (1792 per frame, channel-bit order)
      hard  : list of np.uint8 arrays (1792 per frame, = ref_model.demap_model bits)
      info  : per symbol (psh, m, sh)
      nclamp: number of symbols where the formula gave sh < 0 (clamped to 0)
    """
    assert mode in MODES
    Z = [(0, 0)] * 64
    words, lam_fr, hard_fr, info = [], [], [], []
    lam_cur, hard_cur = [], []
    first = True; psh_f = 0; m_f = 0; nclamp = 0
    for w, tu, tl in z:
        Z[tu & 0x3F] = (R.sx(w, 24), R.sx(w >> 24, 24))
        if not tl:
            continue
        last_sym = (tu >> 7) & 1
        pmax = 0
        for fp in R.PILOTS:
            pr, pi = Z[R._f2i(fp)]
            pmax = max(pmax, max(R._absv24(pr), R._absv24(pi)))
        m = R._msb(pmax); psh = m - 12 if m > 12 else 0
        if first:
            psh_f, m_f = psh, m; first = False
        if mode == 'sym':
            sh = psh + ss
        elif mode == 'frame':
            sh = 2 * psh_f - psh + ss
        elif mode == 'nrm':
            sh = 2 * m - psh + ss - 24
        else:
            sh = 2 * m_f - psh + ss - 24
        if sh < 0:
            nclamp += 1; sh = 0
        sh = min(sh, 47)
        info.append((psh, m, sh))
        bytes_ = []
        for f in range(-32, 33):
            if f == 0 or f in R.PILOTS:
                continue
            fa = R._pil_a(f); fb = fa + 8
            wb = min(max(f - fa, 0), 8); wa = 8 - wb
            zar, zai = Z[R._f2i(fa)][0] >> psh, Z[R._f2i(fa)][1] >> psh
            zbr, zbi = Z[R._f2i(fb)][0] >> psh, Z[R._f2i(fb)][1] >> psh
            Cr = R.s16((zar * wa + zbr * wb) >> 3); Ci = R.s16((zai * wa + zbi * wb) >> 3)
            zr, zi = Z[R._f2i(f)]
            dre = zr * Cr + zi * Ci; dim = zi * Cr - zr * Ci
            li, lq = sat8(dre >> sh, lim), sat8(dim >> sh, lim)
            bytes_ += [li, lq]
            hard_cur += [int(dre < 0), int(dim < 0)]
        lam_cur += bytes_
        for k in range(0, 112, 4):                     # 28 words per symbol
            b = bytes_[k:k + 4]
            word = sum((v & 0xFF) << (8 * j) for j, v in enumerate(b))
            words.append((word, int(last_sym and k == 108)))
        if last_sym:
            lam_fr.append(np.array(lam_cur, np.int8)); hard_fr.append(np.array(hard_cur, np.uint8))
            lam_cur, hard_cur = [], []
            first = True
    return dict(words=words, lam=lam_fr, hard=hard_fr, info=info, nclamp=nclamp)


def soft_from_fft(fft_syms, ss, mode='sym', ltf_rep=0, lim=SAT):
    """FFT output symbols (LTF + data, as rtl_model.rot_fft) -> eq_ctrl -> cmpy -> demap_soft"""
    import rtl_model as RM
    _, _, ab = RM.eq(fft_syms, ltf_rep)
    return demap_soft(R.cmpy_model(ab), ss, mode, lim)

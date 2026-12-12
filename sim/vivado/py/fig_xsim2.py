"""Figures + checks of the xsim2 cases (docs/CLAUDE_TASK_XSIM2.md), redrawn from the XSim VCD files.
   usage: python fig_xsim2.py <A|B|C|all> [case1,case2,...]
   Needs numpy + matplotlib (+ scipy for C). Reads build/xsim2/out/<case>/<case>.vcd and the text logs
   written by the test benches; writes fig_thesis/xsim2_*.png and results/xsim2_<part>.txt (PASS/FAIL,
   numbers). Style follows the existing thesis figures (Images/xsim_*.png): serif text, monospace signal
   names, blue = real / I, orange = imaginary / Q, green = handshake, 300 dpi, 15 cm wide.
"""
import json, math, os, re, sys
import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
SV = os.path.normpath(os.path.join(HERE, '..'))
ROOT = os.path.normpath(os.path.join(SV, '..', '..'))
OUT = os.path.join(SV, 'build', 'xsim2', 'out')
VEC = os.path.join(SV, 'build', 'xsim2', 'vec')
FIG = os.path.join(SV, 'fig_thesis')
RES = os.path.join(SV, 'results')
sys.path.insert(0, os.path.join(ROOT, 'sim', 'mc'))

C_RE, C_IM, C_HS, C_MK, C_AUX, C_GR = '#2166c4', '#e0662a', '#2e8b4a', '#c0392b', '#8e44ad', '#7f7f7f'
W_IN = 15 / 2.54
plt.rcParams.update({
    'font.family': 'serif', 'font.serif': ['DejaVu Serif'], 'font.size': 8.5,
    'axes.titlesize': 9, 'axes.titlelocation': 'left', 'axes.labelsize': 8.5, 'legend.fontsize': 7.5,
    'xtick.labelsize': 7.5, 'ytick.labelsize': 7.5, 'axes.spines.top': False, 'axes.spines.right': False,
    'axes.grid': True, 'grid.color': '#dddddd', 'grid.linewidth': 0.6, 'lines.linewidth': 1.0,
    'savefig.dpi': 300, 'figure.dpi': 100, 'legend.frameon': True, 'legend.framealpha': 0.9,
})
MONO = dict(family='DejaVu Sans Mono', size=7.5)


# ============================================================== VCD
def read_vcd(path, want=None):
    """minimal VCD reader -> {short_name: (t_ns array, int value array)}; values are signed when the
    variable is declared signed-looking ('reg'/'wire' widths > 1 are interpreted later by sgn())"""
    ids, width, data = {}, {}, {}
    scale = 1.0
    t = 0
    with open(path) as fh:
        hdr = True
        for ln in fh:
            ln = ln.strip()
            if not ln:
                continue
            if hdr:
                if ln.startswith('$timescale'):
                    m = re.search(r'(\d+)\s*(s|ms|us|ns|ps|fs)', ln + next(fh, ''))
                    if m:
                        scale = int(m.group(1)) * {'s': 1e9, 'ms': 1e6, 'us': 1e3, 'ns': 1, 'ps': 1e-3, 'fs': 1e-6}[m.group(2)]
                elif ln.startswith('$var'):
                    p = ln.split()
                    w, code, name = int(p[2]), p[3], p[4]
                    if want is None or name in want:
                        ids.setdefault(code, []).append(name)
                        width[name] = w
                        data[name] = ([], [])
                elif ln.startswith('$enddefinitions'):
                    hdr = False
                continue
            c = ln[0]
            if c == '#':
                t = int(ln[1:]) * scale
            elif c in 'bB':
                v, code = ln[1:].split()
                if code in ids:
                    v = v.replace('x', '0').replace('X', '0').replace('z', '0').replace('Z', '0')
                    iv = int(v, 2)
                    for nm in ids[code]:
                        data[nm][0].append(t); data[nm][1].append(iv)
            elif c in '01xXzZ':
                code = ln[1:]
                if code in ids:
                    for nm in ids[code]:
                        data[nm][0].append(t); data[nm][1].append(1 if c == '1' else 0)
    out = {}
    for nm, (tt, vv) in data.items():
        out[nm] = (np.array(tt, float), np.array(vv, np.int64), width[nm])
    return out


def sgn(sig):
    t, v, w = sig
    v = v & ((1 << w) - 1)
    return t, np.where(v >> (w - 1), v - (1 << w), v)


def uns(sig):
    return sig[0], sig[1]


def stairs(ax, t, v, t0, t1, **kw):
    """step plot of a VCD signal over [t0, t1] (value holds until the next change)"""
    t = np.asarray(t, float); v = np.asarray(v, float)
    i0 = max(np.searchsorted(t, t0, 'right') - 1, 0)
    i1 = np.searchsorted(t, t1, 'right')
    tt = np.concatenate([[t0], t[i0 + 1:i1], [t1]])
    vv = np.concatenate([[v[i0]], v[i0 + 1:i1], [v[min(i1, len(v)) - 1]]])
    ax.step(tt, vv, where='post', **kw)


def pulses(ax, t, v, t0, t1, y0=0, h=1, color=C_HS, lw=0.8):
    """1-bit strobe signal drawn as vertical ticks at its rising edges"""
    t = np.asarray(t); v = np.asarray(v)
    up = t[(v == 1) & (t >= t0) & (t <= t1)]
    ax.vlines(up, y0, y0 + h, color=color, lw=lw)
    return up


def label_left(ax, txt):
    ax.set_ylabel(txt, rotation=0, ha='right', va='center', fontdict=MONO, labelpad=6)


def save(fig, name):
    os.makedirs(FIG, exist_ok=True)
    p = os.path.join(FIG, name)
    fig.savefig(p, bbox_inches='tight')
    plt.close(fig)
    print('figure', p)
    return p


def loadtxt(path, cols):
    a = np.loadtxt(path, dtype=np.int64, ndmin=2)
    return [a[:, i] for i in range(cols)]


def vfmt(x, nd=2):
    return ('%.*f' % (nd, x)).replace('.', ',')


class Report:
    def __init__(self, part):
        self.part, self.lines, self.res = part, [], {}

    def add(self, s):
        print(s); self.lines.append(s)

    def check(self, name, ok, detail):
        self.add('%-4s %s: %s' % ('PASS' if ok else 'FAIL', name, detail))
        self.res.setdefault('checks', []).append(dict(name=name, ok=bool(ok), detail=detail))

    def write(self):
        os.makedirs(RES, exist_ok=True)
        with open(os.path.join(RES, 'xsim2_%s.txt' % self.part), 'w', encoding='utf-8') as fh:
            fh.write('\n'.join(self.lines) + '\n')
        with open(os.path.join(RES, 'xsim2_%s.json' % self.part), 'w', encoding='utf-8') as fh:
            json.dump(self.res, fh, indent=1, default=float)


# ============================================================== part A: DDC
FS, FSB, DEC = 96000.0, 8000.0, 12


def fir_coeffs_ip():
    import rtl_model as RM
    return RM.Q_FIR.astype(float)          # round(h * 2^18), identical to fir_dec.mif (asserted in rtl_model)


def fir_resp(q, f, fs=FS):
    n = np.arange(len(q))
    return np.array([np.sum(q * np.exp(-2j * np.pi * ff / fs * n)) for ff in np.atleast_1d(f)]) / 2 ** 19


def ls_tones(x, n, freqs, fs):
    """least-squares complex amplitudes of the given complex exponentials (+ DC) in x[n]"""
    A = np.stack([np.exp(2j * np.pi * f / fs * n) for f in freqs] + [np.ones(len(n))], 1)
    c, *_ = np.linalg.lstsq(A, x, rcond=None)
    return c[:-1], x - A @ c


def ddc_case(case):
    od = os.path.join(OUT, case)
    meta = json.load(open(os.path.join(VEC, case, 'meta.json')))
    args = dict(l.split(None, 1) for l in open(os.path.join(od, 'tb_args.txt')).read().splitlines() if l.strip())
    sp = int(args['sp'])
    i_idx, i_cyc, i_x = loadtxt(os.path.join(od, 'in_log.txt'), 3)
    m_idx, m_cyc, m_re, m_im = loadtxt(os.path.join(od, 'mix_log.txt'), 4)
    b_idx, b_cyc, b_re, b_im = loadtxt(os.path.join(od, 'bb_log.txt'), 4)
    adc = np.load(os.path.join(VEC, case, 'adc24.npy'))
    vcd = read_vcd(os.path.join(od, case + '.vcd'))
    mk = {}
    for l in open(os.path.join(od, 'markers.txt')):
        m = re.match(r'(\d+)\s+\{?([^}]*)\}?', l.strip())
        if m:
            mk[m.group(2)] = int(m.group(1))
    return dict(case=case, meta=meta, sp=sp, i_cyc=i_cyc, i_x=i_x, m_cyc=m_cyc, m=m_re + 1j * m_im,
                b_cyc=b_cyc, b=b_re + 1j * b_im, b_re=b_re, b_im=b_im, adc=adc, vcd=vcd, mk=mk)


def part_A(cases):
    import rtl_model as RM
    rep = Report('A')
    q = fir_coeffs_ip()
    G0 = np.sum(q) / 2 ** 19
    rep.add('xsim2 A -- DDC with the real IP (dds_lo, mix, fir_dec, bb_split), configuration from tcl/ofdm33_rx_bd.tcl')
    rep.add('FIR: %d taps (symmetric), DC gain sum(q)/2^19 = %.4f, group delay (N-1)/2 = %.1f input samples' %
            (len(q), G0, (len(q) - 1) / 2))
    D = {c: ddc_case(c) for c in cases}
    R = rep.res
    ff = np.arange(0, 48001, 10.0)
    Hd = 20 * np.log10(np.abs(fir_resp(q, ff)) / G0)
    R['fir'] = dict(taps=len(q), gain_dc=G0, ripple_0_2k_db=float(Hd[ff <= 2000].min()),
                    f_3db=float(ff[np.argmax(Hd < -3)]), f_60db=float(ff[np.argmax(Hd < -60)]),
                    stop_max_db_above_6k=float(Hd[ff >= 6000].max()))
    rep.add('FIR response (IP coefficients): passband 0-2 kHz within %.3f dB, -3 dB at %.0f Hz, -60 dB from %.0f Hz, '
            'stopband (>= 6 kHz) max %.1f dB' % (R['fir']['ripple_0_2k_db'], R['fir']['f_3db'], R['fir']['f_60db'],
                                                  R['fir']['stop_max_db_above_6k']))
    for c, d in D.items():
        # ---- bit-exact against the IP-faithful fixed-point model (sim/mc/rtl_model.ddc_ip)
        fr, fi = RM.ddc_ip(d['adc'])
        n = min(len(fr), len(d['b']))
        nmis = int(np.sum((fr[:n] != d['b_re'][:n]) | (fi[:n] != d['b_im'][:n])))
        rep.check('%s bit-exact vs rtl_model.ddc_ip' % c, nmis == 0 and n == len(d['b']),
                  '%d/%d output samples differ' % (nmis, n))
        # ---- decimation: output m produced after input 12m+11 (clock of acceptance)
        kin = 12 * np.arange(len(d['b'])) + 11
        okk = kin < len(d['i_cyc'])
        lat = d['b_cyc'][okk] - d['i_cyc'][kin[okk]]
        db = np.diff(d['b_cyc'])
        R[c] = dict(n_in=int(len(d['i_cyc'])), n_out=int(len(d['b'])), mismatches=nmis,
                    lat_clk_min=int(lat.min()), lat_clk_max=int(lat.max()),
                    out_period_clk=float(np.median(db)), sp=d['sp'])
        rep.add('%s: %d inputs -> %d outputs (ratio %.3f); output every %.0f clocks = 12 x sp %d; '
                'latency input 12m+11 -> output m: %d..%d clocks' %
                (c, len(d['i_cyc']), len(d['b']), len(d['i_cyc']) / len(d['b']), np.median(db), d['sp'],
                 lat.min(), lat.max()))
    if 'A1_tone' in D:
        d = D['A1_tone']; lead = d['meta']['lead']; A16 = (d['meta']['amp24'] / 256.0)
        fin = d['meta']['f_in']; fexp = fin - 33000.0
        m0 = int(math.ceil((lead + 71 - 11) / 12.0))                 # first settled output
        mm = np.arange(m0, len(d['b']))
        y = d['b'][m0:].astype(complex)
        # frequency: slope of the unwrapped phase
        ph = np.unwrap(np.angle(y))
        slope = np.polyfit(mm, ph, 1)[0]
        f_meas = slope * FSB / (2 * np.pi)
        # amplitudes of the 250 Hz component and of the residual image (-66.25 kHz aliased to -2.25 kHz)
        f_img = (-(fin + 33000.0) + 4 * FSB)                         # -66250 + 64000 = -2250 Hz
        (a250, aimg), res = ls_tones(y, mm, [fexp, f_img], FSB)
        # mixer output (96 kHz): wanted 250 Hz and image -66.25 kHz, both ~A/8
        nmix = np.arange(lead + 100, len(d['m']))
        (b250, bimg), _ = ls_tones(d['m'][nmix].astype(complex), nmix, [fexp, -(fin + 33000.0)], FS)
        mixer_ideal = A16 * 32766 / 2 ** 17 / 2                    # real sine * e^{-jwt}: A/2 per component, cmpy x/4
        Hf = fir_resp(q, [0.0, fexp, -(fin + 33000.0), 2000, 4000])
        G_meas = abs(a250) / abs(b250)
        img_in_db = 20 * np.log10(abs(bimg) / abs(b250))
        img_out_db = 20 * np.log10(max(abs(aimg), 1e-9) / abs(a250))
        # group delay: phase of y[m] vs phase of the 250 Hz mixer component at input index 12m+11
        exp_ph = np.angle(b250 * np.exp(2j * np.pi * fexp / FS * (12 * mm + 11)))
        dph = np.angle(np.exp(1j * (np.angle(y) - exp_ph)))
        dph_mean = np.angle(np.mean(np.exp(1j * dph)))
        tau = -dph_mean / (2 * np.pi * fexp / FS)               # linear phase: H = |H| e^{-j 2 pi f tau / fs}
        snr_out = 10 * np.log10(np.mean(np.abs(y) ** 2) / np.mean(np.abs(res) ** 2))
        R['A1_tone'].update(f_meas=f_meas, f_exp=fexp, gain_fir_meas=G_meas, gain_fir_250_theory=abs(Hf[1]),
                            gain_dc=G0, tau_samples=float(tau), amp_out=float(abs(a250)), amp_mixer=float(abs(b250)),
                            amp_mixer_ideal=mixer_ideal, image_mixer_db=float(img_in_db), image_out_db=float(img_out_db),
                            fir_att_image_db=float(20 * np.log10(abs(Hf[2]) / abs(Hf[1]))),
                            fir_2k_db=float(20 * np.log10(abs(Hf[3]) / G0)), fir_4k_db=float(20 * np.log10(abs(Hf[4]) / G0)),
                            snr_out_db=float(snr_out), first_settled=m0)
        rep.add('A1: f_out %.3f Hz (expected %.1f), |y| %.1f LSB, mixer 250 Hz component %.1f (ideal A/8 = %.1f)' %
                (f_meas, fexp, abs(a250), abs(b250), mixer_ideal))
        rep.add('A1: FIR gain at 250 Hz measured %.4f (theory |H(250)| %.4f, DC %.4f); group delay %.2f input samples' %
                (G_meas, abs(Hf[1]), G0, tau))
        rep.add('A1: image -66.25 kHz at the mixer %.1f dB re 250 Hz -> after FIR+decimation (alias -2.25 kHz) %.1f dB '
                '(FIR |H(-66.25k)/H(250)| = %.1f dB); output SNR (residual) %.1f dB' %
                (img_in_db, img_out_db, 20 * np.log10(abs(Hf[2]) / abs(Hf[1])), snr_out))
        rep.check('A1 output frequency', abs(f_meas - fexp) < 1.0, '%.3f Hz vs %.1f Hz (|err| < 1 Hz)' % (f_meas, fexp))
        rep.check('A1 FIR gain', abs(G_meas / abs(Hf[1]) - 1) < 0.02, '%.4f vs |H(250 Hz)| %.4f (DC 0.502)' % (G_meas, abs(Hf[1])))
        rep.check('A1 group delay', abs(tau - 35.5) < 0.5, '%.2f samples vs 35.5' % tau)
        rep.check('A1 image suppression', img_out_db < -60, '%.1f dB' % img_out_db)
        fig_A_tone(d, R['A1_tone'], lat=R['A1_tone'])
    fig_A_spectrum(D, q, R)
    if 'A2_ofdm' in D:
        fig_A_ofdm(D['A2_ofdm'])
    rep.write()


def t2idx(d, t_ns):
    """simulation time (ns) -> ADC sample index (inputs are sp clocks apart; marker 'tin hieu vao' = lead)"""
    return d['meta']['lead'] + (np.asarray(t_ns, float) - d['mk']['tin hieu vao']) / (10.0 * d['sp'])


def fig_A_tone(d, r, lat):
    V = d['vcd']; lead = d['meta']['lead']
    fig = plt.figure(figsize=(W_IN, 8.0))
    sfa, sfb = fig.subfigures(2, 1, height_ratios=[1, 1.15], hspace=0.04)
    ga = sfa.add_gridspec(3, 1, height_ratios=[1, 1, 1.1], hspace=0.28)
    gb = sfb.add_gridspec(4, 1, height_ratios=[1, 1, 1.1, 0.45], hspace=0.28)
    # ---------- (a) overview, real time (ms) ----------
    t0, t1 = 0.0, 6.0                                        # ms after the start of the tone
    sel = lambda tn: (t2idx(d, tn) - lead) / FS * 1e3
    axs = [sfa.add_subplot(ga[i]) for i in range(3)]
    tx, vx = sgn(V['x_in']); ax = axs[0]
    stairs(ax, sel(tx), vx / 1e3, t0 - 0.3, t1, color=C_RE, lw=0.5)
    label_left(ax, 'x_in\n(×10³)')
    ax.set_title('(a) Toàn cảnh: sin 33,25 kHz, −6 dBFS → trộn DDS −33 kHz → FIR ↓12 (8 kHz)')
    tm, vm = sgn(V['mix_re']); tq, vq = sgn(V['mix_im']); ax = axs[1]
    stairs(ax, sel(tm), vm / 1e3, t0 - 0.3, t1, color=C_RE, lw=0.4)
    stairs(ax, sel(tq), vq / 1e3, t0 - 0.3, t1, color=C_IM, lw=0.4, alpha=0.8)
    label_left(ax, 'mix I/Q\n(×10³)')
    ax.text(0.99, 0.95, '250 Hz + ảnh −66,25 kHz', transform=ax.transAxes, ha='right', va='top', fontsize=7.5,
            bbox=dict(fc='white', ec='none', alpha=0.85))
    tb, vb = sgn(V['bb_re_h']); tb2, vb2 = sgn(V['bb_im_h']); ax = axs[2]
    stairs(ax, sel(tb), vb, t0 - 0.3, t1, color=C_RE, lw=1.0, label='I')
    stairs(ax, sel(tb2), vb2, t0 - 0.3, t1, color=C_IM, lw=1.0, label='Q')
    label_left(ax, 'bb I/Q')
    ax.legend(loc='lower left', ncol=2)
    ax.text(0.99, 0.95, 'phức quay %s Hz, |y| = %s LSB' % (vfmt(r['f_meas'], 2), vfmt(r['amp_out'], 0)),
            transform=ax.transAxes, ha='right', va='top', fontsize=7.5, bbox=dict(fc='white', ec='none', alpha=0.85))
    for ax in axs:
        ax.set_xlim(t0 - 0.3, t1)
        ax.axvline(0, color=C_MK, ls='--', lw=0.7)
    for ax in axs[:2]:
        ax.tick_params(labelbottom=False)
    axs[2].set_xlabel('thời gian thực từ mẫu tín hiệu đầu (ms)')
    # ---------- (b) zoom on the start: ADC sample index ----------
    i0, i1 = lead - 14, lead + 110
    bxs = [sfb.add_subplot(gb[i]) for i in range(4)]
    ax = bxs[0]
    stairs(ax, t2idx(d, tx), vx / 1e3, i0, i1, color=C_RE, lw=0.8)
    label_left(ax, 'x_in\n(×10³)')
    ax.set_title('(b) Phóng to lúc tín hiệu bắt đầu (trục: chỉ số mẫu ADC 96 kHz)')
    ax = bxs[1]
    stairs(ax, t2idx(d, tm), vm / 1e3, i0, i1, color=C_RE, lw=0.8)
    stairs(ax, t2idx(d, tq), vq / 1e3, i0, i1, color=C_IM, lw=0.8)
    label_left(ax, 'mix I/Q\n(×10³)')
    ax = bxs[2]
    stairs(ax, t2idx(d, tb), vb, i0, i1, color=C_RE, lw=1.0)
    stairs(ax, t2idx(d, tb2), vb2, i0, i1, color=C_IM, lw=1.0)
    label_left(ax, 'bb I/Q\n(giữ mẫu)')
    ax = bxs[3]
    tv, vv = uns(V['bb_tvalid'])
    up = pulses(ax, t2idx(d, tv), vv, i0, i1)
    ax.set_ylim(-0.1, 1.3); ax.set_yticks([]); ax.grid(False)
    label_left(ax, 'bb_tvalid')
    m_set = r['first_settled']
    for ax in bxs:
        ax.set_xlim(i0, i1)
        ax.axvline(lead, color=C_MK, ls='--', lw=0.7)
        ax.axvline(12 * m_set + 11, color=C_AUX, ls=':', lw=0.9)
    for ax in bxs[:3]:
        ax.tick_params(labelbottom=False)
    bxs[2].text(lead + 1, bxs[2].get_ylim()[1] * 0.92, 'mẫu tín hiệu đầu n = %d' % lead, fontsize=7, color=C_MK,
                ha='left', va='top', bbox=dict(fc='white', ec='none', alpha=0.9))
    bxs[2].text(12 * m_set + 9, bxs[2].get_ylim()[0] + 0.06 * np.ptp(bxs[2].get_ylim()),
                'ổn định: cửa sổ 72 hệ số nằm trọn\ntrong tín hiệu (mẫu ra m = %d, sau mẫu vào %d)' % (m_set, 12 * m_set + 11),
                fontsize=7, color=C_AUX, va='bottom', ha='right', bbox=dict(fc='white', ec='none', alpha=0.9))
    if len(up) > 2:
        a, b = up[2], up[3]
        bxs[3].annotate('', xy=(b, 1.15), xytext=(a, 1.15), arrowprops=dict(arrowstyle='<->', color=C_HS, lw=0.8))
        bxs[3].text((a + b) / 2, 1.2, '12 mẫu vào', ha='center', va='bottom', fontsize=7, color=C_HS)
    lt = ('%d' % lat['lat_clk_min']) if lat['lat_clk_min'] == lat['lat_clk_max'] else '%d–%d' % (lat['lat_clk_min'], lat['lat_clk_max'])
    bxs[3].set_xlabel('chỉ số mẫu ADC (96 kHz); mẫu ra m xuất sau mẫu vào 12m + 11, trễ %s chu kỳ 100 MHz' % lt)
    sfa.align_ylabels(axs); sfb.align_ylabels(bxs)
    save(fig, 'xsim2_ddc_tone.png')


def spec_db(x, fs, nfft=None, ref=None, two_sided=True):
    x = np.asarray(x, complex)
    n = len(x); w = np.blackman(n)
    X = np.fft.fftshift(np.fft.fft(x * w, nfft or n)) / np.sum(w)
    f = np.fft.fftshift(np.fft.fftfreq(nfft or n, 1 / fs))
    P = 20 * np.log10(np.abs(X) + 1e-12)
    if ref is not None:
        P = P - ref
    return f, P


def fig_A_spectrum(D, q, R):
    have1, have2 = 'A1_tone' in D, 'A2_ofdm' in D
    nrow = int(have1) + int(have2)
    fig, axs = plt.subplots(nrow, 2, figsize=(W_IN, 2.5 * nrow + 0.3), squeeze=False,
                            gridspec_kw=dict(width_ratios=[1.5, 1], hspace=0.6, wspace=0.34))
    row = 0
    ff = np.linspace(-48000, 48000, 1921)
    Hdb = 20 * np.log10(np.abs(fir_resp(q, ff)) / (np.sum(q) / 2 ** 19) + 1e-9)
    if have1:
        d = D['A1_tone']; lead = d['meta']['lead']
        m = d['m'][lead + 100:].astype(complex); y = d['b'][R['A1_tone']['first_settled']:].astype(complex)
        x = d['i_x'][lead + 100:].astype(float)
        fx, Px = spec_db(x, FS); f1, P1 = spec_db(m, FS); f2, P2 = spec_db(y, FSB, nfft=4096)
        ref = P1.max()
        ax = axs[row, 0]
        ax.plot(fx / 1e3, Px - Px.max() - 6.02, color=C_GR, lw=0.6, label='x_in (thực, trước trộn)')
        ax.plot(f1 / 1e3, P1 - ref, color=C_RE, lw=0.7, label='mix I+jQ (sau trộn)')
        ax.plot(ff / 1e3, Hdb, color=C_IM, lw=0.9, ls='--', label='|H| FIR (hệ số IP)')
        ax.set_xlim(-48, 48); ax.set_ylim(-130, 8)
        ax.set_xlabel('tần số (kHz), fs = 96 kHz'); ax.set_ylabel('dB')
        ax.annotate('250 Hz', xy=(0.25, 0), xytext=(8, 2), fontsize=7, arrowprops=dict(arrowstyle='->', lw=0.6))
        ax.annotate('ảnh −66,25 kHz\n(gập về +29,75 kHz)', xy=(29.75, 0), xytext=(14, -40), fontsize=7,
                    arrowprops=dict(arrowstyle='->', lw=0.6))
        ax.legend(loc='upper left', fontsize=6, borderpad=0.3, handlelength=1.5)
        ax.set_title('(a) A1 trước DDC: phổ 96 kHz')
        ax = axs[row, 1]
        ax.plot(f2, P2 - ref, color=C_RE, lw=0.8)
        ax.set_xlim(-4000, 4000); ax.set_ylim(-130, 8)
        ax.set_xlabel('tần số (Hz), fs = 8 kHz'); ax.set_ylabel('dB')
        fimg = -2250
        kk = np.abs(f2 - fimg) < 60
        pimg = (P2[kk] - ref).max()
        ax.annotate('250 Hz (−6 dB)', xy=(250, P2.max() - ref), xytext=(800, -14), fontsize=6.5,
                    arrowprops=dict(arrowstyle='->', lw=0.6))
        ax.annotate('ảnh dư −2,25 kHz:\n%s dB so với 250 Hz' % vfmt(R['A1_tone']['image_out_db'], 1).replace('-', '−'),
                    xy=(fimg, pimg), xytext=(-3900, -40), fontsize=6.5, arrowprops=dict(arrowstyle='->', lw=0.6))
        ax.set_title('(b) A1 sau DDC: phổ 8 kHz')
        row += 1
    if have2:
        d = D['A2_ofdm']; lead = d['meta']['lead']
        x = d['i_x'][lead:].astype(float)
        y = d['b'][lead // 12 + 6:].astype(complex)
        m = d['m'][lead:].astype(complex)
        fx, Px = spec_db(x, FS); f1, P1 = spec_db(m, FS); f2, P2 = spec_db(y, FSB, nfft=4096)
        ax = axs[row, 0]
        ax.plot(fx / 1e3, Px - Px.max(), color=C_GR, lw=0.6, label='x_in (thực)')
        ax.plot(f1 / 1e3, P1 - P1.max(), color=C_RE, lw=0.6, label='mix I+jQ')
        ax.plot(ff / 1e3, Hdb, color=C_IM, lw=0.9, ls='--', label='|H| FIR')
        ax.axvspan(31, 35, color=C_HS, alpha=0.12)
        ax.text(33, 4, '31–35 kHz', ha='center', fontsize=7, color=C_HS)
        ax.set_xlim(-48, 48); ax.set_ylim(-110, 12)
        ax.set_xlabel('tần số (kHz), fs = 96 kHz'); ax.set_ylabel('dB')
        ax.legend(loc='lower left', fontsize=6, borderpad=0.3, handlelength=1.5)
        ax.set_title('(%s) A2 khung OFDM trước DDC' % 'abcd'[2 * row])
        ax = axs[row, 1]
        ax.plot(f2, P2 - P2.max(), color=C_RE, lw=0.7)
        ax.axvspan(-2000, 2000, color=C_HS, alpha=0.12)
        ax.set_xlim(-4000, 4000); ax.set_ylim(-110, 12)
        ax.set_xlabel('tần số (Hz), fs = 8 kHz'); ax.set_ylabel('dB')
        ax.set_title('(%s) A2 sau DDC: băng gốc ±2 kHz' % 'abcd'[2 * row + 1])
    save(fig, 'xsim2_ddc_spectrum.png')


def fig_A_ofdm(d):
    V = d['vcd']; lead = d['meta']['lead']
    fig, axs = plt.subplots(3, 1, figsize=(W_IN, 4.4), sharex=True, gridspec_kw=dict(hspace=0.25, height_ratios=[1, 1, 1.2]))
    ms = lambda tn: (t2idx(d, tn) - lead) / FS * 1e3
    tx, vx = sgn(V['x_in']); tm, vm = sgn(V['mix_re']); tb, vb = sgn(V['bb_re_h']); tb2, vb2 = sgn(V['bb_im_h'])
    t0, t1 = -lead / FS * 1e3, (d['meta']['n'] - lead) / FS * 1e3
    stairs(axs[0], ms(tx), vx / 1e3, t0, t1, color=C_RE, lw=0.3); label_left(axs[0], 'x_in\n(×10³)')
    stairs(axs[1], ms(tm), vm / 1e3, t0, t1, color=C_RE, lw=0.3); label_left(axs[1], 'mix I\n(×10³)')
    stairs(axs[2], ms(tb), vb, t0, t1, color=C_RE, lw=0.7, label='I')
    stairs(axs[2], ms(tb2), vb2, t0, t1, color=C_IM, lw=0.7, label='Q'); label_left(axs[2], 'bb I/Q')
    axs[2].legend(loc='lower left', ncol=2, fontsize=6.5)
    axs[0].set_title('Khung OFDM (băng 31–35 kHz, AWGN 30 dB) qua DDC thật: từ 96 kHz xuống băng gốc 8 kHz')
    sym = 160 / FSB * 1e3
    for ax in axs:
        ax.set_xlim(t0, t1)
        ax.axvline(0, color=C_MK, ls='--', lw=0.7)
    for k, lb in [(0, 'SC'), (1, 'LTF'), (2, 'D1'), (3, 'D2'), (4, 'D3'), (5, 'D4'), (6, 'D5'), (7, 'D6')]:
        if (k + 0.5) * sym > t1:
            break
        axs[2].axvline(k * sym, color=C_GR, lw=0.4, ls=':')
        axs[2].text((k + 0.5) * sym, axs[2].get_ylim()[1] * 0.92, lb, ha='center', fontsize=6.5, color='#555555')
    axs[2].set_xlabel('thời gian thực từ đầu preamble (ms); mỗi ký hiệu 160 mẫu băng gốc = 20 ms')
    fig.align_ylabels()
    save(fig, 'xsim2_ddc_ofdm.png')


# ============================================================== part B: CORDIC
CFO_LSB = FSB / (2 * 64) / 8192.0          # Hz per LSB of cfo_phase (2^13 = pi, L = 64)


def read_mk(od):
    mk = {}
    for l in open(os.path.join(od, 'markers.txt'), encoding='utf-8', errors='replace'):
        m = re.match(r'(\d+)\s+\{?([^}]*)\}?', l.strip())
        if m:
            mk[m.group(2)] = int(m.group(1))
    return mk


def part_B(cases):
    rep = Report('B')
    rep.add('xsim2 B -- CORDIC IP: cfo_atan (translate) and cfo_rot (rotate), configuration from tcl/ofdm33_rx_bd.tcl')
    if 'B1_atan' in cases:
        b_atan(rep)
    rots = [c for c in cases if c.startswith('B2_')]
    if rots:
        b_rot(rep, rots)
    syn = [c for c in cases if c.startswith('B3_')]
    if syn:
        b_sync(rep, syn)
    rep.write()


# ---------------------------------------------------------------- B1 translate
def b_atan(rep):
    import ref_model as RF
    od = os.path.join(OUT, 'B1_atan')
    meta = json.load(open(os.path.join(VEC, 'B1_atan', 'meta.json')))
    idx, ci, co, x, y, mag, ph = loadtxt(os.path.join(od, 'atan_log.txt'), 7)
    ideal = np.arctan2(y, x) / np.pi * 8192.0
    err = ph - ideal
    err = (err + 8192) % 16384 - 8192                     # +pi and -pi are the same angle
    mdl = np.array([RF.cordic_atan(int(a), int(b)) for a, b in zip(x, y)])
    dm = (ph - mdl + 8192) % 16384 - 8192
    lat = co - ci
    r = np.hypot(x, y); gain = mag / r
    amps = meta['amps']; A = np.array(meta['amp'])
    rep.add('')
    rep.add('B1 cfo_atan: %d vectors = 16 angles k*22.5 deg x amplitudes %s (input fix16_14, x/y in [15:0]/[31:16])'
            % (len(x), amps))
    rep.add('  latency %d..%d clocks (s_axis handshake -> m_axis_dout_tvalid), Word_Serial' % (lat.min(), lat.max()))
    rep.add('  phase error vs atan2 (LSB, 2^13 = pi; 1 LSB = %.4f deg):' % (180 / 8192))
    tab = []
    for a in amps:
        s = A == a
        e = err[s]
        tab.append(dict(amp=a, err_max=float(np.max(np.abs(e))), err_rms=float(np.sqrt(np.mean(e ** 2))),
                        err_mean=float(np.mean(e)), gain=float(np.mean(gain[s])), gain_sd=float(np.std(gain[s]))))
        rep.add('    A = %5d: max |e| %.2f LSB (%.4f deg), rms %.2f, mean %+.2f LSB; |out|/|in| = %.4f (sd %.4f)'
                % (a, tab[-1]['err_max'], tab[-1]['err_max'] * 180 / 8192, tab[-1]['err_rms'], tab[-1]['err_mean'],
                   tab[-1]['gain'], tab[-1]['gain_sd']))
    rep.add('  difference to the behavioural model int(atan2/pi*8192) (ref_model.cordic_atan): max %d LSB' % np.max(np.abs(dm)))
    g = float(np.mean(gain[A >= 1024]))
    rep.add('  magnitude word / |input| (A >= 1024) = %.4f = 1.6468 / %.4f (1.6468/sqrt(2) = %.4f); the expected'
            % (g, 1.6468 / g, 1.6468 / np.sqrt(2)))
    q = gain[A >= 1024]
    rep.add('  per vector (A >= 1024): min %.4f max %.4f -> constant; tb |v| = hypot of the x, y words sent to the IP'
            % (q.min(), q.max()))
    rep.add('  PG105 (Rectangular to Polar Translation, Example 2): X_OUT = Zi * Mag(X_IN, Y_IN) in the input format')
    rep.add('  (1QN, 2 integer bits), so 1.647 is expected; the measured constant 1.647/sqrt(2) is not explained by')
    rep.add('  PG105 (hypothesis, not verified: internal 1/sqrt(2) prescale so that sqrt(2)*Zi = 2.33 fits the range).')
    rep.add('  ofdm_sync_sc only uses the phase field [31:16], so the magnitude scaling has no effect on the link.')
    rep.check('B1 angle error <= 2 LSB', np.max(np.abs(err)) <= 2, 'max |e| = %.2f LSB (%.4f deg) over %d vectors'
              % (np.max(np.abs(err)), np.max(np.abs(err)) * 180 / 8192, len(err)))
    rep.res['B1'] = dict(table=tab, lat_min=int(lat.min()), lat_max=int(lat.max()), gain=g,
                         model_maxdiff=int(np.max(np.abs(dm))))
    fig_B_atan(od, meta, x, y, ph, err, A, amps, lat)


def fig_B_atan(od, meta, x, y, ph, err, A, amps, lat):
    V = read_vcd(os.path.join(od, 'B1_atan.vcd'))
    mk = read_mk(od)
    fig = plt.figure(figsize=(W_IN, 6.6))
    sfa, sfb = fig.subfigures(2, 1, height_ratios=[1, 1.0], hspace=0.05)
    ga = sfa.add_gridspec(5, 1, height_ratios=[0.5, 1, 0.5, 1, 0.6], hspace=0.25)
    t0 = mk['vao dau'] - 100; t1 = t0 + 1300
    us = lambda t: (np.asarray(t, float) - mk['vao dau']) / 1e3
    axs = [sfa.add_subplot(ga[i]) for i in range(5)]
    tv, vv = uns(V['at_v'])[:2]; ax = axs[0]
    stairs(ax, us(tv), vv, us(t0), us(t1), color=C_HS); ax.set_ylim(-0.2, 1.3); ax.set_yticks([])
    label_left(ax, 's_tvalid')
    ax.set_title('(a) Trễ cfo_atan (XSim, IP thật): vectơ vào → pha ra, Word_Serial')
    ax = axs[1]
    tx, vx = sgn(V['at_x']); ty, vy = sgn(V['at_y'])
    stairs(ax, us(tx), vx, us(t0), us(t1), color=C_RE, label='x')
    stairs(ax, us(ty), vy, us(t0), us(t1), color=C_IM, label='y')
    label_left(ax, 'x, y'); ax.legend(loc='upper right', ncol=2)
    to, vo = uns(V['at_ov'])[:2]; ax = axs[2]
    stairs(ax, us(to), vo, us(t0), us(t1), color=C_HS); ax.set_ylim(-0.2, 1.3); ax.set_yticks([])
    label_left(ax, 'm_tvalid')
    ax = axs[3]; tp, vp = sgn(V['at_phase_h'])
    stairs(ax, us(tp), vp, us(t0), us(t1), color=C_AUX)
    label_left(ax, 'at_phase\n(2¹³ = π)')
    ax = axs[4]; tl, vl = uns(V['lat'])[:2]
    stairs(ax, us(tl), vl, us(t0), us(t1), color=C_GR)
    label_left(ax, 'lat\n(clk)')
    for a in axs:
        a.set_xlim(us(t0), us(t1))
        a.axvline(us(mk['vao dau']), color=C_MK, lw=0.6, ls='--')
        a.axvline(us(mk['ra dau']), color=C_MK, lw=0.6, ls='--')
        if a is not axs[-1]:
            a.tick_params(labelbottom=False)
    axs[0].annotate('', xy=(us(mk['ra dau']), 0.5), xytext=(us(mk['vao dau']), 0.5),
                    arrowprops=dict(arrowstyle='<->', color=C_MK, lw=0.8))
    axs[0].text(us(mk['ra dau']) + 0.01, 0.5, ' %d clk = %d ns' % (lat[0], lat[0] * 10),
                ha='left', va='center', fontsize=7, color=C_MK, bbox=dict(fc='white', ec='none', pad=0.5))
    axs[-1].set_xlabel('thời gian từ vectơ đầu tiên (µs), xung nhịp 100 MHz')
    sfa.align_ylabels(axs)
    # (b) error per angle
    gb = sfb.add_gridspec(1, 2, width_ratios=[1.0, 1.6], wspace=0.3)
    ax = sfb.add_subplot(gb[0])
    cols = ['#1b4f9c', '#2e8b4a', '#e0662a', '#8e44ad']
    for a, c in zip(amps, cols):
        s = A == a
        ax.plot(np.array(x)[s], np.array(y)[s], 'o', ms=3, color=c, label='A = %d' % a)
    ax.set_aspect('equal'); ax.set_xlabel('x (2¹⁴ = 1)'); ax.set_ylabel('y')
    ax.set_title('(b) 64 vectơ vào')
    ax = sfb.add_subplot(gb[1])
    deg = np.degrees(np.arctan2(y, x)) % 360
    for k, (a, c) in enumerate(zip(amps, cols)):
        s = A == a
        o = np.argsort(deg[s])
        ax.plot(deg[s][o] + (k - 1.5) * 2.0, err[s][o], 'o-', ms=3, lw=0.7, color=c, label='A = %d' % a)
    ax.axhspan(-2, 2, color='#e8f3ea', zorder=0)
    ax.axhline(0, color=C_GR, lw=0.6)
    ax.set_xticks(np.arange(0, 360, 45)); ax.set_xlim(-10, 350)
    ax.set_ylim(-3, 3.9); ax.set_yticks(np.arange(-3, 4))
    ax.set_xlabel('góc vào (độ)'); ax.set_ylabel('sai số pha (LSB, 1 LSB = 0,022°)')
    ax.set_title('(c) Sai số pha so với atan2 (vùng xanh: ±2 LSB)')
    ax.legend(loc='upper right', ncol=4, fontsize=6)
    save(fig, 'xsim2_cordic_atan.png')


# ---------------------------------------------------------------- B2 rotate
def b_rot(rep, cases):
    D = {}
    for c in cases:
        od = os.path.join(OUT, c)
        meta = json.load(open(os.path.join(VEC, c, 'meta.json')))
        idx, ci, co, re_, im_, ph, ro, io = loadtxt(os.path.join(od, 'rot_log.txt'), 8)
        zin = re_ + 1j * im_; zout = ro + 1j * io
        n = np.arange(len(zin)); fs = FSB
        a_in = np.unwrap(np.angle(zin)); a_out = np.unwrap(np.angle(zout))
        sl_in = np.polyfit(n, a_in, 1)[0] * fs / (2 * np.pi)
        sl_out = np.polyfit(n, a_out, 1)[0] * fs / (2 * np.pi)
        resid = a_out - meta['ph0']
        # expected output with the exact (quantised) phase input, float rotation
        th = ph / 8192.0 * np.pi
        zexp = zin * np.exp(1j * th)
        e = zout - zexp
        ratio = np.abs(zout) / np.abs(zin)
        lat = co - ci
        d = dict(case=c, meta=meta, n=n, zin=zin, zout=zout, ph=ph, a_in=a_in, a_out=a_out, sl_in=sl_in,
                 sl_out=sl_out, resid=resid, ratio=ratio, lat=lat, err=e, od=od)
        D[c] = d
        rep.add('')
        rep.add('B2 %s: cfo_rot, %s' % (c, meta['desc']))
        rep.add('  latency %d..%d clocks, one sample every %d clocks (gap 0)' %
                (lat.min(), lat.max(), int(np.median(np.diff(ci)))))
        rep.add('  CFO from the phase slope: input %+.3f Hz -> output %+.4f Hz' % (sl_in, sl_out))
        rep.add('  residual phase (output - phi0): rms %.5f rad (%.3f deg), max |.| %.5f rad (%.3f deg)'
                % (np.sqrt(np.mean(resid ** 2)), np.degrees(np.sqrt(np.mean(resid ** 2))),
                   np.max(np.abs(resid)), np.degrees(np.max(np.abs(resid)))))
        rep.add('  |out|/|in| mean %.5f, min %.5f, max %.5f (Embedded_Multiplier scale compensation)'
                % (ratio.mean(), ratio.min(), ratio.max()))
        rep.add('  difference to the float rotation by the same phase input: rms %.2f LSB, max %.2f LSB'
                % (np.sqrt(np.mean(np.abs(e) ** 2)), np.max(np.abs(e))))
        rep.check('B2 %s residual CFO' % c, abs(sl_out) < 0.05 and np.sqrt(np.mean(resid ** 2)) < 0.01,
                  'output CFO %+.4f Hz (input %+.2f Hz), residual phase rms %.2e rad'
                  % (sl_out, sl_in, np.sqrt(np.mean(resid ** 2))))
        rep.res[c] = dict(lat=int(lat.max()), sl_in=sl_in, sl_out=sl_out,
                          resid_rms=float(np.sqrt(np.mean(resid ** 2))), resid_max=float(np.max(np.abs(resid))),
                          ratio_mean=float(ratio.mean()), ratio_min=float(ratio.min()), ratio_max=float(ratio.max()),
                          err_rms=float(np.sqrt(np.mean(np.abs(e) ** 2))), err_max=float(np.max(np.abs(e))))
    fig_B_rot(D)


def fig_B_rot(D):
    main = 'B2_p20' if 'B2_p20' in D else list(D)[0]
    d = D[main]; n = d['n']; tms = n / FSB * 1e3
    fig = plt.figure(figsize=(W_IN, 8.2))
    gs = fig.add_gridspec(5, 1, height_ratios=[1, 0.8, 1, 1.2, 0.9], hspace=0.45)
    k1 = 2176
    ax = fig.add_subplot(gs[0])
    ax.plot(tms[:k1], d['zin'].real[:k1], color=C_RE, lw=0.6, label='I')
    ax.plot(tms[:k1], d['zin'].imag[:k1], color=C_IM, lw=0.6, label='Q')
    ax.set_title('(a) Vào cfo_rot: âm 6000 có lệch tần %+g Hz (%s)' % (d['meta']['df'], main))
    ax.set_ylabel('I/Q vào'); ax.legend(loc='upper right', ncol=2); ax.set_ylim(-7500, 7500)
    ax = fig.add_subplot(gs[1])
    ax.plot(tms[:k1], d['ph'][:k1] / 8192.0 * 180, color=C_AUX, lw=0.7)
    ax.set_ylabel('pha bù (độ)'); ax.set_yticks([-180, 0, 180])
    ax.set_title('(b) Pha bù tích luỹ vào kênh phase (inc = %d, 2²¹ = π; cắt 14 bit như ofdm_sync_sc)' % d['meta']['inc'])
    ax = fig.add_subplot(gs[2])
    ax.plot(tms[:k1], d['zout'].real[:k1], color=C_RE, lw=0.8, label='I')
    ax.plot(tms[:k1], d['zout'].imag[:k1], color=C_IM, lw=0.8, label='Q')
    ax.set_ylabel('I/Q ra'); ax.set_ylim(-7500, 7500); ax.legend(loc='upper right', ncol=2)
    ax.set_title('(c) Ra cfo_rot: I, Q gần như không đổi (đã bù lệch tần)')
    for a in fig.axes:
        a.tick_params(labelbottom=False)
    ax = fig.add_subplot(gs[3])
    cols = {'B2_p20': C_RE, 'B2_m50': C_IM}
    for c, dd in D.items():
        col = cols.get(c, C_AUX)
        ax.plot(tms, dd['a_in'], color=col, lw=1.0, ls='--',
                label='trước bù, %+g Hz (dốc %+.2f Hz)' % (dd['meta']['df'], dd['sl_in']))
        ax.plot(tms, dd['a_out'], color=col, lw=1.4,
                label='sau bù (dốc %+.3f Hz)' % dd['sl_out'])
    ax.set_ylabel('pha mở cuộn (rad)')
    ax.set_title('(d) Pha mở cuộn trước bù (dốc = 2πΔf) và sau bù (phẳng)')
    ax.legend(loc='lower left', fontsize=6.5, ncol=2)
    ax.tick_params(labelbottom=False)
    ax = fig.add_subplot(gs[4])
    for c, dd in D.items():
        ax.plot(tms, np.degrees(dd['resid']), color=cols.get(c, C_AUX), lw=0.7,
                label='%s: rms %s°, max %s°' % (c, vfmt(np.degrees(np.sqrt(np.mean(dd['resid'] ** 2))), 3),
                                               vfmt(np.degrees(np.max(np.abs(dd['resid']))), 3)))
    ax.set_ylabel('pha dư (độ)')
    ax.set_ylim(-0.12, 0.05)
    ax.set_title('(e) Pha dư sau bù so với pha ban đầu φ₀ = 0,3 rad')
    ax.legend(loc='upper left', fontsize=6.5, ncol=2)
    ax.set_xlabel('thời gian (ms), mẫu băng gốc 8 kHz')
    for a in fig.axes:
        a.set_xlim(0, tms[-1])
    fig.align_ylabels()
    save(fig, 'xsim2_cordic_rot.png')


# ---------------------------------------------------------------- B3 sync + rotate
def ofdm_ref():
    sys.path.insert(0, os.path.join(ROOT, 'model'))
    import ofdm_ref as O
    return O


def eq_const(z, O):
    """z: 17*128 samples (LTF + 16 data). FFT per symbol, LTF channel estimate -> data points (16*56)"""
    Y = np.fft.fft(np.asarray(z, complex).reshape(-1, 128), axis=1)
    bins = np.array([f % 128 for f in O.ACTIVE])
    H = Y[0, bins] / np.asarray(O.LTF, float)
    dbins = np.array([f % 128 for f in O.DATA])
    Hd = H[[O.ACTIVE.index(f) for f in O.DATA]]
    Z = Y[1:, dbins] / Hd[None, :]
    return Z


def demap_D(rot, ltf_rep=0):
    """D = Z * conj(C) of ofdm_qpsk_demap (pilot phase tracking) for one frame of cfo_rot output words.
    FFT: unscaled, rounded (approximation of the xfft IP, as rtl_model.rot_fft); ofdm_eq_ctrl, eq_mult (cmpy)
    and the demap arithmetic bit-exact (rtl_model.eq, ref_model.cmpy_model, ref_model.demap_model).
    Returns D (16, 56) complex in data-subcarrier order f = -32..32 and the matching hard bits."""
    import rtl_model as RM
    import ref_model as RF
    z = np.asarray(rot[:, 0], float) + 1j * np.asarray(rot[:, 1], float)
    Y = np.fft.fft(z.reshape(-1, 128), axis=1)
    Y = np.round(Y.real) + 1j * np.round(Y.imag)
    H_list, sh_list, ab = RM.eq(list(Y), ltf_rep)
    zz = RF.cmpy_model(ab)
    Z = [(0, 0)] * 64
    out = []
    for w, tu, tl in zz:
        Z[tu & 0x3F] = (RF.sx(w, 24), RF.sx(w >> 24, 24))
        if not tl:
            continue
        pmax = 0
        for fp in RF.PILOTS:
            pr, pi = Z[RF._f2i(fp)]
            pmax = max(pmax, abs(pr), abs(pi))
        m = RF._msb(pmax); psh = m - 12 if m > 12 else 0
        row = []
        for f in range(-32, 33):
            if f == 0 or f in RF.PILOTS:
                continue
            fa = RF._pil_a(f); fb = fa + 8
            wb = min(max(f - fa, 0), 8); wa = 8 - wb
            zar, zai = Z[RF._f2i(fa)][0] >> psh, Z[RF._f2i(fa)][1] >> psh
            zbr, zbi = Z[RF._f2i(fb)][0] >> psh, Z[RF._f2i(fb)][1] >> psh
            Cr = RF.s16((zar * wa + zbr * wb) >> 3); Ci = RF.s16((zai * wa + zbi * wb) >> 3)
            zr, zi = Z[RF._f2i(f)]
            row.append(complex(zr * Cr + zi * Ci, zi * Cr - zr * Ci))
        out.append(row)
    D = np.array(out)
    # same bits as ref_model.demap_model (consistency check of this re-implementation)
    words = RF.demap_model(zz)
    bits = RF.bits_from_words([w for w, _ in words])[:D.size * 2]
    mine = np.stack([(D.real < 0), (D.imag < 0)], axis=-1).reshape(-1).astype(int)
    assert np.array_equal(bits, mine), 'demap re-implementation differs from ref_model.demap_model'
    return D / np.sqrt(np.mean(np.abs(D) ** 2))


def evm_db(Z):
    q = (np.sign(Z.real) + 1j * np.sign(Z.imag)) / np.sqrt(2)
    return 10 * np.log10(np.mean(np.abs(Z - q) ** 2) / 1.0)


def sync_case(c):
    od = os.path.join(OUT, c)
    meta = json.load(open(os.path.join(VEC, c, 'meta.json')))
    args = dict(l.split(None, 1) for l in open(os.path.join(od, 'tb_args.txt')).read().splitlines() if l.strip())
    def ld(nm, k):
        p = os.path.join(od, nm)
        return np.loadtxt(p, dtype=np.int64, ndmin=2) if os.path.getsize(p) else np.zeros((0, k), np.int64)
    ev = ld('ev_log.txt', 11); met = ld('met_log.txt', 6)
    cart = ld('cart_log.txt', 3); ph = ld('ph_log.txt', 1); rot = ld('rot_log.txt', 3)
    bb = np.array([int(l, 16) for l in open(os.path.join(VEC, c, 'bb.hex')) if l.strip()], np.int64)
    re_ = (bb & 0xFFFF); re_ = np.where(re_ >> 15, re_ - 65536, re_)
    im_ = (bb >> 16) & 0xFFFF; im_ = np.where(im_ >> 15, im_ - 65536, im_)
    return dict(case=c, od=od, meta=meta, args=args, ev=ev, met=met, cart=cart, ph=ph[:, 0] if len(ph) else ph,
                rot=rot, re=re_, im=im_, mk=read_mk(od))


def b_sync(rep, cases):
    import rtl_model as RM
    O = ofdm_ref()
    D = {}
    for c in cases:
        d = sync_case(c); D[c] = d
        a = d['args']; meta = d['meta']
        thr, rmin, nb = int(a['thr']), int(a['rmin']), int(a['nb_off'])
        frm = RM.sync(d['re'], d['im'], thr=thr, rmin=rmin, nb_off=nb)
        rep.add('')
        rep.add('B3 %s: ofdm_sync_sc (RTL) + cfo_atan + cfo_rot (IP); %s; thr %d, rmin %d, nb_off %d'
                % (c, meta['desc'], thr, rmin, nb))
        ok_n = len(d['ev']) == len(frm) == 1
        rep.add('  frames detected: XSim %d, bit-exact model %d' % (len(d['ev']), len(frm)))
        if not ok_n or len(d['ev']) == 0:
            rep.check('B3 %s detection' % c, False, 'frame count XSim %d model %d' % (len(d['ev']), len(frm)))
            continue
        e = d['ev'][0]
        d1, d2, n0, cp = int(e[1]), int(e[2]), int(e[3]), int(e[4])
        fb = frm[0]                                   # behavioural atan (int(atan2/pi*8192))
        # same model with the phase word of the real cfo_atan IP -> phase channel must then be identical
        f = RM.sync(d['re'], d['im'], thr=thr, rmin=rmin, nb_off=nb, atan=lambda x, y: cp)[0]
        same = (d1, d2, n0) == (f['d1'], f['d2'], f['n0']) and (int(e[7]), int(e[8])) == (f['cfo_x'], f['cfo_y'])
        rep.add('  XSim : d1 %d d2 %d n0 %d cfo_phase %d (atan input %d,%d, magnitude %d)'
                % (d1, d2, n0, cp, e[7], e[8], e[9]))
        rep.add('  model: d1 %d d2 %d n0 %d atan input %d,%d; behavioural atan %d (IP - model = %+d LSB)'
                % (f['d1'], f['d2'], f['n0'], f['cfo_x'], f['cfo_y'], fb['phi'], cp - fb['phi']))
        cart_ok = len(d['cart']) == len(f['cart_re']) and np.array_equal(d['cart'][:, 0], f['cart_re']) and \
            np.array_equal(d['cart'][:, 1], f['cart_im'])
        ph_ok = len(d['ph']) == len(f['phase']) and np.array_equal(d['ph'], f['phase'])
        rep.add('  cart (%d samples) equal to the model: %s; phase channel equal to the model fed with the IP'
                ' cfo_phase: %s' % (len(d['cart']), cart_ok, ph_ok))
        df_est = cp * CFO_LSB
        rep.add('  CFO: set %+.2f Hz, estimated cfo_phase %d x %.5f Hz = %+.3f Hz (error %+.3f Hz); n0 %d vs noiseless %s'
                % (meta['cfo_hz'], cp, CFO_LSB, df_est, df_est - meta['cfo_hz'], n0, meta.get('n0_true')))
        zc = d['cart'][:, 0] + 1j * d['cart'][:, 1]
        zr = d['rot'][:, 0] + 1j * d['rot'][:, 1]
        th = d['ph'] / 8192.0 * np.pi
        er = zr - zc * np.exp(1j * th)
        rep.add('  cfo_rot output vs float rotation of the same cart/phase: rms %.2f LSB, max %.2f LSB'
                % (np.sqrt(np.mean(np.abs(er) ** 2)), np.max(np.abs(er))))
        Zb = eq_const(zc, O); Za = eq_const(zr, O)
        Zp = demap_D(d['rot'])
        evb, eva, evp = evm_db(Zb), evm_db(Za), evm_db(Zp)
        # residual CFO after compensation: common phase drift of the pilots-free data (decision-directed)
        q = (np.sign(Za.real) + 1j * np.sign(Za.imag)) / np.sqrt(2)
        cpe = np.angle(np.sum(Za * np.conj(q), axis=1))
        sl = np.polyfit(np.arange(1, 17) * 160, np.unwrap(cpe), 1)[0] * FSB / (2 * np.pi)
        rep.add('  constellation (16 x 56 data subcarriers, LTF equalisation): EVM before %.1f dB, after %.1f dB;'
                ' residual CFO from the symbol phase drift %+.3f Hz' % (evb, eva, sl))
        rep.add('  after ofdm_qpsk_demap pilot phase tracking (D = Z * conj(C), C = interpolation of the two'
                ' neighbouring pilots; FFT approx., eq/cmpy/demap bit-exact): EVM %.1f dB' % evp)
        rep.add('  (CRLB-like spread of the SC estimate at this SNR: fs/(2 pi L) / sqrt(L * SNR) = %.2f Hz rms;'
                ' ofdm_eq_ctrl equalises with the LTF only, the residual CFO is removed by the pilot tracking of'
                ' ofdm_qpsk_demap)' % (FSB / (2 * np.pi * 64) / np.sqrt(64 * 10 ** (meta['snr_db'] / 10))))
        d.update(Zb=Zb, Za=Za, Zp=Zp, evb=evb, eva=eva, evp=evp, df_est=df_est, cpe=cpe, sl=sl, n0=n0, d1=d1, d2=d2, cp=cp)
        rep.check('B3 %s same decisions as the bit-exact model' % c, same and cart_ok and ph_ok,
                  'd1/d2/n0, atan input and %d cart/phase words identical (atan: IP %+d LSB vs behavioural)'
                  % (len(d['cart']), cp - fb['phi']))
        rep.check('B3 %s CFO estimate' % c, abs(df_est - meta['cfo_hz']) < 1.0,
                  'estimated %+.3f Hz vs set %+.1f Hz (|error| < 1 Hz); EVM before/after LTF/after pilots'
                  ' %.1f/%.1f/%.1f dB' % (df_est, meta['cfo_hz'], evb, eva, evp))
        rep.res[c] = dict(d1=d1, d2=d2, n0=n0, n0_true=meta.get('n0_true'), cfo_phase=cp, df_set=meta['cfo_hz'],
                          df_est=df_est, evm_before=evb, evm_after=eva, evm_pilot=evp, resid_cfo=sl,
                          rot_err_rms=float(np.sqrt(np.mean(np.abs(er) ** 2))))
    D = {k: v for k, v in D.items() if 'Za' in v}
    if D:
        fig_B_sync(D)
        fig_B_const(D)


def fig_B_sync(D):
    c = 'B3_p20' if 'B3_p20' in D else list(D)[0]
    d = D[c]; met = d['met']
    md, pabs, R, qabs, above = met[:, 0], met[:, 1], met[:, 2], met[:, 3], met[:, 4]
    thr = int(d['args']['thr'])
    M = np.where(R > 0, 2.0 * pabs / np.maximum(R, 1), 0)
    k0 = d['n0'] - 250; k1 = d['n0'] + 2176 + 160
    s = (md >= k0) & (md <= k1)
    tms = lambda k: (np.asarray(k, float) - d['n0']) / FSB * 1e3
    fig = plt.figure(figsize=(W_IN, 6.8))
    gs = fig.add_gridspec(5, 1, height_ratios=[1, 1, 0.35, 1, 1], hspace=0.35)
    ax = fig.add_subplot(gs[0])
    x = np.arange(len(d['re']))
    ax.plot(tms(x), d['re'], color=C_RE, lw=0.4, label='I')
    ax.plot(tms(x), d['im'], color=C_IM, lw=0.4, label='Q')
    ax.set_title('(a) Băng gốc 8 kHz vào ofdm_sync_sc (%s, CFO %+g Hz, SNR %g dB)'
                 % (c, d['meta']['cfo_hz'], d['meta']['snr_db']))
    ax.set_ylabel('bb'); ax.legend(loc='upper right', ncol=2)
    ax = fig.add_subplot(gs[1])
    ax.plot(tms(md[s]), M[s], color=C_AUX, lw=0.8, label='M = 2|P|/R')
    ax.axhline(thr / 256.0, color=C_MK, lw=0.7, ls='--', label='ngưỡng %d/256 = %s' % (thr, vfmt(thr / 256.0)))
    ax.set_ylabel('M'); ax.set_ylim(0, 1.15); ax.legend(loc='upper right', ncol=2)
    ax.set_title('(b) Độ đo Schmidl–Cox (d = điểm bắt đầu cửa sổ 2L)')
    ax = fig.add_subplot(gs[2])
    ax.fill_between(tms(md[s]), 0, above[s], step='post', color=C_HS, lw=0)
    ax.set_yticks([]); ax.set_ylim(0, 1.2); label_left(ax, 'above')
    ax = fig.add_subplot(gs[3])
    zc = d['cart'][:, 0] + 1j * d['cart'][:, 1]
    xo = d['n0'] + np.concatenate([160 * (k + 1) + np.arange(128) for k in range(17)])
    ax.plot(tms(xo), np.angle(zc) * 0 + d['ph'] / 8192.0 * 180, '.', ms=0.8, color=C_AUX)
    ax.set_ylabel('pha bù (độ)'); ax.set_yticks([-180, 0, 180])
    ax.set_title('(c) Pha bù đưa vào cfo_rot: cfo_phase = %d → Δf ước lượng %s Hz (đặt %+g Hz)'
                 % (d['cp'], vfmt(d['df_est'], 2), d['meta']['cfo_hz']))
    ax = fig.add_subplot(gs[4])
    zr = d['rot'][:, 0] + 1j * d['rot'][:, 1]
    ax.plot(tms(xo), d['cart'][:, 0], color=C_GR, lw=0.4, label='I trước bù (cart)')
    ax.plot(tms(xo), zr.real, color=C_RE, lw=0.4, label='I sau bù (cfo_rot)')
    ax.set_ylabel('I'); ax.legend(loc='upper right', ncol=2, fontsize=6.5)
    ax.set_title('(d) LTF + 16 ký hiệu dữ liệu (đã bỏ CP) trước/sau cfo_rot')
    ax.set_xlabel('thời gian so với n0 ước lượng (ms)')
    for a in fig.axes:
        a.set_xlim(tms(k0), tms(k1))
        for k, col in ((d['d1'], C_MK), (d['d2'], C_MK)):
            a.axvline(tms(k), color=col, lw=0.5, ls=':')
        a.axvline(0, color=C_MK, lw=0.6, ls='--')
        if a is not fig.axes[-1]:
            a.tick_params(labelbottom=False)
    fig.axes[1].text(tms(d['d2']) + 1, 0.85, ' d1..d2 = plateau (%d mẫu), n0 = %d' % (d['d2'] - d['d1'] + 1, d['n0']),
                     fontsize=6.5, color=C_MK, va='center')
    fig.align_ylabels()
    save(fig, 'xsim2_cfo_sync.png')


def fig_B_const(D):
    cs = sorted(D, key=lambda c: -D[c]['meta']['cfo_hz'])
    fig, axs = plt.subplots(len(cs), 3, figsize=(W_IN, W_IN / 3 * 1.12 * len(cs) + 0.3), squeeze=False,
                            gridspec_kw=dict(hspace=0.5, wspace=0.12))
    cmap = plt.get_cmap('viridis')
    lab = 'abcdefghijkl'
    for i, c in enumerate(cs):
        d = D[c]
        for j, (Z, lb, ev) in enumerate(((d['Zb'], 'trước bù', d['evb']),
                                          (d['Za'], 'sau bù CFO', d['eva']),
                                          (d['Zp'], 'sau bám pha pilot', d['evp']))):
            ax = axs[i, j]
            for k in range(Z.shape[0]):
                ax.plot(Z[k].real, Z[k].imag, '.', ms=1.2, color=cmap(k / 15.0))
            ax.set_xlim(-1.8, 1.8); ax.set_ylim(-1.8, 1.8); ax.set_aspect('equal')
            ax.set_xticks([-1, 0, 1]); ax.set_yticks([-1, 0, 1])
            ax.axhline(0, color=C_GR, lw=0.5); ax.axvline(0, color=C_GR, lw=0.5)
            ax.set_title('(%s) %s\nEVM %s dB' % (lab[3 * i + j], lb, vfmt(ev, 1)), fontsize=7.5)
            if j:
                ax.tick_params(labelleft=False)
            if i == len(cs) - 1:
                ax.set_xlabel('I')
            if j == 0:
                ax.set_ylabel('CFO %+g Hz\n\nQ' % d['meta']['cfo_hz'])
    sm = plt.cm.ScalarMappable(cmap='viridis', norm=plt.Normalize(1, 16))
    cb = fig.colorbar(sm, ax=axs, orientation='horizontal', shrink=0.5, pad=0.07, aspect=40)
    cb.set_label('ký hiệu dữ liệu')
    save(fig, 'xsim2_cfo_const.png')


# ============================================================== part C: Schmidl-Cox at low SNR
NOMINAL_N0 = 777 + 27


def load_c(c):
    d = sync_case(c)
    a = d['args']
    d.update(thr=int(a['thr']), rmin=int(a['rmin']), nb_off=int(a['nb_off']))
    met = d['met']
    md = met[:, 0].astype(np.int64)
    md = np.where(md >= 2 ** 31, md - 2 ** 32, md)
    d['md'] = md
    d['M'] = np.where(met[:, 2] > 0, 2.0 * met[:, 1] / np.maximum(met[:, 2], 1), 0.0)
    d['QP'] = np.where(met[:, 1] > 0, met[:, 3] / np.maximum(met[:, 1], 1), 0.0)
    return d


def c_frames(d):
    ref = d['meta'].get('n0_true')
    nom = ref if ref is not None else None
    rows = []
    for e in d['ev']:
        d1, d2, n0, cp = int(e[1]), int(e[2]), int(e[3]), int(e[4])
        real = nom is not None and abs(n0 - nom) <= 64
        rows.append(dict(d1=d1, d2=d2, n0=n0, cp=cp, real=real, plat=d2 - d1 + 1))
    return rows


def part_C(cases):
    import rtl_model as RM
    rep = Report('C')
    rep.add('xsim2 C -- ofdm_sync_sc (RTL) + cfo_atan + cfo_rot (IP) at low SNR, rmin gate, narrow-band rejection')
    rep.add('stimulus: xsim2_vec.link_bb (frame of the link, AWGN in-band SNR, ADC -6 dBFS, bit-exact DDC), CFO 0')
    D = {}
    tab = []
    for c in cases:
        d = load_c(c); D[c] = d
        fr = c_frames(d)
        mdl = RM.sync(d['re'], d['im'], thr=d['thr'], rmin=d['rmin'], nb_off=d['nb_off'])
        xs = [(f['d1'], f['d2'], f['n0']) for f in fr]
        ms = [(f['d1'], f['d2'], f['n0']) for f in mdl]
        same = xs == ms
        real = [f for f in fr if f['real']]
        false = [f for f in fr if not f['real']]
        ref = d['meta'].get('n0_true')
        m_hi = float(d['M'][d['md'] >= 0].max()) if len(d['M']) else float('nan')
        rr = dict(case=c, snr=d['meta']['snr_db'], thr=d['thr'], rmin=d['rmin'], nb='off' if d['nb_off'] else 'on',
                  det=bool(real), nfalse=len(false), n0=real[0]['n0'] if real else None, n0_true=ref,
                  n0_err=(real[0]['n0'] - ref) if real else None,
                  cfo_err=real[0]['cp'] * CFO_LSB if real else None, plat=real[0]['plat'] if real else None,
                  false_n0=[f['n0'] for f in false], same=same, m_max=m_hi)
        if ref is not None:
            w = (d['md'] >= ref - 8 - 40) & (d['md'] <= ref - 8 + 40)
            rr['R_plat'] = int(np.median(d['met'][w, 2])) if w.any() else None
            rr['M_plat'] = float(d['M'][w].max()) if w.any() else None
        tab.append(rr)
        D[c]['row'] = rr
        rep.add('')
        rep.add('%s: %s; thr %d (%.3f), rmin %d, nb %s' % (c, d['meta']['desc'], d['thr'], d['thr'] / 256.0,
                                                       d['rmin'], rr['nb']))
        rep.add('  XSim frames %s | model %s -> %s' % (xs, ms, 'same' if same else 'DIFFERENT'))
        if ref is not None:
            rep.add('  true n0 %d; real frame %s%s; false frames %d %s; max M around the preamble %.3f, median R there %s'
                    % (ref, 'detected' if real else 'MISSED',
                       (' n0 %d (err %+d), plateau %d samples, CFO %+.2f Hz (true 0)' %
                        (rr['n0'], rr['n0_err'], rr['plat'], rr['cfo_err'])) if real else '',
                       len(false), rr['false_n0'], rr.get('M_plat') or 0, rr.get('R_plat')))
        else:
            rep.add('  noise only: frames %d; M max %.3f, mean %.3f, 99%% %.3f; R mean %.0f'
                    % (len(fr), m_hi, d['M'][d['md'] >= 0].mean(), np.percentile(d['M'][d['md'] >= 0], 99),
                       d['met'][d['md'] >= 0, 2].mean()))
        rep.check('%s XSim = bit-exact model' % c, same, '%d frame(s), d1/d2/n0 identical' % len(fr))
    R_ = {r['case']: r for r in tab}
    if 'C1_25' in R_:
        r = R_['C1_25']
        rep.check('C1 25 dB detects n0 within +-2', r['det'] and abs(r['n0_err']) <= 2,
                  'n0 %s, true %s' % (r['n0'], r['n0_true']))
    if 'C2_noise' in R_:
        r = R_['C2_noise']
        rep.check('C2 noise only: no detection, M below threshold', r['nfalse'] == 0 and r['m_max'] < 180 / 256.0,
                  'frames %d, M max %.3f < %.3f' % (r['nfalse'], r['m_max'], 180 / 256.0))
    if 'C3_rmin2000' in R_ and 'C3_rmin500' in R_:
        a, b = R_['C3_rmin2000'], R_['C3_rmin500']
        rep.check('C3 rmin above the plateau R blocks, below detects', (not a['det']) and b['det'],
                  'plateau R ~ %s: rmin 2000 -> %s, rmin 500 -> %s' % (b.get('R_plat'),
                  'missed' if not a['det'] else 'detected', 'detected' if b['det'] else 'missed'))
    if 'C4_nb_on' in R_ and 'C4_nb_off' in R_:
        a, b = R_['C4_nb_on'], R_['C4_nb_off']
        rep.check('C4 tone burst: nb on rejects it, nb off false-triggers', a['det'] and a['nfalse'] == 0 and b['nfalse'] > 0,
                  'nb on: real %s, false %d; nb off: real %s, false %d at n0 %s'
                  % (a['det'], a['nfalse'], b['det'], b['nfalse'], b['false_n0']))
    rep.res['table'] = tab
    pd = load_pd()
    if pd is not None:
        rep.add('')
        rep.add('Pd vs SNR (bit-exact model, results/xsim2_pd.dat):')
        for t in sorted(set(pd['thr']), reverse=True):
            s = pd['thr'] == t
            rep.add('  thr %d: ' % t + ', '.join('%d dB %.3f' % (a, b) for a, b in zip(pd['snr'][s], pd['pd'][s])))
            x = cross_pd(pd['snr'][s], pd['pd'][s], 0.9)
            rep.add('         Pd = 0.9 at %.2f dB' % x if x is not None else '         Pd = 0.9 not reached')
            rep.res.setdefault('pd90', {})[int(t)] = x
        # XSim decisions vs model decisions on the same vectors (single realisations, C1/C5)
    rep.write()
    if any(c.startswith('C1_') for c in D):
        fig_C_snr({c: D[c] for c in D if c.startswith('C1_')})
    if 'C2_noise' in D or 'C3_rmin2000' in D:
        fig_C_noise_rmin(D)
    if 'C4_nb_on' in D and 'C4_nb_off' in D:
        fig_C_nb(D['C4_nb_on'], D['C4_nb_off'])
    if pd is not None:
        fig_C_pd(pd, R_)


def load_pd():
    p = os.path.join(RES, 'xsim2_pd.dat')
    if not os.path.exists(p):
        return None
    a = np.loadtxt(p, comments='#', skiprows=2)
    cols = 'snr thr n ndet pd pd_lo pd_hi nfalse n0err_std n0err_meanabs cfo_rms_hz plateau_mean'.split()
    return {k: a[:, i] for i, k in enumerate(cols)}


def cross_pd(x, y, t):
    for i in range(1, len(x)):
        if y[i - 1] < t <= y[i]:
            return x[i - 1] + (x[i] - x[i - 1]) * (t - y[i - 1]) / (y[i] - y[i - 1])
    return None


def fig_C_snr(D):
    cs = sorted(D, key=lambda c: -D[c]['meta']['snr_db'])
    fig, axs = plt.subplots(len(cs), 1, figsize=(W_IN, 1.6 * len(cs) + 0.6), sharex=True,
                            gridspec_kw=dict(hspace=0.42))
    for ax, c in zip(np.atleast_1d(axs), cs):
        d = D[c]; r = d['row']; ref = r['n0_true']
        x = (d['md'] + 8 - ref) / FSB * 1e3                 # window start + CP/4 -> n0 scale
        s = (x > -80) & (x < 80)
        ax.fill_between(x[s], 0, 1.15, where=d['met'][s, 4] > 0, step='post', color='#d8efdc', lw=0)
        ax.plot(x[s], d['M'][s], color=C_AUX, lw=0.8)
        ax.axhline(d['thr'] / 256.0, color=C_MK, lw=0.7, ls='--')
        ax.set_ylim(0, 1.15); ax.set_ylabel('M')
        if r['det']:
            ax.axvline((r['n0'] - ref) / FSB * 1e3, color=C_MK, lw=0.8)
            txt = 'phát hiện: n0 = %d (sai %+d mẫu), plateau %d mẫu, CFO %s Hz' % (
                r['n0'], r['n0_err'], r['plat'], vfmt(r['cfo_err'], 2))
        else:
            txt = ('KHÔNG phát hiện (M lớn nhất %s < ngưỡng %s)' % (vfmt(r['M_plat'], 2), vfmt(d['thr'] / 256.0, 2))
                   if r['M_plat'] < d['thr'] / 256.0 else 'KHÔNG phát hiện')
        ax.set_title('(%s) SNR %g dB: %s' % ('abcd'[cs.index(c)], r['snr'], txt), fontsize=8)
    axs[-1].set_xlabel('thời gian so với n0 thật (ms); vùng xanh: above = 1; nét đứt: ngưỡng 180/256 = 0,70')
    fig.align_ylabels()
    save(fig, 'xsim2_sc_snr.png')


def fig_C_noise_rmin(D):
    fig = plt.figure(figsize=(W_IN, 7.0))
    gs = fig.add_gridspec(4, 1, height_ratios=[1, 1.1, 1, 0.5], hspace=0.75)
    if 'C2_noise' in D:
        d = D['C2_noise']; s = d['md'] >= 0
        ax = fig.add_subplot(gs[0])
        ax.plot(d['md'][s] / FSB * 1e3, d['M'][s], color=C_AUX, lw=0.6)
        ax.axhline(d['thr'] / 256.0, color=C_MK, lw=0.7, ls='--', label='ngưỡng 0,70')
        ax.set_ylim(0, 1.0); ax.set_ylabel('M'); ax.legend(loc='upper right')
        ax.set_title('(a) Chỉ có nhiễu (500 ms, đỉnh −6 dBFS): M trung bình %s, lớn nhất %s; không kích hoạt'
                     % (vfmt(d['M'][s].mean(), 2), vfmt(d['M'][s].max(), 2)))
        ax.set_xlabel('thời gian (ms)')
    if 'C3_rmin2000' in D:
        d = D['C3_rmin2000']; e = D.get('C3_rmin500'); ref = d['meta']['n0_true']
        x = (d['md'] + 8 - ref) / FSB * 1e3
        s = (x > -100) & (x < 60)
        ax = fig.add_subplot(gs[1])
        ax.semilogy(x[s], np.maximum(d['met'][s, 2], 1), color=C_RE, lw=0.8, label='R')
        ax.axhline(2000, color=C_MK, lw=0.8, ls='--', label='rmin = 2000')
        ax.axhline(500, color=C_HS, lw=0.8, ls='--', label='rmin = 500')
        ax.set_ylabel('R'); ax.legend(loc='upper left', ncol=3, fontsize=6.5)
        ax.set_title('(b) Tín hiệu yếu (ADC ×0,011 ≈ −45 dBFS, SNR 15 dB): R trên plateau ≈ %s < 2000'
                     % d['row'].get('R_plat'))
        ax.tick_params(labelbottom=False)
        ax = fig.add_subplot(gs[2], sharex=ax)
        ax.plot(x[s], d['M'][s], color=C_AUX, lw=0.8)
        ax.axhline(d['thr'] / 256.0, color=C_MK, lw=0.7, ls='--')
        ax.set_ylim(0, 1.15); ax.set_ylabel('M')
        ax.set_title('(c) M vẫn vượt ngưỡng trên preamble (và chạm ngưỡng cả khi lặng, do lượng tử hóa): cổng rmin quyết định',
                     fontsize=8)
        ax.tick_params(labelbottom=False)
        ax = fig.add_subplot(gs[3], sharex=ax)
        ax.fill_between(x[s], 1.1, 1.1 + 0.8 * d['met'][s, 4], step='post', color=C_MK, lw=0)
        if e is not None:
            ax.fill_between(x[s], 0, 0.8 * e['met'][s, 4], step='post', color=C_HS, lw=0)
        ax.set_yticks([0.4, 1.5]); ax.set_yticklabels(['rmin 500', 'rmin 2000'], fontdict=MONO)
        ax.set_ylim(-0.1, 2.0); ax.grid(False)
        ax.text(x[s][-1], 1.5, 'không có mẫu above → bỏ lỡ khung ', ha='right', va='center', fontsize=6.5, color=C_MK)
        if e is not None and e['row']['det']:
            ax.text(x[s][-1], 0.4, 'phát hiện, n0 = %d (sai %+d) ' % (e['row']['n0'], e['row']['n0_err']),
                    ha='right', va='center', fontsize=6.5, color=C_HS)
        ax.set_xlabel('thời gian so với n0 thật (ms)')
    fig.align_ylabels()
    save(fig, 'xsim2_sc_noise_rmin.png')


def fig_C_nb(on, off):
    ref = on['meta']['n0_true']; b0, b1 = on['meta']['burst_bb']
    fig = plt.figure(figsize=(W_IN, 7.4))
    gs = fig.add_gridspec(5, 1, height_ratios=[1, 1, 1, 0.45, 0.45], hspace=0.45)
    tms = lambda k: np.asarray(k, float) / FSB * 1e3
    ax0 = ax = fig.add_subplot(gs[0])
    n = np.arange(len(on['re']))
    ax.plot(tms(n), on['re'], color=C_RE, lw=0.35, label='I')
    ax.plot(tms(n), on['im'], color=C_IM, lw=0.35, label='Q')
    ax.axvspan(tms(b0), tms(b1), color='#fde3cf', zorder=0)
    ax.set_ylabel('bb'); ax.legend(loc='upper right', ncol=2)
    ax.set_title('(a) Băng gốc: chùm âm 33,5 kHz (+500 Hz, mạnh gấp 2 lần khung) 150 ms trước preamble')
    s = on['md'] >= 0
    ax = fig.add_subplot(gs[1], sharex=ax0)
    ax.plot(tms(on['md'][s] + 8), on['M'][s], color=C_AUX, lw=0.7)
    ax.axhline(180 / 256.0, color=C_MK, lw=0.7, ls='--')
    ax.set_ylim(0, 1.15); ax.set_ylabel('M')
    ax.set_title('(b) M = 2|P|/R ≈ 1 trên cả chùm âm và preamble')
    ax = fig.add_subplot(gs[2], sharex=ax0)
    ax.plot(tms(on['md'][s] + 8), np.minimum(on['QP'][s], 1.5), color=C_GR, lw=0.7)
    ax.axhline(0.625, color=C_MK, lw=0.7, ls='--')
    ax.set_ylim(0, 1.5); ax.set_ylabel('|P32|/|P|')
    ax.set_title('(c) Kiểm tra băng hẹp: âm cho |P32| ≈ |P| (> 0,625), preamble ≈ 0,1–0,3')
    for k, (d, lb, col) in enumerate(((off, 'nb_off = 1', C_MK), (on, 'nb_off = 0', C_HS))):
        ax = fig.add_subplot(gs[3 + k], sharex=ax0)
        ss = d['md'] >= 0
        ax.fill_between(tms(d['md'][ss] + 8), 0, d['met'][ss, 4], step='post', color=col, lw=0)
        for f in c_frames(d):
            n_last = f['n0'] + 160 * 17 + 127
            ax.axvspan(tms(f['n0']), tms(min(n_last, len(d['re']))), color=col, alpha=0.15, lw=0)
            ax.text(tms(f['n0']) + 3, 0.5, ('khung giả n0 = %d → bận %d ms, bỏ lỡ preamble thật' %
                    (f['n0'], (n_last - f['n0']) / 8)) if not f['real'] else ('khung thật n0 = %d (sai %+d)' %
                    (f['n0'], f['n0'] - ref)), fontsize=6.5, va='center', color='black')
        ax.set_ylim(0, 1.1); ax.set_yticks([]); label_left(ax, lb)
        ax.grid(False)
    for a in fig.axes:
        a.axvline(tms(ref), color=C_MK, lw=0.6, ls=':')
        if a is not fig.axes[-1]:
            a.tick_params(labelbottom=False)
    fig.axes[3].set_title('(d) Mẫu above và khung được xuất (vùng tô: ofdm_sync_sc đang xuất khung)', fontsize=8.5)
    fig.axes[-1].set_xlabel('thời gian (ms), 8 kHz; chấm đỏ: n0 thật của khung')
    fig.align_ylabels()
    save(fig, 'xsim2_sc_nb.png')


def fig_C_pd(pd, R_):
    fig, axs = plt.subplots(1, 2, figsize=(W_IN, 2.9), gridspec_kw=dict(width_ratios=[1.35, 1], wspace=0.32))
    ax = axs[0]
    cols = {180: C_RE, 150: C_HS, 128: C_IM}
    for t in (180, 150, 128):
        s = pd['thr'] == t
        x = pd['snr'][s]; y = pd['pd'][s]
        ax.fill_between(x, pd['pd_lo'][s], pd['pd_hi'][s], color=cols[t], alpha=0.15, lw=0)
        ax.plot(x, y, 'o-', ms=3, color=cols[t], label='thr %d (%s)' % (t, vfmt(t / 256.0, 2)))
    mc = os.path.join(ROOT, 'sim', 'mc', 'results', 'sync.dat')
    if os.path.exists(mc):
        a = np.loadtxt(mc, skiprows=1)
        a = a[a[:, 0] == 0]
        ax.plot(a[:, 1], a[:, 2], 'k:', lw=1.0, label='sim/mc chuỗi đầy đủ, thr 180')
    # XSim single realisations (detected = filled marker at its Pd height is meaningless): shown as ticks
    for c, r in R_.items():
        if c.startswith(('C1_', 'C5_')) and r['snr'] is not None and r['snr'] <= 10:
            ax.plot(r['snr'], 1.06 if r['det'] else -0.06, 'v' if r['det'] else '^', ms=4,
                    color=cols.get(r['thr'], C_GR), mfc=cols.get(r['thr'], C_GR) if r['det'] else 'white', clip_on=False)
    ax.set_xlabel('SNR trong băng (dB)'); ax.set_ylabel('Pd')
    ax.set_ylim(-0.1, 1.1); ax.set_xlim(-0.3, 10.3)
    ax.set_title('(a) Xác suất phát hiện (mô hình bit-exact)')
    ax.plot([], [], 'v', color=C_GR, ms=4, label='XSim: phát hiện (C1, C5)')
    ax.plot([], [], '^', color=C_GR, mfc='white', ms=4, label='XSim: bỏ lỡ')
    ax.legend(loc='lower right', fontsize=6.0)
    ax = axs[1]
    s = pd['thr'] == 180
    ax.plot(pd['snr'][s], pd['cfo_rms_hz'][s], 'o-', ms=3, color=C_RE, label='CFO rms (Hz)')
    ax.plot(pd['snr'][s], pd['n0err_std'][s], 's-', ms=3, color=C_AUX, label='σ(n0) (mẫu)')
    ax.set_xlabel('SNR trong băng (dB)')
    ax.set_title('(b) Sai số khi phát hiện, thr 180')
    ax.legend(loc='upper right', fontsize=6.5)
    ax.set_xlim(-0.3, 10.3)
    save(fig, 'xsim2_sc_pd.png')


# ============================================================== main
if __name__ == '__main__':
    part = sys.argv[1] if len(sys.argv) > 1 else 'all'
    sel = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] else None
    def cases(prefix, allc):
        c = [x for x in allc if os.path.exists(os.path.join(OUT, x, x + '.vcd'))]
        return [x for x in c if sel is None or x in sel] if sel else c
    if part in ('A', 'all'):
        part_A(cases('A', ['A1_tone', 'A2_ofdm']))
    if part in ('B', 'all'):
        part_B(cases('B', ['B1_atan', 'B2_p20', 'B2_m50', 'B3_p20', 'B3_m30', 'B3_m50']))
    if part in ('C', 'all'):
        part_C(cases('C', ['C1_25', 'C1_15', 'C1_10', 'C1_05', 'C2_noise', 'C3_rmin2000', 'C3_rmin500',
                           'C4_nb_on', 'C4_nb_off', 'C5_thr180', 'C5_thr150', 'C5_thr128']))

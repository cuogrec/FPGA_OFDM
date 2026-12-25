/* RX2_BEGIN ------------------------------------------------------------------
 * Second receiver, runs on the A53 from the raw baseband (axis_tap_pkt, int16 I/Q, 8 kHz).
 * No change of TX, frame or bitstream. The samples pass a low-pass first (31-35 kHz stay): a tone or noise beside the
 * band, for example the 30 kHz tone of the tank on 24/12, no longer hides a frame from step 1. Per frame:
 *   1. matched filter with the known preamble + LTF (320 samples), CFO grid +-48 Hz (+-2.2 m/s) -> start sample t0
 *   2. 18 FFTs of 128 points, window 8 samples early in the cyclic prefix
 *   3. fine CFO from preamble -> LTF; noise variance from their difference on the even subcarriers
 *   4. MMSE channel estimate from preamble + LTF (fixed delay profile, matrix chosen by SNR)
 *   5. channel per data symbol: (A) one phase per symbol from all 8 pilots, smoothed over 7 symbols (still water,
 *      best at low SNR), then, only if the CRC fails, (B) complex gain interpolated between pilots (moving)
 *   6. LLR = 4/sqrt(2)/nv * Y conj(H) -> soft Viterbi of the FEC block (sv_decode), CRC
 *   7. still wrong: re-encode, channel from the data symbols, decode again (decision directed)
 * Needs crc16, TEST_MARK and, from the FEC block, whiten, fec_o0/o1, r2_pos, sv_c, sv_decode. Not reentrant (static work arrays).
 * Order: rx2_init once (after make_whiten, fec_init, rep2_init); rx2_reset at the start of 'g'; rx2_push for every tap packet,
 * then rx2_next until it returns -1. */
#define RX2_FRAME   2880                /* 18 symbols of 160 samples */
#define RX2_NREF    320                 /* preamble + LTF with their cyclic prefixes */
#define RX2_ADV     8                   /* FFT window starts 8 samples before the end of the CP */
#define RX2_NLV     7                   /* channel matrices for -3, 1, 5, 9, 13, 18, 25 dB */
#define RX2_DMIN    (-12)               /* delay profile: taps -12..80 samples around t0 */
#define RX2_DMAX    80
#define RX2_MTHR    0.11f               /* matched-filter threshold: Gaussian noise reaches 0.097 in 30 min, 8 ms pulses 0.12 in 4 min */
#define RX2_LP      12                  /* low-pass: 2 x 12 + 1 taps, 0 dB up to +-2 kHz, -6 dB at 2.45 kHz, -50 dB from 3 kHz */
#define RX2_PEAK    200
#define RX2_NSEG    8                   /* matched filter: 8 segments of 40 samples (5 ms), loss 0.8 dB at 48 Hz */
#define RX2_NCF     25                  /* CFO grid -48 .. 48 Hz, step 4 Hz */
#define RX2_BUF     8192                /* float samples kept: rest of the last search + one tap packet */
#define RX2_NPOOL   48                  /* failed frames kept for combining with their repeats */
#define RX2_CMIN    0.15f               /* same frame when the LLR correlation is above this (other frames: < 0.12 at low SNR) */
#define RX2_PI      3.14159265358979323846
typedef struct { float r, i; } cf32;
typedef struct {
    int t0; float m, cfo;               /* start sample, matched-filter metric, CFO (Hz) */
    float snr_db, nv;                   /* SNR per subcarrier, noise variance */
    int type, ncomb;                    /* 1 FEC / 2 REP2; copies added up (1 = this frame alone) */
    int how, ntry;                      /* step that worked: 0 = A, 1 / 2 = B, 3.. = decision directed, -1 = none; decodes used */
} rx2_info;
static cf32  rx2_ref[RX2_NREF], rx2_scv[32], rx2_tw[64], rx2_seg[RX2_NCF][RX2_NSEG];
static float rx2_eref, rx2_ltf[64];
static u8    rx2_ev[32], rx2_rev[128], rx2_di[56], rx2_pi[8];
static cf32  rx2_wm[RX2_NLV][64][96];
static const float rx2_lv[RX2_NLV] = { -3, 1, 5, 9, 13, 18, 25 };
static cf32  rx2_y[18][64], rx2_h[64], rx2_hs[16][64], rx2_ph[16];   /* symbols, channel, channel of each data symbol (phase included), phase */
static float rx2_llr[1792];             /* channel-bit order, > 0 = bit 0, whitening NOT removed */
static float rx2_lpf[RX2_LP + 1];      /* its taps, centre first (symmetric) */
static int rx2_f(int a) { return a < 32 ? a - 32 : a - 31; }        /* index 0..63 -> subcarrier -32..-1, 1..32 */
static void rx2_sym(const cf32 *X, cf32 *t)                          /* 64 values -> 160 samples (CP + 128) */
{
    for (int n = 0; n < 128; n++) {
        double r = 0, i = 0;
        for (int a = 0; a < 64; a++) {
            double p = 2.0 * RX2_PI * ((rx2_f(a) * n) & 127) / 128.0, c = cos(p), s = sin(p);
            r += X[a].r * c - X[a].i * s; i += X[a].r * s + X[a].i * c;
        }
        t[32 + n].r = (float)(r / sqrt(128.0)); t[32 + n].i = (float)(i / sqrt(128.0));
    }
    for (int n = 0; n < 32; n++) t[n] = t[128 + n];
}
static double rx2_pdp(int d)                                         /* delay profile (not normalised) */
{
    if (d < -3) return 0.01;
    if (d <= 3) return 1.0;
    if (d <= 14) return 0.12;
    return 0.012 * exp(-(d - 14) / 40.0);
}
static void rx2_matrices(void)
{
    static double Lr[96][96], Li[96][96], kr[256], ki[256];
    double tot = 0;
    for (int d = RX2_DMIN; d <= RX2_DMAX; d++) tot += rx2_pdp(d);
    for (int k = 0; k < 256; k++) { kr[k] = ki[k] = 0; }             /* R(df) = sum_d p(d) exp(-j 2 pi df (d + ADV) / 128) */
    for (int k = -64; k <= 64; k++)
        for (int d = RX2_DMIN; d <= RX2_DMAX; d++) {
            double p = -2.0 * RX2_PI * k * (d + RX2_ADV) / 128.0;
            kr[k + 128] += rx2_pdp(d) / tot * cos(p); ki[k + 128] += rx2_pdp(d) / tot * sin(p);
        }
    static int fo[96]; static double go[96], xr[96], xi[96];          /* 32 preamble rows (gain sqrt 2), 64 LTF rows */
    for (int j = 0; j < 32; j++) { fo[j] = rx2_f(rx2_ev[j]); go[j] = sqrt(2.0); }
    for (int j = 0; j < 64; j++) { fo[32 + j] = rx2_f(j); go[32 + j] = 1.0; }
    for (int lv = 0; lv < RX2_NLV; lv++) {
        double in = pow(10.0, -rx2_lv[lv] / 10.0);
        for (int a = 0; a < 96; a++) for (int b = 0; b <= a; b++) {  /* Cholesky of Ryy = A P A^H + I / snr */
            int k = fo[a] - fo[b] + 128;
            double r = go[a] * go[b] * kr[k] + (a == b ? in : 0.0), i = go[a] * go[b] * ki[k];
            for (int c = 0; c < b; c++) { r -= Lr[a][c] * Lr[b][c] + Li[a][c] * Li[b][c]; i -= Li[a][c] * Lr[b][c] - Lr[a][c] * Li[b][c]; }
            if (a == b) { Lr[a][a] = sqrt(r); Li[a][a] = 0; } else { Lr[a][b] = r / Lr[b][b]; Li[a][b] = i / Lr[b][b]; }
        }
        for (int f = 0; f < 64; f++) {                               /* row f of W = Rhy Ryy^-1:  Ryy w^H = Rhy^H */
            for (int a = 0; a < 96; a++) {
                int k = fo[a] - rx2_f(f) + 128;
                double r = go[a] * kr[k], i = go[a] * ki[k];
                for (int c = 0; c < a; c++) { r -= Lr[a][c] * xr[c] - Li[a][c] * xi[c]; i -= Lr[a][c] * xi[c] + Li[a][c] * xr[c]; }
                xr[a] = r / Lr[a][a]; xi[a] = i / Lr[a][a];
            }
            for (int a = 95; a >= 0; a--) {
                double r = xr[a], i = xi[a];
                for (int c = a + 1; c < 96; c++) { r -= Lr[c][a] * xr[c] + Li[c][a] * xi[c]; i -= Lr[c][a] * xi[c] - Li[c][a] * xr[c]; }
                xr[a] = r / Lr[a][a]; xi[a] = i / Lr[a][a];
            }
            for (int a = 0; a < 96; a++) { rx2_wm[lv][f][a].r = (float)xr[a]; rx2_wm[lv][f][a].i = (float)-xi[a]; }
        }
    }
}
static void rx2_init(void)
{
    unsigned s = 0x1FF; static u8 b[128]; static cf32 X[64];
    for (int k = 0; k < 128; k++) { unsigned fb = ((s >> 8) ^ (s >> 4)) & 1; b[k] = s & 1; s = ((s << 1) | fb) & 0x1FF; }
    int ne = 0, nd = 0, np = 0;
    for (int a = 0; a < 64; a++) {
        int f = rx2_f(a), m = f < 0 ? -f : f;
        rx2_ltf[a] = b[a] ? -1.0f : 1.0f;
        if (m % 8 == 4) rx2_pi[np++] = (u8)a; else rx2_di[nd++] = (u8)a;      /* pilots +-4, 12, 20, 28 */
        if ((f & 1) == 0) rx2_ev[ne++] = (u8)a;
    }
    memset(X, 0, sizeof X);
    for (int e = 0; e < 32; e++) {
        rx2_scv[e].r = b[64 + 2 * e] ? -1.0f : 1.0f; rx2_scv[e].i = b[65 + 2 * e] ? -1.0f : 1.0f;
        X[rx2_ev[e]] = rx2_scv[e];
    }
    rx2_sym(X, rx2_ref);
    for (int a = 0; a < 64; a++) { X[a].r = rx2_ltf[a]; X[a].i = 0; }
    rx2_sym(X, rx2_ref + 160);
    rx2_eref = 0;
    for (int n = 0; n < RX2_NREF; n++) rx2_eref += rx2_ref[n].r * rx2_ref[n].r + rx2_ref[n].i * rx2_ref[n].i;
    for (int k = 0; k < 64; k++) { rx2_tw[k].r = (float)cos(2 * RX2_PI * k / 128); rx2_tw[k].i = (float)-sin(2 * RX2_PI * k / 128); }
    for (int i = 0; i < 128; i++) { int r = 0; for (int q = 0; q < 7; q++) if (i >> q & 1) r |= 1 << (6 - q); rx2_rev[i] = (u8)r; }
    for (int c = 0; c < RX2_NCF; c++) for (int q = 0; q < RX2_NSEG; q++) {
        double p = -2.0 * RX2_PI * (4 * c - 2 * (RX2_NCF - 1)) * (40 * q + 20) / 8000.0;
        rx2_seg[c][q].r = (float)cos(p); rx2_seg[c][q].i = (float)sin(p);
    }
    float sum = 0;                                                   /* windowed sinc (Hamming), gain 1 at the carrier */
    for (int k = 0; k <= RX2_LP; k++) {
        double a = 2.0 * RX2_PI * 2450.0 / 8000.0 * k;
        rx2_lpf[k] = (float)((k ? sin(a) / a : 1.0) * (0.54 + 0.46 * cos(RX2_PI * k / RX2_LP)));
        sum += k ? 2.0f * rx2_lpf[k] : rx2_lpf[k];
    }
    for (int k = 0; k <= RX2_LP; k++) rx2_lpf[k] /= sum;
    rx2_matrices();
}
/* matched filter at start sample d of x; returns the metric 0..1 (0 when it cannot reach RX2_MTHR), *cfo = best grid value */
static float rx2_metric(const cf32 *x, float e, float *cfo)
{
    cf32 C[RX2_NSEG]; float best = 0, s = 0;
    for (int q = 0; q < RX2_NSEG; q++) {
        float r = 0, i = 0;
        const cf32 *a = x + 40 * q, *h = rx2_ref + 40 * q;
        for (int n = 0; n < 40; n++) { r += a[n].r * h[n].r + a[n].i * h[n].i; i += a[n].i * h[n].r - a[n].r * h[n].i; }
        C[q].r = r; C[q].i = i; s += r * r + i * i;
    }
    if (RX2_NSEG * s < RX2_MTHR * rx2_eref * e) return 0;            /* |sum|^2 <= NSEG x sum of squares: skips the grid on noise */
    for (int c = 0; c < RX2_NCF; c++) {
        float r = 0, i = 0;
        for (int q = 0; q < RX2_NSEG; q++) { r += C[q].r * rx2_seg[c][q].r - C[q].i * rx2_seg[c][q].i; i += C[q].r * rx2_seg[c][q].i + C[q].i * rx2_seg[c][q].r; }
        float m = r * r + i * i;
        if (m > best) { best = m; *cfo = (float)(4 * c - 2 * (RX2_NCF - 1)); }
    }
    return e > 0 ? best / (rx2_eref * e) : 0;
}
/* search start samples d0 <= d < d1 (x holds d1 + 320 samples). Returns 0 = nothing above RX2_MTHR, 1 = found: t0, m,
 * cfo = the largest value within RX2_PEAK samples after the first crossing, 2 = crossing too close to d1 (t0 = first
 * crossing; call again from there with more samples) */
static int rx2_search(const cf32 *x, int d0, int d1, rx2_info *I)
{
    double e = 0; int hit = -1; float bm = 0, c = 0;
    if (d0 >= d1) return 0;
    for (int n = 0; n < RX2_NREF; n++) e += (double)x[d0 + n].r * x[d0 + n].r + (double)x[d0 + n].i * x[d0 + n].i;
    for (int d = d0; d < d1; d++) {
        float m = rx2_metric(x + d, (float)e, &c);
        if (m >= RX2_MTHR && m > bm) { bm = m; I->t0 = d; I->m = m; I->cfo = c; if (hit < 0) hit = d; }
        if (hit >= 0 && d - hit >= RX2_PEAK) return 1;
        e += (double)x[d + RX2_NREF].r * x[d + RX2_NREF].r + (double)x[d + RX2_NREF].i * x[d + RX2_NREF].i
           - (double)x[d].r * x[d].r - (double)x[d].i * x[d].i;
    }
    if (hit < 0) return 0;
    I->t0 = hit;
    return 2;
}
static void rx2_fft(cf32 *v)
{
    for (int a = 0; a < 128; a++) { int b = rx2_rev[a]; if (b > a) { cf32 t = v[a]; v[a] = v[b]; v[b] = t; } }
    for (int m = 2; m <= 128; m <<= 1) {
        int h = m / 2, st = 128 / m;
        for (int s = 0; s < 128; s += m) for (int k = 0; k < h; k++) {
            cf32 w = rx2_tw[k * st], *p = v + s + k, *q = p + h, t;
            t.r = q->r * w.r - q->i * w.i; t.i = q->r * w.i + q->i * w.r;
            q->r = p->r - t.r; q->i = p->i - t.i; p->r += t.r; p->i += t.i;
        }
    }
}
/* symbols, fine CFO, noise variance, channel: fills rx2_y, rx2_h, I->cfo, I->nv, I->snr_db */
static void rx2_front(const cf32 *x, rx2_info *I)
{
    const float g = 1.0f / sqrtf(128.0f);
    double w = -2.0 * RX2_PI * I->cfo / 8000.0;
    static cf32 v[128], u[32], b[96];                                /* static: the default stack of the app is small */
    for (int s = 0; s < 18; s++) {
        int o = 160 * s + 32 - RX2_ADV;
        double cr = cos(w * o), ci = sin(w * o), sr = cos(w), si = sin(w);
        for (int n = 0; n < 128; n++) {
            const cf32 *a = x + o + n;
            v[n].r = (float)(a->r * cr - a->i * ci) * g; v[n].i = (float)(a->r * ci + a->i * cr) * g;
            double t = cr * sr - ci * si; ci = cr * si + ci * sr; cr = t;
        }
        rx2_fft(v);
        for (int a = 0; a < 64; a++) rx2_y[s][a] = v[rx2_f(a) & 127];
    }
    /* preamble / LTF divided by the known values: both = channel + noise (preamble gain sqrt 2 -> noise / 2) */
    cf32 q = { 0, 0 };
    for (int e = 0; e < 32; e++) {
        cf32 y = rx2_y[0][rx2_ev[e]], c = rx2_scv[e];
        u[e].r = 0.5f * (y.r * c.r + y.i * c.i); u[e].i = 0.5f * (y.i * c.r - y.r * c.i);
        cf32 l = rx2_y[1][rx2_ev[e]]; float t = rx2_ltf[rx2_ev[e]];
        q.r += t * (l.r * u[e].r + l.i * u[e].i); q.i += t * (l.i * u[e].r - l.r * u[e].i);
    }
    float df = atan2f(q.i, q.r) / (float)(2.0 * RX2_PI * 0.02);
    if (df > 10) df = 10;
    if (df < -10) df = -10;
    I->cfo += df;
    /* residual CFO: one phase per symbol, 0 at the LTF. The same clock / motion error stretches time by cfo / fc:
     * symbol s is early by (s - 1) * 160 * cfo / 33000 samples -> phase ramp over the subcarriers */
    for (int s = 0; s < 18; s++) for (int a = 0; a < 64; a++) {
        float p = (float)(-2.0 * RX2_PI) * (s - 1) * (0.02f * df + rx2_f(a) * 160.0f * I->cfo / 33000.0f / 128.0f), c = cosf(p), d = sinf(p);
        cf32 *y = &rx2_y[s][a]; float r = y->r * c - y->i * d; y->i = y->r * d + y->i * c; y->r = r;
    }
    float nv = 0, pw = 0;
    { float p = (float)(2.0 * RX2_PI * df * 0.02), c = cosf(p), d = sinf(p);
      for (int e = 0; e < 32; e++) { b[e].r = u[e].r * c - u[e].i * d; b[e].i = u[e].r * d + u[e].i * c; } }
    for (int a = 0; a < 64; a++) {
        b[32 + a].r = rx2_ltf[a] * rx2_y[1][a].r; b[32 + a].i = rx2_ltf[a] * rx2_y[1][a].i;
        pw += b[32 + a].r * b[32 + a].r + b[32 + a].i * b[32 + a].i;
    }
    for (int e = 0; e < 32; e++) {
        float r = b[e].r - b[32 + rx2_ev[e]].r, i = b[e].i - b[32 + rx2_ev[e]].i;
        nv += r * r + i * i;
        b[e].r *= 1.41421356f; b[e].i *= 1.41421356f;
    }
    nv /= 48.0f; pw = pw / 64.0f - nv;
    if (nv < 1e-9f) nv = 1e-9f;
    if (pw < 1e-3f * nv) pw = 1e-3f * nv;
    I->nv = nv; I->snr_db = 10.0f * log10f(pw / nv);
    int lv = 0;
    for (int k = 1; k < RX2_NLV; k++) if (fabsf(rx2_lv[k] - I->snr_db) < fabsf(rx2_lv[lv] - I->snr_db)) lv = k;
    for (int a = 0; a < 64; a++) {
        float r = 0, i = 0; const cf32 *W = rx2_wm[lv][a];
        for (int k = 0; k < 96; k++) { r += W[k].r * b[k].r - W[k].i * b[k].i; i += W[k].r * b[k].i + W[k].i * b[k].r; }
        rx2_h[a].r = r; rx2_h[a].i = i;
    }
}
/* (A) rx2_hs = rx2_h x phase of the symbol: all 8 pilots, best linear drift removed, smoothed over 7 symbols */
static void rx2_chan_phase(void)
{
    cf32 q[16], q1[16]; float bf = 0, bm = -1;
    for (int s = 0; s < 16; s++) {
        q[s].r = q[s].i = 0;
        for (int p = 0; p < 8; p++) { cf32 y = rx2_y[s + 2][rx2_pi[p]], h = rx2_h[rx2_pi[p]]; q[s].r += y.r * h.r + y.i * h.i; q[s].i += y.i * h.r - y.r * h.i; }
    }
    for (int k = -48; k <= 48; k++) {                                /* +-0.12 cycle / symbol = +-6 Hz */
        float f = 0.0025f * k, r = 0, i = 0;
        for (int s = 0; s < 16; s++) { float p = (float)(-2.0 * RX2_PI) * f * s, c = cosf(p), d = sinf(p); r += q[s].r * c - q[s].i * d; i += q[s].r * d + q[s].i * c; }
        if (r * r + i * i > bm) { bm = r * r + i * i; bf = f; }
    }
    for (int s = 0; s < 16; s++) { float p = (float)(-2.0 * RX2_PI) * bf * s, c = cosf(p), d = sinf(p); q1[s].r = q[s].r * c - q[s].i * d; q1[s].i = q[s].r * d + q[s].i * c; }
    for (int s = 0; s < 16; s++) {
        float r = 0, i = 0;
        for (int k = s - 3; k <= s + 3; k++) if (k >= 0 && k < 16) { r += q1[k].r; i += q1[k].i; }
        float m = sqrtf(r * r + i * i); if (m < 1e-9f) m = 1e-9f;
        float p = (float)(2.0 * RX2_PI) * bf * s, c = cosf(p), d = sinf(p);
        cf32 o; o.r = (r * c - i * d) / m; o.i = (r * d + i * c) / m;
        rx2_ph[s] = o;
        for (int a = 0; a < 64; a++) { cf32 h = rx2_h[a]; rx2_hs[s][a].r = h.r * o.r - h.i * o.i; rx2_hs[s][a].i = h.r * o.i + h.i * o.r; }
    }
}
/* (B) rx2_hs = rx2_h x gain, gain = Y / H at the pilots (symbols s - R .. s + R), linear between two pilots as ofdm_qpsk_demap */
static void rx2_chan_interp(int R)
{
    for (int s = 0; s < 16; s++) {
        float zr[8], zi[8], w[8];
        for (int p = 0; p < 8; p++) {
            cf32 h = rx2_h[rx2_pi[p]]; zr[p] = zi[p] = w[p] = 0;
            for (int m = s - R; m <= s + R; m++) if (m >= 0 && m < 16) {
                cf32 y = rx2_y[m + 2][rx2_pi[p]];
                zr[p] += y.r * h.r + y.i * h.i; zi[p] += y.i * h.r - y.r * h.i; w[p] += h.r * h.r + h.i * h.i;
            }
        }
        for (int a = 0; a < 64; a++) {
            int f = rx2_f(a), p = f < -20 ? 0 : f < -12 ? 1 : f < -4 ? 2 : f < 4 ? 3 : f < 12 ? 4 : f < 20 ? 5 : 6;
            int b = f - (8 * p - 28); b = b < 0 ? 0 : b > 8 ? 8 : b;
            float u = (float)(8 - b), v = (float)b, n = u * w[p] + v * w[p + 1] + 1e-12f;
            float gr = (u * zr[p] + v * zr[p + 1]) / n, gi = (u * zi[p] + v * zi[p + 1]) / n; cf32 h = rx2_h[a];
            rx2_hs[s][a].r = h.r * gr - h.i * gi; rx2_hs[s][a].i = h.r * gi + h.i * gr;
        }
    }
}
/* LLR of the 1792 channel bits, noise variance = nv x time weight x frequency weight:
 *   time     : pilot error of symbols s - 1 .. s + 1 above nv (channel changed, noise burst)
 *   frequency: error to the nearest QPSK point over the 16 symbols, only when above 2 x the median (tone, hum) */
static void rx2_soft(float nv)
{
    float e[16], ea[56], so[56], *l = rx2_llr;
    for (int s = 0; s < 16; s++) {
        e[s] = 0;
        for (int k = 0; k < 8; k++) {
            cf32 y = rx2_y[s + 2][rx2_pi[k]], h = rx2_hs[s][rx2_pi[k]];
            float r = y.r - h.r, i = y.i - h.i;
            e[s] += (r * r + i * i) / 8.0f;
        }
    }
    for (int k = 0; k < 56; k++) {
        ea[k] = 0;
        for (int s = 0; s < 16; s++) {
            cf32 y = rx2_y[s + 2][rx2_di[k]], h = rx2_hs[s][rx2_di[k]];
            float a = y.r * h.r + y.i * h.i, b = y.i * h.r - y.r * h.i, xr = a < 0 ? -0.70710678f : 0.70710678f, xi = b < 0 ? -0.70710678f : 0.70710678f;
            float r = y.r - (h.r * xr - h.i * xi), i = y.i - (h.r * xi + h.i * xr);
            ea[k] += (r * r + i * i) / 16.0f;
        }
        int j = k; while (j > 0 && so[j - 1] > ea[k]) { so[j] = so[j - 1]; j--; }
        so[j] = ea[k];
    }
    float med = 0.5f * (so[27] + so[28]) + 1e-12f;
    for (int s = 0; s < 16; s++) {
        float v = e[s], n = 1;
        if (s > 0) { v += e[s - 1]; n += 1; }
        if (s < 15) { v += e[s + 1]; n += 1; }
        v /= n; if (v < nv) v = nv;
        for (int k = 0; k < 56; k++) {
            cf32 y = rx2_y[s + 2][rx2_di[k]], h = rx2_hs[s][rx2_di[k]];
            float g = 2.82842712f / (ea[k] > 2.0f * med ? v * ea[k] / med : v);
            float a = g * (y.r * h.r + y.i * h.i), b = g * (y.i * h.r - y.r * h.i);
            *l++ = a > 120 ? 120 : a < -120 ? -120 : a; *l++ = b > 120 ? 120 : b < -120 ? -120 : b;
        }
    }
}
/* Header test after a CRC match. RX2 makes up to ~9 decoding tries per bad frame, so a 16-bit CRC alone would let
 * a wrong frame through about once in 7000. Text: seq < total, len = full except in the last frame. Test: 0xE5, 0. */
static int rx2_header_ok(int t, const u8 *q)
{
    int full = t == 1 ? FEC_TEXT_BYTES : R2_TEXT_BYTES;
    if (q[1] == TEST_MARK && q[2] == 0) return 1;
    return q[1] > 0 && q[0] < q[1] && (q[2] == full || (q[0] == q[1] - 1 && q[2] < full));
}
/* decode llr (sum of ncomb copies) as coded type t (1 FEC, 2 REP2); q = info bytes; returns 1 = CRC and header ok */
static int rx2_try(const float *llr, int t, int ncomb, u8 *q)
{
    static s16 v[1792];
    float g = 8.0f / (float)ncomb;
    for (int n = 0; n < 1792; n++) {
        float a = llr[n] * g;
        int k = (int)(a < 0 ? a - 0.5f : a + 0.5f);
        v[n] = (s16)(((whiten[n >> 3] >> (n & 7)) & 1u) ? -k : k);
    }
    if (t == 1) {
        for (int k = 0; k < FEC_CODED_BITS; k++) sv_c[k] = v[(k % 112) * 16 + k / 112];
        sv_decode(FEC_STEPS, q, FEC_INFO_BYTES);
        return crc16(q, 109) == (u16)((q[109] << 8) | q[110]) && rx2_header_ok(1, q);
    }
    for (int k = 0; k < R2_CODED_BITS; k++) sv_c[k] = (s16)(v[r2_pos[k]] + v[r2_pos[k] + 56]);
    sv_decode(R2_STEPS, q, R2_INFO_BYTES);
    return crc16(q, 53) == (u16)((q[53] << 8) | q[54]) && rx2_header_ok(2, q);
}
/* info bytes -> 1792 channel bits as transmitted (whitened) */
static void rx2_encode(int t, const u8 *q, u8 *c)
{
    int ninfo = t == 1 ? 8 * FEC_INFO_BYTES : 8 * R2_INFO_BYTES, steps = t == 1 ? FEC_STEPS : R2_STEPS;
    unsigned st = 0;
    for (int i = 0; i < steps; i++) {
        unsigned b = i < ninfo ? (unsigned)((q[i >> 3] >> (i & 7)) & 1u) : 0u, reg = (b << 6) | st;
        u8 o[2]; o[0] = fec_o0[reg]; o[1] = fec_o1[reg]; st = reg >> 1;
        for (int j = 0; j < 2; j++) {
            int k = 2 * i + j;
            if (t == 1) c[(k % 112) * 16 + k / 112] = o[j];
            else { c[r2_pos[k]] = o[j]; c[r2_pos[k] + 56] = o[j]; }
        }
    }
    for (int n = 0; n < 1792; n++) c[n] ^= (whiten[n >> 3] >> (n & 7)) & 1u;
}
/* Channel again, from the data symbols with the re-encoded bits c (no smoothing over the subcarriers).
 * R >= 15: rx2_h = mean over the frame and the LTF. R < 15: rx2_hs of symbol s = mean over symbols s - R .. s + R.
 * The phases rx2_ph of step (A) are removed before the mean. */
static void rx2_redo_channel(const u8 *c, int R)
{
    static cf32 g[16][64];
    for (int m = 0; m < 16; m++) {
        cf32 p = rx2_ph[m];
        for (int a = 0; a < 64; a++) {                               /* pilots: known value 1 */
            cf32 y = rx2_y[m + 2][a];
            g[m][a].r = y.r * p.r + y.i * p.i; g[m][a].i = y.i * p.r - y.r * p.i;
        }
        for (int k = 0; k < 56; k++) {
            const u8 *b = c + 112 * m + 2 * k; cf32 *y = &g[m][rx2_di[k]];
            float xr = b[0] ? -0.70710678f : 0.70710678f, xi = b[1] ? -0.70710678f : 0.70710678f, r = y->r * xr + y->i * xi;
            y->i = y->i * xr - y->r * xi; y->r = r;
        }
    }
    for (int a = 0; a < 64; a++) {
        if (R >= 15) {
            float r = rx2_ltf[a] * rx2_y[1][a].r, i = rx2_ltf[a] * rx2_y[1][a].i;
            for (int m = 0; m < 16; m++) { r += g[m][a].r; i += g[m][a].i; }
            rx2_h[a].r = r / 17.0f; rx2_h[a].i = i / 17.0f;
        } else for (int s = 0; s < 16; s++) {
            float r = 0, i = 0, n = 0; cf32 p = rx2_ph[s];
            for (int m = s - R; m <= s + R; m++) if (m >= 0 && m < 16) { r += g[m][a].r; i += g[m][a].i; n += 1; }
            rx2_hs[s][a].r = (r * p.r - i * p.i) / n; rx2_hs[s][a].i = (r * p.i + i * p.r) / n;
        }
    }
}
/* one frame starting at x (2880 samples). t = coded type tried in every step (1 FEC, 2 REP2), t2 = other type, step A
 * only (0 = none), nstep = 1..6. q: 111 bytes. Returns CRC ok. When all steps fail rx2_llr holds step A (for combining). */
static int rx2_frame(const cf32 *x, int t, int t2, int nstep, u8 *q, rx2_info *I)
{
    static float keep[1792]; static u8 c[1792]; static cf32 h0[64];
    u8 q0[FEC_INFO_BYTES];
    I->ntry = 0; I->how = -1; I->type = t; I->ncomb = 1;
    rx2_front(x, I);
    for (int k = 0; k < nstep; k++) {
        if (k == 0) rx2_chan_phase();                                /* A */
        else if (k <= 2) rx2_chan_interp(2 - k);                     /* B: pilots of 3 symbols, then of 1 */
        else {
            if (k == 3) { memcpy(q, q0, sizeof q0); memcpy(h0, rx2_h, sizeof h0); rx2_chan_phase(); }
            rx2_encode(t, q, c);
            if (k <= 4) { rx2_redo_channel(c, 15); rx2_chan_phase(); }   /* whole frame, twice */
            else { memcpy(rx2_h, h0, sizeof h0); rx2_chan_phase(); rx2_redo_channel(c, 2); }   /* channel that changes */
        }
        rx2_soft(I->nv); I->ntry++;
        int ok = rx2_try(rx2_llr, t, 1, q);
        if (k == 0) {
            memcpy(keep, rx2_llr, sizeof keep); memcpy(q0, q, sizeof q0);
            if (!ok && t2) { I->ntry++; if (rx2_try(rx2_llr, t2, 1, q)) { I->type = t2; I->how = 0; return 1; } }
        }
        if (ok) { I->how = k; return 1; }
    }
    memcpy(rx2_llr, keep, sizeof keep);
    return 0;
}
/* channel bits of this frame (signs of rx2_llr) that differ from the re-encoded info q: BER = result / 1792 */
static int rx2_chan_err(int t, const u8 *q)
{
    static u8 c[1792]; int e = 0;
    rx2_encode(t, q, c);
    for (int n = 0; n < 1792; n++) e += (rx2_llr[n] < 0) != c[n];
    return e;
}
/* ---- combining: a failed frame is added to the stored copy it correlates with (the same frame sent again) */
typedef struct { int n; u32 age; float llr[1792]; } rx2_ent;
static rx2_ent rx2_pool[RX2_NPOOL];
static u32 rx2_age;
static void rx2_pool_clear(void) { for (int k = 0; k < RX2_NPOOL; k++) rx2_pool[k].n = 0; }
/* rx2_llr failed alone: 1 = decoded together with earlier copies (I->ncomb = copies used), 0 = kept for later */
static int rx2_combine(int t, u8 *q, rx2_info *I)
{
    int best = -1, slot = 0; float cb = 0, a2 = 1e-9f;
    for (int n = 0; n < 1792; n++) a2 += rx2_llr[n] * rx2_llr[n];
    for (int k = 0; k < RX2_NPOOL; k++) {
        const rx2_ent *e = &rx2_pool[k]; float ab = 0, b2 = 1e-9f;
        if (e->n == 0) { slot = k; continue; }
        if (rx2_pool[slot].n && e->age < rx2_pool[slot].age) slot = k;
        for (int n = 0; n < 1792; n++) { ab += e->llr[n] * rx2_llr[n]; b2 += e->llr[n] * e->llr[n]; }
        ab /= sqrtf(a2 * b2);
        if (ab > cb) { cb = ab; best = k; }
    }
    if (best >= 0 && cb >= RX2_CMIN) {
        rx2_ent *e = &rx2_pool[best];
        for (int n = 0; n < 1792; n++) e->llr[n] += rx2_llr[n];
        e->n++; e->age = ++rx2_age; I->ncomb = e->n; I->ntry++;
        if (!rx2_try(e->llr, t, e->n, q)) return 0;
        e->n = 0; I->type = t; I->how = 0;
        return 1;
    }
    rx2_pool[slot].n = 1; rx2_pool[slot].age = ++rx2_age;
    memcpy(rx2_pool[slot].llr, rx2_llr, sizeof rx2_llr);
    return 0;
}
/* ---- stream: feed tap packets, then call rx2_next until it returns -1 */
static cf32 rx2_x[RX2_BUF];             /* after the low-pass: RX2_LP samples later than the input */
static cf32 rx2_in[2 * RX2_LP + 4096];  /* input: last 2 x RX2_LP samples of the packet before, new packet */
static int  rx2_nx, rx2_pos;            /* samples in rx2_x, next start sample to test */
static u32  rx2_base;                   /* index of rx2_x[0] since rx2_reset */
static void rx2_reset(void) { rx2_nx = rx2_pos = 0; rx2_base = 0; memset(rx2_in, 0, sizeof rx2_in); rx2_pool_clear(); }
static void rx2_push(const u32 *w, int n)                           /* w = int16 I in [15:0], Q in [31:16]; n <= 4096 */
{
    if (rx2_pos > 0) {
        memmove(rx2_x, rx2_x + rx2_pos, (size_t)(rx2_nx - rx2_pos) * sizeof(cf32));
        rx2_nx -= rx2_pos; rx2_base += (u32)rx2_pos; rx2_pos = 0;
    }
    if (rx2_nx + n > RX2_BUF) { int k = rx2_nx + n - RX2_BUF; memmove(rx2_x, rx2_x + k, (size_t)(rx2_nx - k) * sizeof(cf32)); rx2_nx -= k; rx2_base += (u32)k; }
    for (int k = 0; k < n; k++) { rx2_in[2 * RX2_LP + k].r = (float)(s16)(w[k] & 0xFFFFu); rx2_in[2 * RX2_LP + k].i = (float)(s16)(w[k] >> 16); }
    for (int k = 0; k < n; k++) {
        const cf32 *a = rx2_in + RX2_LP + k; float r = rx2_lpf[0] * a->r, i = rx2_lpf[0] * a->i;
        for (int m = 1; m <= RX2_LP; m++) { r += rx2_lpf[m] * (a[m].r + a[-m].r); i += rx2_lpf[m] * (a[m].i + a[-m].i); }
        rx2_x[rx2_nx].r = r; rx2_x[rx2_nx++].i = i;
    }
    memmove(rx2_in, rx2_in + n, 2 * RX2_LP * sizeof(cf32));
}
/* next frame in the buffer: -1 = none complete yet, 0 = found, CRC wrong, 1 = CRC ok. *start = its first sample since
 * rx2_reset, counted after the low-pass (RX2_LP = 12 samples late) */
static int rx2_next(int t, int t2, int nstep, int comb, u8 *q, rx2_info *I, u32 *start)
{
    int d1 = rx2_nx - RX2_FRAME, r = rx2_search(rx2_x, rx2_pos, d1, I);
    if (r == 0) { if (d1 > rx2_pos) rx2_pos = d1; return -1; }
    if (r == 2) { rx2_pos = I->t0; return -1; }
    *start = rx2_base + (u32)I->t0;
    int ok = rx2_frame(rx2_x + I->t0, t, t2, nstep, q, I);
    if (!ok && comb) ok = rx2_combine(t, q, I);
    rx2_pos = I->t0 + RX2_FRAME - RX2_PEAK;
    if (rx2_pos > rx2_nx) rx2_pos = rx2_nx;
    return ok;
}
/* RX2_END -------------------------------------------------------------------- */

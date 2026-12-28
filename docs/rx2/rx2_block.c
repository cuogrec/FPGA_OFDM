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
 *   8. still wrong: (C) channel tracking from symbol to symbol, in rounds with a max-log-MAP decoder (moving transducer)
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
    int how, ntry;                      /* step that worked: 0 = A, 1 / 2 = B, 3 .. 5 = decision directed, 6 .. 14 = C, -1 = none; decodes used */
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
/* Test after a CRC match. RX2 makes up to ~17 decoding tries per bad frame and the first bytes of a wrong decode are often
 * right, so the 16-bit CRC alone lets a wrong frame through about once in 10000 bad frames. A frame must also look as the
 * transmitter makes it (ofdm_fec_payloads.m, ofdm_rep2_payloads.m):
 *   test: 0xE5, 0, then the known bytes 29 k + 7
 *   text: seq < total, len = full except in the last frame, UTF-8 text without control characters (a character may be cut
 *         at either end of the frame), zeros after len */
static int rx2_header_ok(int t, const u8 *q)
{
    int full = t == 1 ? FEC_TEXT_BYTES : R2_TEXT_BYTES, len = q[2], k = 3, n = 0;
    if (q[1] == TEST_MARK && len == 0) {
        for (; k < 3 + full; k++) if (q[k] != (u8)(29 * k + 7)) return 0;
        return 1;
    }
    if (q[1] == 0 || q[0] >= q[1] || !(len == full || (q[0] == q[1] - 1 && len < full))) return 0;
    while (k < 6 && k < 3 + len && (q[k] & 0xC0) == 0x80) k++;       /* rest of a character of the frame before */
    for (; k < 3 + len; k++) {
        u8 b = q[k];
        if (n) { if ((b & 0xC0) != 0x80) return 0; n--; }
        else if (b >= 0x80) { n = (b & 0xE0) == 0xC0 ? 1 : (b & 0xF0) == 0xE0 ? 2 : (b & 0xF8) == 0xF0 ? 3 : 0; if (!n) return 0; }
        else if (b == 0x7F || (b < 0x20 && b != 9 && b != 10 && b != 13)) return 0;
    }
    for (; k < 3 + full; k++) if (q[k]) return 0;
    return 1;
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
/* ---- step (C): channel tracking, only for a frame that every step above failed to decode. When a transducer moves, the
 * paths turn against each other and the channel of the LTF is no longer valid a few symbols later (bucket 12/11: correlation
 * 0.4 .. 0.7 after 8 symbols, but 0.94 .. 0.98 between neighbours). The channel is described by at most RX2_TN taps: the
 * strong ones of a first estimate and their neighbours. Taps = random walk, followed by a Kalman filter:
 *   first pass : symbol s is decided with the channel predicted from the symbols before it (common phase from the 8
 *                pilots); the decided symbol, weighted by its reliability (soft symbol), then updates the taps
 *   rounds     : max-log-MAP decoder -> reliability of every channel bit -> soft symbols -> taps forward and backward over
 *                the frame -> channel of symbol s from all OTHER symbols -> LLR -> decoder ... until the CRC is right */
#define RX2_TI   57                     /* delays -8 .. 48 samples (-1 .. 6 ms) = samples 0 .. 56 of the FFT window */
#define RX2_TN   24                     /* taps followed at most */
#define RX2_TQ   0.2f                   /* change of a tap per symbol: 20 % of its mean power */
#define RX2_TR   8                      /* rounds */
typedef cf32 rx2_mat[RX2_TN][RX2_TN];
static int     rx2_tn, rx2_td[RX2_TN];                               /* taps in use, their delay 0 .. 56 */
static float   rx2_tp[RX2_TN];                                       /* mean power */
static cf32    rx2_th[RX2_TN], rx2_t0[RX2_TN], rx2_tf[16][RX2_TN];   /* taps: now, first estimate, forward pass */
static rx2_mat rx2_tc, rx2_t0c, rx2_tfc[16];                         /* their error covariances */
static float   rx2_al[FEC_STEPS + 1][64], rx2_post[1792];            /* decoder: forward metrics, LLR of the channel bits */
/* o[k] = sum over the 64 subcarriers of Z exp(+j 2 pi f k / 128) */
static void rx2_to_delay(const cf32 *Z, cf32 *o)
{
    memset(o, 0, 128 * sizeof *o);
    for (int a = 0; a < 64; a++) { o[rx2_f(a) & 127].r = Z[a].r; o[rx2_f(a) & 127].i = -Z[a].i; }
    rx2_fft(o);
    for (int k = 0; k < 128; k++) o[k].i = -o[k].i;
}
static void rx2_to_freq(const cf32 *h, cf32 *H)                      /* taps -> 64 subcarriers */
{
    static cf32 v[128]; memset(v, 0, sizeof v);
    for (int k = 0; k < rx2_tn; k++) v[rx2_td[k]] = h[k];
    rx2_fft(v);
    for (int a = 0; a < 64; a++) H[a] = v[rx2_f(a) & 127];
}
static void rx2_chol(cf32 *A, int n, int ld)                         /* A = L L^H in the lower triangle, rows of ld */
{
    for (int a = 0; a < n; a++) for (int b = 0; b <= a; b++) {
        const cf32 *p = A + a * ld, *q = A + b * ld; float r = p[b].r, i = p[b].i;
        for (int c = 0; c < b; c++) { r -= p[c].r * q[c].r + p[c].i * q[c].i; i -= p[c].i * q[c].r - p[c].r * q[c].i; }
        if (a == b) { A[a * ld + a].r = sqrtf(r > 1e-20f ? r : 1e-20f); A[a * ld + a].i = 0; }
        else { A[a * ld + b].r = r / q[b].r; A[a * ld + b].i = i / q[b].r; }
    }
}
static void rx2_chol_solve(const cf32 *L, int n, int ld, cf32 *x)    /* x <- (L L^H)^-1 x */
{
    for (int a = 0; a < n; a++) {
        const cf32 *p = L + a * ld; float r = x[a].r, i = x[a].i;
        for (int c = 0; c < a; c++) { r -= p[c].r * x[c].r - p[c].i * x[c].i; i -= p[c].r * x[c].i + p[c].i * x[c].r; }
        x[a].r = r / p[a].r; x[a].i = i / p[a].r;
    }
    for (int a = n - 1; a >= 0; a--) {
        const cf32 *p = L + a * ld; float r = x[a].r / p[a].r, i = x[a].i / p[a].r;
        x[a].r = r; x[a].i = i;
        for (int c = 0; c < a; c++) { x[c].r -= p[c].r * r + p[c].i * i; x[c].i -= p[c].r * i - p[c].i * r; }
    }
}
/* first estimate from preamble + LTF (mean power falls by exp(-1) per 4 samples of delay): all RX2_TI delays, then again with the
 * taps within 4 samples of a tap less than 15 dB below the largest, at most RX2_TN. Fills rx2_tn, td, tp, rx2_t0, rx2_t0c */
static void rx2_tap_init(float nv)
{
    static cf32 A[RX2_TI][RX2_TI], z[64], g[128], r[128], x[RX2_TI]; static float p[RX2_TI], e[RX2_TI], w[RX2_TI], sg[RX2_TI];
    int id[RX2_TI], n = RX2_TI; float s = 0, pw = 0, em = 0;
    for (int a = 0; a < 64; a++) {
        cf32 y = rx2_y[1][a]; z[a].r = rx2_ltf[a] * y.r; z[a].i = rx2_ltf[a] * y.i; pw += (y.r * y.r + y.i * y.i) / 64;
        r[a].r = 1; r[a].i = 0;
    }
    for (int k = 0; k < 32; k++) {                                   /* preamble: gain sqrt 2, counts twice */
        cf32 y = rx2_y[0][rx2_ev[k]], c = rx2_scv[k], *q = &z[rx2_ev[k]];
        q->r += y.r * c.r + y.i * c.i; q->i += y.i * c.r - y.r * c.i; r[rx2_ev[k]].r = 3;
    }
    rx2_to_delay(z, g); memcpy(z, r, sizeof z); rx2_to_delay(z, r);
    pw = pw - nv > 1e-3f * nv ? pw - nv : 1e-3f * nv;
    for (int k = 0; k < RX2_TI; k++) { id[k] = k; p[k] = expf(k < 8 ? (k - 8) / 2.0f : (8 - k) / 4.0f); s += p[k]; }
    for (int pass = 0; pass < 2; pass++) {                           /* (I + D G D) u = D g, h = D u, D^2 = p pw / nv */
        for (int a = 0; a < n; a++) sg[a] = sqrtf(p[id[a]] / s * pw / nv);
        for (int a = 0; a < n; a++) {
            for (int b = 0; b <= a; b++) { cf32 q = r[id[a] - id[b]]; A[a][b].r = q.r * sg[a] * sg[b] + (a == b); A[a][b].i = q.i * sg[a] * sg[b]; }
            x[a].r = g[id[a]].r * sg[a]; x[a].i = g[id[a]].i * sg[a];
        }
        rx2_chol(&A[0][0], n, RX2_TI); rx2_chol_solve(&A[0][0], n, RX2_TI, x);
        if (pass) break;
        for (int k = 0; k < RX2_TI; k++) { e[k] = (x[k].r * x[k].r + x[k].i * x[k].i) * sg[k] * sg[k]; if (e[k] > em) em = e[k]; }
        n = 0;
        for (int k = 0; k < RX2_TI; k++) {
            w[k] = 0;                                                /* weight = largest tap within 4 samples */
            for (int j = k - 4; j <= k + 4; j++) if (j >= 0 && j < RX2_TI && e[j] > w[k]) w[k] = e[j];
            if (w[k] > 0.0316f * em) n++; else w[k] = 0;
        }
        for (; n > RX2_TN; n--) { int j = -1; for (int k = 0; k < RX2_TI; k++) if (w[k] > 0 && (j < 0 || w[k] <= w[j])) j = k; w[j] = 0; }
        s = 0; n = 0;
        for (int k = 0; k < RX2_TI; k++) if (w[k] > 0) { id[n++] = k; s += p[k]; }
    }
    rx2_tn = n;
    for (int a = 0; a < n; a++) {
        rx2_td[a] = id[a]; rx2_tp[a] = p[id[a]] / s * pw; rx2_t0[a].r = x[a].r * sg[a]; rx2_t0[a].i = x[a].i * sg[a];
    }
    for (int b = 0; b < n; b++) {
        memset(x, 0, sizeof x); x[b].r = 1; rx2_chol_solve(&A[0][0], n, RX2_TI, x);
        for (int a = 0; a < n; a++) { float q = sg[a] * sg[b] * nv; rx2_t0c[a][b].r = x[a].r * q; rx2_t0c[a][b].i = x[a].i * q; }
    }
}
/* update of rx2_th, rx2_tc with symbol s. x = soft symbols, v = 1 - |x|^2 (not reliable -> noise |H|^2 v), H = channel of rx2_th.
 * With J = F^H W F = L L^H (information of the symbol): C <- C - C L (I + L^H C L)^-1 L^H C, h <- h + C F^H (weighted error) */
static void rx2_tap_update(int s, const cf32 *H, const cf32 *x, const float *v, float nv)
{
    static rx2_mat J, D, U, T; static cf32 e[64], w[64], r[128], g[128]; int n = rx2_tn;
    for (int a = 0; a < 64; a++) {
        cf32 y = rx2_y[s + 2][a], h = H[a], c = x[a]; float q = 1.0f / (nv + (h.r * h.r + h.i * h.i) * v[a]);
        w[a].r = q * (c.r * c.r + c.i * c.i); w[a].i = 0;
        e[a].r = q * (y.r * c.r + y.i * c.i) - w[a].r * h.r; e[a].i = q * (y.i * c.r - y.r * c.i) - w[a].r * h.i;
    }
    rx2_to_delay(w, r); rx2_to_delay(e, g);
    for (int a = 0; a < n; a++) for (int b = 0; b <= a; b++) J[a][b] = r[rx2_td[a] - rx2_td[b]];
    for (int a = 0; a < n; a++) J[a][a].r *= 1.00001f;
    rx2_chol(&J[0][0], n, RX2_TN);
    for (int a = 0; a < n; a++) for (int b = 0; b <= a; b++) D[b][a] = J[a][b];                                  /* D = L^T */
    for (int b = 0; b < n; b++) for (int a = 0; a < n; a++) {                                                    /* U = (C L)^T */
        const cf32 *p = rx2_tc[a], *d = D[b]; float ur = 0, ui = 0;
        for (int c = b; c < n; c++) { ur += p[c].r * d[c].r - p[c].i * d[c].i; ui += p[c].r * d[c].i + p[c].i * d[c].r; }
        U[b][a].r = ur; U[b][a].i = ui;
    }
    for (int a = 0; a < n; a++) for (int b = 0; b <= a; b++) {                                                   /* T = I + L^H C L */
        const cf32 *d = D[a], *u = U[b]; float tr = a == b, ti = 0;
        for (int c = a; c < n; c++) { tr += d[c].r * u[c].r + d[c].i * u[c].i; ti += d[c].r * u[c].i - d[c].i * u[c].r; }
        T[a][b].r = tr; T[a][b].i = ti;
    }
    rx2_chol(&T[0][0], n, RX2_TN);
    for (int b = 0; b < n; b++) {                                                                                /* C -= V V^H, V = C L T^-H */
        for (int c = 0; c < b; c++) { cf32 t = T[b][c]; for (int a = 0; a < n; a++) { U[b][a].r -= t.r * U[c][a].r + t.i * U[c][a].i; U[b][a].i -= t.r * U[c][a].i - t.i * U[c][a].r; } }
        for (int a = 0; a < n; a++) { U[b][a].r /= T[b][b].r; U[b][a].i /= T[b][b].r; }
        for (int a = 0; a < n; a++) {
            cf32 u = U[b][a], *p = rx2_tc[a]; const cf32 *c1 = U[b];
            for (int c = 0; c <= a; c++) { p[c].r -= u.r * c1[c].r + u.i * c1[c].i; p[c].i -= u.i * c1[c].r - u.r * c1[c].i; }
        }
    }
    for (int a = 0; a < n; a++) { rx2_tc[a][a].i = 0; for (int c = 0; c < a; c++) { rx2_tc[c][a].r = rx2_tc[a][c].r; rx2_tc[c][a].i = -rx2_tc[a][c].i; } }
    for (int a = 0; a < n; a++) for (int c = 0; c < n; c++) {
        cf32 p = rx2_tc[a][c], q = g[rx2_td[c]]; rx2_th[a].r += p.r * q.r - p.i * q.i; rx2_th[a].i += p.r * q.i + p.i * q.r;
    }
}
/* soft symbols x = tanh(LLR / 2) from the 112 LLR of one data symbol, v = 1 - |x|^2; pilots = 1 */
static void rx2_soft_sym(const float *l, cf32 *x, float *v)
{
    for (int k = 0; k < 8; k++) { x[rx2_pi[k]].r = 1; x[rx2_pi[k]].i = 0; v[rx2_pi[k]] = 0; }
    for (int k = 0; k < 56; k++) {
        float r = 0.70710678f * tanhf(0.5f * l[2 * k]), i = 0.70710678f * tanhf(0.5f * l[2 * k + 1]);
        x[rx2_di[k]].r = r; x[rx2_di[k]].i = i; v[rx2_di[k]] = 1 - r * r - i * i;
    }
}
/* max-log-MAP decoding of rx2_llr: rx2_post = LLR of the channel bits given the whole code word, q = info bytes, returns CRC + header ok */
static int rx2_map(int t, u8 *q)
{
    static float w[1792], la[1792]; float be[64], bn[64];
    int N = t == 1 ? FEC_STEPS : R2_STEPS, nb = t == 1 ? FEC_INFO_BYTES : R2_INFO_BYTES;
    for (int n = 0; n < 1792; n++) { float a = rx2_llr[n]; a = a > 60 ? 60 : a < -60 ? -60 : a; w[n] = ((whiten[n >> 3] >> (n & 7)) & 1u) ? -a : a; }
    for (int k = 0; k < 2 * N; k++) la[k] = 0.5f * (t == 1 ? w[(k % 112) * 16 + k / 112] : w[r2_pos[k]] + w[r2_pos[k] + 56]);
    for (int s = 0; s < 64; s++) rx2_al[0][s] = be[s] = s ? -1e6f : 0;
    for (int i = 0; i < N; i++) {
        float a = la[2 * i], b = la[2 * i + 1], g[4]; const float *m = rx2_al[i];
        g[0] = a + b; g[1] = a - b; g[2] = b - a; g[3] = -a - b;                          /* index = first bit x 2 + second bit */
        for (int ns = 0; ns < 64; ns++) {
            int u = (ns & 32) << 1, s0 = (ns & 31) << 1;
            float m0 = m[s0] + g[fec_o0[u | s0] << 1 | fec_o1[u | s0]], m1 = m[s0 | 1] + g[fec_o0[u | s0 | 1] << 1 | fec_o1[u | s0 | 1]];
            rx2_al[i + 1][ns] = m0 > m1 ? m0 : m1;
        }
    }
    memset(q, 0, (size_t)nb);
    for (int i = N - 1; i >= 0; i--) {
        float a = la[2 * i], b = la[2 * i + 1], g[4], c[4] = { -1e9f, -1e9f, -1e9f, -1e9f }, mu[2] = { -1e9f, -1e9f }, y[2];
        g[0] = a + b; g[1] = a - b; g[2] = b - a; g[3] = -a - b;
        for (int s = 0; s < 64; s++) {
            int o0 = fec_o0[s] << 1 | fec_o1[s], o1 = fec_o0[s | 64] << 1 | fec_o1[s | 64];
            float m0 = be[s >> 1] + g[o0], m1 = be[s >> 1 | 32] + g[o1], x0 = m0 + rx2_al[i][s], x1 = m1 + rx2_al[i][s];
            bn[s] = m0 > m1 ? m0 : m1;
            if (x0 > c[o0]) c[o0] = x0;
            if (x1 > c[o1]) c[o1] = x1;
            if (x0 > mu[0]) mu[0] = x0;
            if (x1 > mu[1]) mu[1] = x1;
        }
        memcpy(be, bn, sizeof be);
        y[0] = (c[0] > c[1] ? c[0] : c[1]) - (c[2] > c[3] ? c[2] : c[3]);
        y[1] = (c[0] > c[2] ? c[0] : c[2]) - (c[1] > c[3] ? c[1] : c[3]);
        for (int j = 0; j < 2; j++) {
            int k = 2 * i + j;
            if (t == 1) rx2_post[(k % 112) * 16 + k / 112] = y[j]; else rx2_post[r2_pos[k]] = rx2_post[r2_pos[k] + 56] = y[j];
        }
        if (i < 8 * nb && mu[1] > mu[0]) q[i >> 3] |= (u8)(1u << (i & 7));
    }
    for (int n = 0; n < 1792; n++) if ((whiten[n >> 3] >> (n & 7)) & 1u) rx2_post[n] = -rx2_post[n];
    return crc16(q, nb - 2) == (u16)((q[nb - 2] << 8) | q[nb - 1]) && rx2_header_ok(t, q);
}
/* step (C) for the frame in rx2_y: returns 1 = CRC and header ok (I->how = 6 first pass, 7 .. 6 + RX2_TR rounds) */
static int rx2_track(int t, u8 *q, rx2_info *I)
{
    static cf32 x[16][64], H[64], S[RX2_TN][RX2_TN], d[RX2_TN]; static float v[16][64], l[112]; u8 q1[FEC_INFO_BYTES];
    float nv = I->nv, m = 0; int n; size_t nb = t == 1 ? FEC_INFO_BYTES : R2_INFO_BYTES;
    for (int a = 0; a < 64; a++) m += (rx2_y[1][a].r * rx2_y[1][a].r + rx2_y[1][a].i * rx2_y[1][a].i) / 64;
    if (nv < 1e-3f * m) nv = 1e-3f * m;
    rx2_tap_init(nv); n = rx2_tn;
    memcpy(rx2_th, rx2_t0, sizeof rx2_th); memcpy(rx2_tc, rx2_t0c, sizeof rx2_tc);
    for (int s = 0; s < 16; s++) {                                   /* first pass */
        cf32 *h = rx2_hs[s]; float a = 0, b = 0, e = 0, ve = 0;
        for (int k = 0; k < n; k++) rx2_tc[k][k].r += RX2_TQ * rx2_tp[k];
        rx2_to_freq(rx2_th, h);
        for (int k = 0; k < 8; k++) { cf32 y = rx2_y[s + 2][rx2_pi[k]], c = h[rx2_pi[k]]; a += y.r * c.r + y.i * c.i; b += y.i * c.r - y.r * c.i; }
        m = sqrtf(a * a + b * b) + 1e-20f; a /= m; b /= m;           /* common phase */
        for (int k = 0; k < n; k++) { cf32 c = rx2_th[k]; rx2_th[k].r = c.r * a - c.i * b; rx2_th[k].i = c.r * b + c.i * a; ve += rx2_tc[k][k].r; }
        for (int k = 0; k < 64; k++) { cf32 c = h[k]; h[k].r = c.r * a - c.i * b; h[k].i = c.r * b + c.i * a; }
        for (int k = 0; k < 8; k++) { cf32 y = rx2_y[s + 2][rx2_pi[k]], c = h[rx2_pi[k]]; e += ((y.r - c.r) * (y.r - c.r) + (y.i - c.i) * (y.i - c.i)) / 8; }
        m = 2.82842712f / ((e > nv ? e : nv) + ve);
        for (int k = 0; k < 56; k++) { cf32 y = rx2_y[s + 2][rx2_di[k]], c = h[rx2_di[k]]; l[2 * k] = m * (y.r * c.r + y.i * c.i); l[2 * k + 1] = m * (y.i * c.r - y.r * c.i); }
        rx2_soft_sym(l, x[0], v[0]);
        rx2_tap_update(s, h, x[0], v[0], nv);
    }
    for (int k = 0; ; k++) {
        rx2_soft(nv); I->ntry++;
        if (rx2_map(t, q)) { I->how = 6 + k; return 1; }
        if (k == RX2_TR || (k && !memcmp(q, q1, nb))) return 0;      /* same bits as in the round before: no progress */
        memcpy(q1, q, nb);
        for (int s = 0; s < 16; s++) rx2_soft_sym(rx2_post + 112 * s, x[s], v[s]);
        memcpy(rx2_th, rx2_t0, sizeof rx2_th); memcpy(rx2_tc, rx2_t0c, sizeof rx2_tc);
        for (int s = 0; s < 16; s++) {                               /* forward: state before symbol s kept */
            for (int a = 0; a < n; a++) rx2_tc[a][a].r += RX2_TQ * rx2_tp[a];
            memcpy(rx2_tf[s], rx2_th, sizeof rx2_th); memcpy(rx2_tfc[s], rx2_tc, sizeof rx2_tc);
            rx2_to_freq(rx2_th, H); rx2_tap_update(s, H, x[s], v[s], nv);
        }
        memset(rx2_th, 0, sizeof rx2_th); memset(rx2_tc, 0, sizeof rx2_tc);
        for (int a = 0; a < n; a++) rx2_tc[a][a].r = 4 * rx2_tp[a];
        for (int s = 15; s >= 0; s--) {                              /* backward: h = hf + Cf (Cf + Cb)^-1 (hb - hf) */
            for (int a = 0; a < n; a++) rx2_tc[a][a].r += RX2_TQ * rx2_tp[a];
            for (int a = 0; a < n; a++) {
                for (int b = 0; b <= a; b++) { S[a][b].r = rx2_tfc[s][a][b].r + rx2_tc[a][b].r; S[a][b].i = rx2_tfc[s][a][b].i + rx2_tc[a][b].i; }
                d[a].r = rx2_th[a].r - rx2_tf[s][a].r; d[a].i = rx2_th[a].i - rx2_tf[s][a].i;
            }
            rx2_chol(&S[0][0], n, RX2_TN); rx2_chol_solve(&S[0][0], n, RX2_TN, d);
            for (int a = 0; a < n; a++) for (int b = 0; b < n; b++) { cf32 p = rx2_tfc[s][a][b]; rx2_tf[s][a].r += p.r * d[b].r - p.i * d[b].i; rx2_tf[s][a].i += p.r * d[b].i + p.i * d[b].r; }
            rx2_to_freq(rx2_tf[s], rx2_hs[s]);
            if (s) { rx2_to_freq(rx2_th, H); rx2_tap_update(s, H, x[s], v[s], nv); }
        }
    }
}
/* one frame starting at x (2880 samples). t = coded type tried in every step (1 FEC, 2 REP2), t2 = other type, step A
 * only (0 = none), nstep = 1..7 (7 = all, with channel tracking). q: 111 bytes. Returns CRC ok. When all steps fail
 * rx2_llr holds step A (for combining). */
static int rx2_frame(const cf32 *x, int t, int t2, int nstep, u8 *q, rx2_info *I)
{
    static float keep[1792]; static u8 c[1792]; static cf32 h0[64];
    u8 q0[FEC_INFO_BYTES];
    I->ntry = 0; I->how = -1; I->type = t; I->ncomb = 1;
    rx2_front(x, I);
    for (int k = 0; k < nstep && k < 6; k++) {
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
    if (nstep > 6 && rx2_track(t, q, I)) return 1;                   /* C */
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

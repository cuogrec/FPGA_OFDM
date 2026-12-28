/* app_sim.c -- runs sw/ofdm33_app.c on a PC: simulated registers, DMA, UART, clock, PL receiver and water.
 *
 * The app source is included unchanged (app_patched.c) except for three text changes made by the build script:
 *   1. __asm__ volatile ("mrs %0, cntpct_el0" : "=r" (cnt));  ->  cnt = sim_cnt();
 *   2. __asm__ volatile ("mrs %0, cntfrq_el0" : "=r" (frq));  ->  frq = 100000000ULL;
 *   3. #include "app_sim_cost.h" added after the line with RX2_END (app without RX2: before "static void cmd_run(void)",
 *      and rx2_block.inc = docs/rx2/rx2_block.c must be in the include path)
 * gcc -O2 -std=gnu99 -Wall -Wno-unused-function -I<dir of app_patched.c> -Istub -I. -o app_sim app_sim.c -lm
 * The PL receiver (Schmidl-Cox sync, FFT, equaliser, demap, soft output) is a C copy of the bit-exact Python model
 * sim/mc/rtl_model.py (checked: same frames, same lambda bytes on 13 recorded frames).
 * Simulated time: 5 us per register read, 87 us per printed character (115200 baud), decoder / RX2 cost: app_sim_cost.h.
 *
 * Usage: app_sim [-v] [test]          -v prints the UART output;  exit code = number of failed tests
 *        app_sim -run <keys> test|text fec|rep2 <A> <n> [gap_ms 150] [seed 1] [v 0] [tone 0] [a2 0.2] [dop 0] [d2 1]
 *            one run of the app, prints only the UART output (as a terminal log). <keys> is typed 0.2 s after power-on
 *            ('~' = Enter) and must end with g; the first frame starts at 8.0 s, the run stops 2 s after the last one.
 *            test: n known frames (seq 0..49, 0..49, ...); text: a message of 551 bytes sent n times.
 *            A: amplitude of the transmitter as in the tank on 22/12/2026, in-band SNR = 7 dB + 20 log10(A / 0.025);
 *            v: speed towards the receiver in m/s (time scale 1 + v / 1500 and CFO 22 Hz per m/s).
 *            tone: 30 kHz tone beside the band, amplitude in LSB at gain 7 (tank 24/12: up to about 10).
 *            a2, dop, d2: second path, amplitude (first = 1), Doppler against the first (Hz), delay (1 .. 15 samples of 1/8 ms):
 *            0.7 2 12 = a moving transducer, most frames need the channel tracking of app 4.4.
 *            A = 0: nothing is sent.   Example: app_sim -run akr6000~eg test rep2 0.0125 100
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <math.h>
#include <setjmp.h>
#include "xil_io.h"
#undef printf
#undef putchar
#undef main
/* ------------------------------------------------------------------ simulated clock and console */
static double sim_t;                                     /* us */
static double sim_us_lag = 12, sim_us_try = 9000;        /* RX2 cost: per tested start sample, per decode */
static jmp_buf sim_end;
static char *ulog; static size_t un, ucap;               /* UART output */
static int  sim_v;
static void hw_run(void);
static void sim_cpu(double us) { sim_t += us; hw_run(); }
static void uput(const char *s, int n)
{
    if (un + (size_t)n + 1 > ucap) { ucap = 2 * ucap + (size_t)n + 65536; ulog = realloc(ulog, ucap); }
    memcpy(ulog + un, s, (size_t)n); un += (size_t)n; ulog[un] = 0;
    if (sim_v) fwrite(s, 1, (size_t)n, stdout);
    sim_cpu(87.0 * n);
}
int sim_printf(const char *f, ...)
{
    static char b[8192]; va_list a; va_start(a, f); int n = vsnprintf(b, sizeof b, f, a); va_end(a);
    if (n > (int)sizeof b - 1) n = (int)sizeof b - 1;
    uput(b, n); return n;
}
int sim_putchar(int c) { char ch = (char)c; uput(&ch, 1); return c; }
void sim_usleep(unsigned long us) { sim_cpu((double)us); }
unsigned long long sim_cnt(void) { sim_cpu(0.2); return (unsigned long long)(sim_t * 100.0); }
void XTime_GetTime(unsigned long long *t) { *t = (unsigned long long)(sim_t * 100.0); }
/* ---- keyboard: strings sent at given times */
typedef struct { double t; char c; } kev;
static kev kq[256]; static int nkq, ikq;
static void key_at(double ms, const char *s) { for (; *s; s++) { kq[nkq].t = 1e3 * ms; kq[nkq++].c = *s; } }
unsigned XUartPs_IsReceiveData(unsigned long b) { (void)b; sim_cpu(5); return ikq < nkq && kq[ikq].t <= sim_t; }
unsigned char XUartPs_RecvByte(unsigned long b)
{
    (void)b;
    if (ikq >= nkq) longjmp(sim_end, 1);
    while (kq[ikq].t > sim_t) sim_cpu(200);
    return (unsigned char)kq[ikq++].c;
}
/* ------------------------------------------------------------------ the app */
#define printf  sim_printf
#define putchar sim_putchar
#define main    app_main
#include "app_patched.c"
#undef printf
#undef putchar
#undef main
#ifndef RX2_FRAME                                        /* app without RX2: the block is still needed as transmitter */
#include "rx2_block.inc"
#define SIM_NO_RX2 1
#endif
/* ------------------------------------------------------------------ transmitter, water, ADC */
#define NEV 4096
typedef struct { int start, type; double rms; u8 info[111]; } txf;
static txf  tx[NEV]; static int ntx, itx;
static cf32 txw[2880 + 16]; static int txw_i = -1;       /* waveform of frame txw_i after the channel */
static double sim_ppm, sim_cfo = 1.3;                    /* ADC clock against CPU clock, CFO */
static double sim_a2 = 0.2, sim_dop;                     /* second path: amplitude, Doppler against the first (Hz) */
static int    sim_d2 = 1;                                /* its delay in samples (1 .. 15) */
static double sim_mps;                                   /* m/s towards the receiver: time scale and CFO */
static double sim_tone;                                  /* 30 kHz tone beside the band (tank 24/12): amplitude in LSB at gain 7 */
typedef struct { double t0, t1, gain; } burst;           /* noise x gain (amplitude) between two times (s) */
static burst nb[8]; static int nnb;
static unsigned long long rs = 88172645463325252ULL;
static double rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return ((double)(rs >> 11) + 0.5) / 9007199254740992.0; }
static double grand(void) { return sqrt(-2.0 * log(rnd())) * cos(6.283185307179586 * rnd()); }
#define SIM_NV 22.3                                      /* real noise, |bb|^2 at gain_shift 7 (tank 22/12) */
#define SIM_RV 1.56                                      /* rounding noise of the DDC, any gain */
#define SIM_NIN 0.575                                    /* part of the noise power inside +-2 kHz */
static double snr2rms(double db) { return sqrt(pow(10, db / 10) * SIM_NIN * (SIM_NV + SIM_RV)); }   /* in-band SNR at gain 7 */
static void tx_wave(const txf *f)
{
    static cf32 v[2880], X[18][64]; static u8 cb[1792]; double p = 0;
    memset(X, 0, sizeof X);
    for (int e = 0; e < 32; e++) X[0][rx2_ev[e]] = rx2_scv[e];
    for (int a = 0; a < 64; a++) X[1][a].r = rx2_ltf[a];
    rx2_encode(f->type, f->info, cb);
    for (int s = 0; s < 16; s++) {
        for (int k = 0; k < 8; k++) X[s + 2][rx2_pi[k]].r = 1;
        for (int k = 0; k < 56; k++) {
            X[s + 2][rx2_di[k]].r = cb[112 * s + 2 * k] ? -0.70710678f : 0.70710678f;
            X[s + 2][rx2_di[k]].i = cb[112 * s + 2 * k + 1] ? -0.70710678f : 0.70710678f;
        }
    }
    for (int n = 0; n < 2880; n++) {                     /* OFDM signal at the (scaled) time t */
        double t = n * (1 + sim_mps / 1500), u, r = 0, i = 0; int s = (int)(t / 160); if (s > 17) s = 17;
        u = t - 160 * s - 32;
        for (int a = 0; a < 64; a++) { double q = 6.283185307179586 * rx2_f(a) * u / 128, c = cos(q), d = sin(q); r += X[s][a].r * c - X[s][a].i * d; i += X[s][a].r * d + X[s][a].i * c; }
        v[n].r = (float)(r / sqrt(128)); v[n].i = (float)(i / sqrt(128));
    }
    for (int n = 0; n < 2880; n++) p += v[n].r * v[n].r + v[n].i * v[n].i;
    double g = f->rms / sqrt(p / 2880) / sqrt(1.0 + sim_a2 * sim_a2 + 0.01);
    memset(txw, 0, sizeof txw);
    for (int n = 0; n < 2880; n++) {                     /* three paths: 1, sim_a2, 0.1 */
        txw[n].r += (float)(g * v[n].r); txw[n].i += (float)(g * v[n].i);
        double q = 6.283185307179586 * (0.25 + sim_dop * (f->start + n) / 8000.0), c = sim_a2 * cos(q), d = sim_a2 * sin(q);
        txw[n + sim_d2].r += (float)(g * (c * v[n].r - d * v[n].i)); txw[n + sim_d2].i += (float)(g * (c * v[n].i + d * v[n].r));
        txw[n + 5].r += (float)(-0.1 * g * v[n].r); txw[n + 5].i += (float)(-0.1 * g * v[n].i);
    }
}
static void src(int i, double *re, double *im)           /* baseband at gain_shift 7, no rounding */
{
    static const double h[6] = { 0.98413, 0.14844, -0.08968, 0.03735, -0.0048, 0.00052 };
    static double zr[8], zi[8];
    double r = 0, q = 0, a = sqrt(SIM_NV / 2), t = i / 8000.0;
    for (int k = 0; k < nnb; k++) if (t >= nb[k].t0 && t < nb[k].t1) a *= nb[k].gain;
    zr[i & 7] = a * grand(); zi[i & 7] = a * grand();
    for (int k = 0; k < 6; k++) { r += h[k] * zr[(i - k) & 7]; q += h[k] * zi[(i - k) & 7]; }
    while (itx < ntx && i >= tx[itx].start + 2880 + 16) itx++;
    if (itx < ntx && i >= tx[itx].start) {
        if (txw_i != itx) { tx_wave(&tx[itx]); txw_i = itx; }
        double p = 6.283185307179586 * (sim_cfo + sim_mps * 22) * i / 8000.0, c = cos(p), s = sin(p); cf32 w = txw[i - tx[itx].start];
        r += w.r * c - w.i * s; q += w.r * s + w.i * c;
    }
    if (sim_tone > 0) {                                  /* 29999.75 Hz, 100 Hz amplitude modulation */
        double p = 6.283185307179586 * fmod(-3000.25 * t, 1.0), m = sim_tone * (1 + 0.38 * cos(6.283185307179586 * 100 * t));
        r += m * cos(p); q += m * sin(p);
    }
    *re = r; *im = q;
}
/* ---- frames to send */
static double tx_end;                                    /* s, end of the last frame */
static void tx_frame(double t_s, int type, double rms, const u8 *b)
{
    int L = type == 1 ? 109 : 53; u16 c = crc16(b, L); txf *f = &tx[ntx++];
    f->start = (int)(t_s * 8000 + 0.5); f->type = type; f->rms = rms;
    memcpy(f->info, b, (size_t)L); f->info[L] = (u8)(c >> 8); f->info[L + 1] = (u8)c;
    tx_end = t_s + 0.36;
}
static double tx_text(double t_s, int type, int n, int rep, double gap_ms, double rms)
{
    int cap = type == 1 ? FEC_TEXT_BYTES : R2_TEXT_BYTES;
    for (int r = 0; r < rep; r++) for (int s = 0; s < n; s++) {
        u8 b[111]; memset(b, 0, sizeof b);
        b[0] = (u8)s; b[1] = (u8)n; b[2] = (u8)(s == n - 1 ? cap / 2 : cap);
        for (int k = 0; k < b[2]; k++) b[3 + k] = (u8)("etaoin shrdlu ETAOIN 0123456789,"[(s * 37 + k * k * 7 + 11 * k * (s + 3) + (k ^ (5 * s)) * 13) & 31]);
        tx_frame(t_s, type, rms, b); t_s += 0.36 + gap_ms / 1000;
    }
    return t_s;
}
static double tx_test(double t_s, int type, int n, double gap_ms, double rms)
{
    for (int s = 0; s < n; s++) {
        u8 b[111]; b[0] = (u8)(s % 50); b[1] = TEST_MARK; b[2] = 0;
        for (int k = 3; k < 111; k++) b[k] = (u8)(29 * k + 7);
        tx_frame(t_s, type, rms, b); t_s += 0.36 + gap_ms / 1000;
    }
    return t_s;
}
/* ------------------------------------------------------------------ PL */
#define RB 8192
static s16 pre[RB], pim[RB];                             /* baseband after gain_shift, 16 bit */
static int  hw_i;                                        /* samples produced */
static u32  r_cfg, r_rmin; static int pl_rev5 = 1;
static unsigned n_sync, n_demap; static s16 pl_ph;
static int  bits_lost, raw_lost;                         /* frames / samples dropped because a FIFO was full */
typedef struct { UINTPTR a; int act; u32 sr, len, n; } dmach;
static dmach db, dr;
typedef struct { u8 d[1792]; int n; } bfr;
static bfr  bq[8]; static int nbq;
static u32  rf[8192]; static u8 rfl[8192]; static int rfh, rfn, tap_cnt, tap_in;
static s64  P_r, P_i, P_R, P_qr, P_qi, b_r, b_i, b_p; static int f_st, f_below, f_d1, f_d2, f_n0, f_busy, f_soft; static s16 f_ph;
#define PG(b, k) ((k) >= 0 ? (s64)b[(k) & (RB - 1)] : 0)
static s64 labs64(s64 v) { return v < 0 ? -v : v; }
static s64 mabs(s64 x, s64 y) { x = labs64(x); y = labs64(y); return x > y ? x + (y >> 1) : y + (x >> 1); }
static s64 sxw(s64 x, int w) { x &= ((s64)1 << w) - 1; return (x >> (w - 1)) ? x - ((s64)1 << w) : x; }
static int msbi(s64 v) { int n = 0; while (v > 1) { v >>= 1; n++; } return n; }
static s64 sat16s(s64 v, int s) { s64 t = v >> s; return t > 32767 ? 32767 : t < -32767 ? -32767 : t; }
static void pl_fft(double *r, double *i)
{
    for (int a = 0; a < 128; a++) { int b = rx2_rev[a]; if (b > a) { double t = r[a]; r[a] = r[b]; r[b] = t; t = i[a]; i[a] = i[b]; i[b] = t; } }
    for (int m = 2; m <= 128; m <<= 1) for (int s = 0; s < 128; s += m) for (int k = 0; k < m / 2; k++) {
        double p = 6.283185307179586 * k / m, wr = cos(p), wi = -sin(p); int x = s + k, y = x + m / 2;
        double tr = r[y] * wr - i[y] * wi, ti = r[y] * wi + i[y] * wr; r[y] = r[x] - tr; i[y] = i[x] - ti; r[x] += tr; i[x] += ti;
    }
}
static void pl_demod(int n0, s16 phi, s8 *lam)           /* rtl_model.py: rotate, FFT, equaliser, demap 'nrmf' */
{
    static const int PIL[8] = { -28, -20, -12, -4, 4, 12, 20, 28 };
    const unsigned long long LB = 0xE78B72904CE8FBC1ULL;
    s64 inc = sxw(-((s64)phi * 4), 22), Hr[64], Hi[64]; int sh = 0, mf = 0, o = 0;
    for (int s = 0; s < 17; s++) {
        double xr[128], xi[128]; s64 Yr[64], Yi[64], Zr[64], Zi[64];
        for (int i = 0; i < 128; i++) {
            int oo = 160 * (s + 1) + i; s64 vr = PG(pre, n0 + oo), vi = PG(pim, n0 + oo);
            vr = vr > 8191 ? 8191 : vr < -8191 ? -8191 : vr; vi = vi > 8191 ? 8191 : vi < -8191 ? -8191 : vi;
            s64 ph = sxw(sxw((s64)oo * inc, 34) >> 8, 14); double th = (double)ph / 8192.0 * 3.14159265358979323846, c = cos(th), q = sin(th);
            xr[i] = floor((double)vr * c - (double)vi * q); xi[i] = floor((double)vr * q + (double)vi * c);
        }
        pl_fft(xr, xi);
        for (int a = 0; a < 64; a++) { int k = a < 32 ? a + 1 : a + 64; Yr[a] = (s64)nearbyint(xr[k]); Yi[a] = (s64)nearbyint(xi[k]); }
        if (s == 0) {
            s64 mx = 0;
            for (int a = 0; a < 64; a++) {
                int k = a < 32 ? a + 1 : a + 64, j = k <= 32 ? k + 31 : k - 96, neg = (int)((LB >> j) & 1);
                Hr[a] = neg ? -Yr[a] : Yr[a]; Hi[a] = neg ? -Yi[a] : Yi[a];
                if (labs64(Yr[a]) > mx) mx = labs64(Yr[a]);
                if (labs64(Yi[a]) > mx) mx = labs64(Yi[a]);
            }
            sh = msbi(mx) > 13 ? msbi(mx) - 13 : 0; continue;
        }
        for (int a = 0; a < 64; a++) {
            s64 ar = sat16s(Yr[a], sh), ai = sat16s(Yi[a], sh), br = sat16s(Hr[a], sh), bi = sat16s(-Hi[a], sh);
            Zr[a] = (ar * br - ai * bi) >> 9; Zi[a] = (ar * bi + ai * br) >> 9;
        }
        s64 pm = 0;
        for (int p = 0; p < 8; p++) { int a = PIL[p] > 0 ? PIL[p] - 1 : PIL[p] + 64; if (labs64(Zr[a]) > pm) pm = labs64(Zr[a]); if (labs64(Zi[a]) > pm) pm = labs64(Zi[a]); }
        int m = msbi(pm), psh = m > 12 ? m - 12 : 0; if (s == 1) mf = m;
        int S0 = 2 * mf - psh + 16 - 24; if (S0 < 0) S0 = 0;
        for (int f = -32; f <= 32; f++) {
            if (f == 0 || (f < 0 ? -f : f) % 8 == 4) continue;
            int fa = f < -20 ? -28 : f < -12 ? -20 : f < -4 ? -12 : f < 4 ? -4 : f < 12 ? 4 : f < 20 ? 12 : 20, wb = f - fa;
            wb = wb < 0 ? 0 : wb > 8 ? 8 : wb; int wa = 8 - wb, fb = fa + 8;
            int ia = fa > 0 ? fa - 1 : fa + 64, ib = fb > 0 ? fb - 1 : fb + 64, x = f > 0 ? f - 1 : f + 64;
            s64 Cr = (s16)(((Zr[ia] >> psh) * wa + (Zr[ib] >> psh) * wb) >> 3), Ci = (s16)(((Zi[ia] >> psh) * wa + (Zi[ib] >> psh) * wb) >> 3);
            s64 d0 = (Zr[x] * Cr + Zi[x] * Ci) >> S0, d1 = (Zi[x] * Cr - Zr[x] * Ci) >> S0;
            lam[o++] = (s8)(d0 > 127 ? 127 : d0 < -127 ? -127 : d0); lam[o++] = (s8)(d1 > 127 ? 127 : d1 < -127 ? -127 : d1);
        }
    }
}
static void db_serve(void)
{
    if (!db.act || nbq == 0) return;
    memcpy((void *)db.a, bq[0].d, (size_t)bq[0].n); db.len = (u32)bq[0].n; db.sr |= SR_IOC | SR_IDLE; db.act = 0;
    nbq--; memmove(bq, bq + 1, (size_t)nbq * sizeof bq[0]);
}
static void pl_frame(void)                               /* last sample of the frame is in */
{
    s8 lam[1792]; int w = 0;
    pl_demod(f_n0, f_ph, lam); n_sync++;
    for (int k = 0; k < nbq; k++) w += bq[k].n / 4;
    if (nbq < 8 && w + (f_soft ? 448 : 56) <= 1024) {
        bfr *b = &bq[nbq++];
        if (f_soft) { memcpy(b->d, lam, 1792); b->n = 1792; }
        else { memset(b->d, 0, 224); for (int n = 0; n < 1792; n++) b->d[n >> 3] |= (u8)((lam[n] < 0) << (n & 7)); b->n = 224; }
        n_demap++;
    } else bits_lost++;
    db_serve();
}
static void pl_sample(int k)                             /* ofdm_sync_sc, one sample */
{
    s64 br = PG(pre, k), bi = PG(pim, k), ar = PG(pre, k - 64), ai = PG(pim, k - 64), cr = PG(pre, k - 128), ci = PG(pim, k - 128);
    s64 er = PG(pre, k - 32), ei = PG(pim, k - 32), fr = PG(pre, k - 96), fi = PG(pim, k - 96);
    P_r += (ar * br + ai * bi) - (cr * ar + ci * ai); P_i += (ar * bi - ai * br) - (cr * ai - ci * ar); P_R += (br * br + bi * bi) - (cr * cr + ci * ci);
    P_qr += (er * br + ei * bi) - (fr * ar + fi * ai); P_qi += (er * bi - ei * br) - (fr * ai - fi * ar);
    if (f_busy) {                                        /* output of a frame: LTF + 16 data symbols */
        if (k == f_n0 + 160 + 128) f_soft = pl_rev5 && (r_cfg >> 7 & 1);
        if (k >= f_n0 + 160 * 17 + 127 + 8) { pl_frame(); f_busy = 0; f_st = 0; f_below = 0; }
        return;
    }
    s64 pa = mabs(P_r, P_i), qa = mabs(P_qr, P_qi); int en = r_cfg >> 5 & 1, md = k - 127;
    int ab = pa * 512 >= P_R * (s64)(r_cfg >> 8 & 255) && P_R >= (s64)(s32)r_rmin && P_R > 0 && ((r_cfg >> 27 & 1) || qa * 8 < pa * 5);
    if (f_st == 0) { if (ab || !en) f_below = 0; else if (f_below == 15) { f_below = 0; f_st = 1; } else f_below++; }
    else if (f_st == 1) { if (ab && en) { f_d1 = f_d2 = md; f_below = 0; b_r = P_r; b_i = P_i; b_p = pa; f_st = 2; } }
    else {
        int old = f_below;
        if (ab) { f_d2 = md; f_below = 0; if (pa > b_p) { b_r = P_r; b_i = P_i; b_p = pa; } } else f_below++;
        if (md - f_d1 > 256) { f_st = 0; f_below = 0; }
        else if (!ab && old == 15) {
            f_n0 = ((f_d1 + f_d2) >> 1) + 8 + (int)(s8)(r_cfg >> 16 & 255);
            s64 x = b_r, y = b_i; while (x > 8191 || x < -8191 || y > 8191 || y < -8191) { x >>= 1; y >>= 1; }
            f_ph = (s16)(atan2((double)y, (double)x) / 3.14159265358979323846 * 8192.0); pl_ph = f_ph; f_busy = 1;
        }
    }
}
static void dr_serve(void)
{
    while (dr.act && rfn > 0) {
        ((u32 *)dr.a)[dr.n++] = rf[rfh]; int last = rfl[rfh]; rfh = (rfh + 1) & 8191; rfn--;
        if (last || 4 * dr.n >= dr.len) { dr.len = 4 * dr.n; dr.sr |= SR_IOC | SR_IDLE; dr.act = 0; }
    }
}
static void hw_sample(int i)
{
    double r, q, g = pow(2.0, (double)(r_cfg & 15) - 7.0), a = sqrt(SIM_RV / 2);
    src(i, &r, &q); r = r * g + a * grand(); q = q * g + a * grand();
    r = r > 2048 * 1.4 ? 2048 * 1.4 : r < -2048 * 1.4 ? -2048 * 1.4 : r; q = q > 2048 * 1.4 ? 2048 * 1.4 : q < -2048 * 1.4 ? -2048 * 1.4 : q;
    pre[i & (RB - 1)] = (s16)nearbyint(r); pim[i & (RB - 1)] = (s16)nearbyint(q);
    pl_sample(i);
    if (tap_in || (r_cfg >> 6 & 1)) {
        dr_serve();
        if (rfn >= 8192) raw_lost++;
        else {
            int e = (rfh + rfn++) & 8191; rf[e] = (u32)(u16)pre[i & (RB - 1)] | (u32)(u16)pim[i & (RB - 1)] << 16;
            rfl[e] = tap_cnt == 4095; tap_cnt = (tap_cnt + 1) & 4095; tap_in = tap_cnt != 0; dr_serve();
        }
    }
}
static void hw_run(void) { while (hw_i / 8000.0 * 1e6 * (1 + sim_ppm * 1e-6) <= sim_t) hw_sample(hw_i++); }
static dmach *dma_of(UINTPTR a) { return (a & ~(UINTPTR)0xFFFF) == DMA_BITS ? &db : &dr; }
u32 Xil_In32(UINTPTR a)
{
    sim_cpu(5);
    if (a == GPIO_STAT + GPIO_DATA) return (n_sync & 0xFFFF) | (u32)(u16)pl_ph << 16;
    if (a == GPIO_STAT + GPIO2_DATA) return (n_demap & 0x7FFF) | (pl_rev5 && (r_cfg >> 7 & 1) ? 0x8000u : 0u);
    if (a == I2S_BASE + I2S_CTRL) return 9;
    if (a == DMA_BITS + S2MM_SR || a == DMA_RAW + S2MM_SR) return dma_of(a)->sr;
    if (a == DMA_BITS + S2MM_LEN || a == DMA_RAW + S2MM_LEN) return dma_of(a)->len;
    return 0;
}
void Xil_Out32(UINTPTR a, u32 v)
{
    sim_cpu(0.2);
    if (a == GPIO_CFG + GPIO_DATA) { r_cfg = v; return; }
    if (a == GPIO_CFG + GPIO2_DATA) { r_rmin = v; return; }
    if ((a & ~(UINTPTR)0xFFFF) != DMA_BITS && (a & ~(UINTPTR)0xFFFF) != DMA_RAW) return;
    dmach *d = dma_of(a);
    switch (a & 0xFFFF) {
        case S2MM_CR:  if (v & 4) { d->act = 0; d->sr = 1; d->n = 0; } break;
        case S2MM_SR:  d->sr &= ~(v & SR_IOC); break;
        case S2MM_DA:  d->a = (d->a & ~(UINTPTR)0xFFFFFFFFu) | v; break;
        case S2MM_DAH: d->a = (d->a & (UINTPTR)0xFFFFFFFFu) | (UINTPTR)((u64)v << 32); break;
        case S2MM_LEN: d->len = v; d->n = 0; d->act = 1; d->sr &= ~SR_IDLE; if (d == &db) db_serve(); else dr_serve(); break;
        default: break;
    }
}
/* ------------------------------------------------------------------ tests */
static int nfail, ntest;
static int count(const char *s) { int n = 0; const char *p = ulog; if (!p) return 0; while ((p = strstr(p, s)) != 0) { n++; p += strlen(s); } return n; }
static const char *last(const char *s) { const char *p = ulog, *q = 0; while (p && (p = strstr(p, s)) != 0) { q = p; p += strlen(s); } return q; }
static double num(const char *line, const char *key) { const char *p = last(line); if (!p) return NAN; const char *e = strchr(p, '\n'); p = strstr(p, key); if (!p || (e && p > e)) return NAN; return atof(p + strlen(key)); }
static void check(int ok, const char *f, ...)
{
    char b[256]; va_list a; va_start(a, f); vsnprintf(b, sizeof b, f, a); va_end(a);
    printf("   %-4s %s\n", ok ? "ok" : "FAIL", b); nfail += !ok;
}
/* everything back to power-on; the app's static data are initialised again by restarting the program (see main) */
static void run_app(void) { if (!setjmp(sim_end)) app_main(); }
static int rx2_lines(void) { int n = 0; const char *p = ulog; while ((p = strstr(p, "[OK ]")) != 0) { const char *e = strchr(p, '\n'), *q = strstr(p, "  rx2"); if (q && q < e) n++; p += 5; } return n; }
static void summary(void)
{
    const char *k[] = { "stopped:", "rx2:", "level:", "test:" };
    for (int i = 0; i < 4; i++) { const char *p = last(k[i]); if (p) printf("        | %.*s\n", (int)strcspn(p, "\r\n"), p); }
    printf("        | simulated %.0f s, FIFO full: %d frames, %d raw samples\n", sim_t * 1e-6, bits_lost, raw_lost);
}
#include "app_sim_tests.h"
static int one_run(int n, char **v)                      /* app_sim -run ... */
{
    if (n < 5) { printf("usage: app_sim -run <keys> test|text fec|rep2 <A> <n> [gap_ms] [seed] [v] [tone] [a2] [dop] [d2]\n"); return 99; }
    sim_mps = n > 7 ? atof(v[7]) : 0; sim_tone = n > 8 ? atof(v[8]) : 0;
    if (n > 9) sim_a2 = atof(v[9]);
    if (n > 10) sim_dop = atof(v[10]);
    if (n > 11 && atoi(v[11]) >= 1 && atoi(v[11]) <= 15) sim_d2 = atoi(v[11]);
    int text = !strcmp(v[1], "text"), type = !strcmp(v[2], "rep2") ? 2 : 1, cnt = atoi(v[4]); char k[256];
    double A = atof(v[3]), gap = n > 5 ? atof(v[5]) : 150, rms = A > 0 ? snr2rms(7 + 20 * log10(A / 0.025)) : 0, e;
    for (unsigned i = 0, c = n > 6 ? (unsigned)atoi(v[6]) : 1u; i < 20 * c; i++) rnd();
    make_whiten(); fec_init(); rep2_init(); rx2_init();
    snprintf(k, sizeof k, "%s", v[0]);
    for (char *p = k; *p; p++) if (*p == '~') *p = '\r';
    if (text) {
        int cap = type == 1 ? FEC_TEXT_BYTES : R2_TEXT_BYTES;
        e = tx_text(8, type, (551 + cap - 1) / cap, cnt, gap, rms);
    } else e = tx_test(8, type, cnt, gap, rms);
    for (int i = 0; i < ntx; i++) tx[i].start = 64000 + (int)((tx[i].start - 64000) / (1 + sim_mps / 1500) + 0.5);   /* frame period too */
    if (ntx > NEV - 64 || rms <= 0) { if (rms <= 0) ntx = 0; else { printf("too many frames\n"); return 99; } }
    key_at(200, k); key_at(1000 * e + 2000, "x");
    sim_v = 1; run_app();
    return 0;
}
int main(int argc, char **argv)
{
    int a = 1;
    if (a < argc && !strcmp(argv[a], "-run")) return one_run(argc - 2, argv + 2);
    if (a < argc && !strcmp(argv[a], "-v")) { sim_v = 1; a++; }
    if (a < argc) {                                      /* one test per process: static data of the app start clean */
        for (int k = 0; k < NTESTS; k++) if (!strcmp(argv[a], tests[k].name)) {
            printf("%s: %s\n", tests[k].name, tests[k].what);
            make_whiten(); fec_init(); rep2_init(); rx2_init();
            tests[k].f(); summary(); return nfail;
        }
        printf("unknown test %s\n", argv[a]); return 99;
    }
    int bad = 0;
    for (int k = 0; k < NTESTS; k++) {
        char c[1024]; snprintf(c, sizeof c, "\"%s\" %s%s", argv[0], sim_v ? "-v " : "", tests[k].name);
        fflush(stdout); int r = system(c); bad += r != 0; ntest++;
    }
    printf("==> app_sim: %d of %d tests passed\n", ntest - bad, ntest);
    return bad;
}

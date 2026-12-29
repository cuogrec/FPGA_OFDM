/* rx2_mc.c -- Monte Carlo of the second receiver (RX2 block of sw/ofdm33_app.c) on a PC, tables of docs/rx2/SIM_RX2.md (block 4).
 *
 * Build like rx2_host.c: fec_block.inc and rx2_block.inc extracted from sw/ofdm33_app.c into the build folder, then
 *   gcc -O3 -march=native -o rx2_mc rx2_mc.c -lm
 *
 * rx2_mc sim <xo|ho|be> <v m/s> <snr dB> <frames> <seed> <type 1 FEC | 2 REP2> [text 0|1]
 *     simulated channel; every path has its own delay, phase and Doppler (time scale and carrier). v = 0: standing still.
 *       xo: 24 paths, exponential delays (0.9 ms, up to 3.2 ms)    ho: lake, 8 paths, the late ones at 3.3, 4.8, 8.3 ms
 *       be: tank, one strong path + 7 weak ones within 0.5 ms      Doppler of a path: -v .. +v (first path of ho, be: 0.5 v .. v)
 *     transmitter: envelope clipped 7 dB above its rms value. Test frames (seq 0 .. 249), text 1: UTF-8 text frames.
 * rx2_mc rec <dump.txt | dump.bin> <snr dB> <repeats> <seed> <type>
 *     recorded frames + Gaussian noise (snr >= 90: no noise added); test frames only.
 * rx2_mc spd <repeats> <seed> <type> <cfo0 Hz> <snr,snr,...> <dump.bin> [dump.bin ...]
 *     recorded frames of a moving probe + noise, sorted by the real speed of the probe in that frame: |cfo - cfo0| / 22 Hz
 *     per m/s, cfo0 = CFO with both probes at rest. Here the SNR counts the noise that is already in the recording (measured
 *     in the pauses between the frames). Used for docs/MEAS_20261229_RX2.md.
 * SNR = signal / noise per subcarrier = in the 4 kHz band. Output: right frames without (nstep 6, app 4.3) and with channel
 * tracking (nstep 7), frames that passed the CRC but are wrong, and how many frames needed 0, 1, 2 ... tracking rounds. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <math.h>
typedef uint8_t  u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef int8_t   s8;
typedef int16_t  s16;
typedef int32_t  s32;
#define FRAME_BYTES 224
#define FRAME_BITS  1792
#define TEST_MARK   0xE5
#define RAW_PKT     4096
static int popcount8(u8 v) { int n = 0; while (v) { n += v & 1; v >>= 1; } return n; }
#include "fec_block.inc"
#include "rx2_block.inc"

#define UP  16                                           /* samples per 8 kHz sample of the transmitted waveform */
#define PI2 6.283185307179586
static unsigned long long rs = 88172645463325252ULL;
static double rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return ((double)(rs >> 11) + 0.5) / 9007199254740992.0; }
static double gauss(void)
{
    static int have; static double b;
    if (have) { have = 0; return b; }
    double r = sqrt(-2 * log(rnd())), p = PI2 * rnd(); b = r * sin(p); have = 1;
    return r * cos(p);
}
static void seed(int s) { rs ^= (unsigned long long)s * 0x9E3779B97F4A7C15ULL; for (int k = 0; k < 20; k++) rnd(); }
/* ---- frames */
static const char *TEXT = "H\xE1\xBB\x87 th\xE1\xBB\x91ng truy\xE1\xBB\x81n tin d\xC6\xB0\xE1\xBB\x9Bi n\xC6\xB0\xE1\xBB\x9B""c, OFDM 33 kHz, MATLAB, ZCU104. Underwater acoustic link "
    "test 0123456789: the quick brown fox jumps over the lazy dog; k\xE1\xBA\xBFt qu\xE1\xBA\xA3 \xC4\x91o \xE1\xBB\x9F b\xE1\xBB\x83. ";
static void info(int k, int t, int text, u8 *q)
{
    int full = t == 1 ? FEC_TEXT_BYTES : R2_TEXT_BYTES, L = (int)strlen(TEXT); memset(q, 0, FEC_INFO_BYTES);
    if (text) { q[0] = (u8)(k % 12); q[1] = 12; q[2] = (u8)(q[0] == 11 ? full / 2 : full); for (int i = 0; i < q[2]; i++) q[3 + i] = (u8)TEXT[(k * full + i) % L]; }
    else { q[0] = (u8)(k % 250); q[1] = TEST_MARK; for (int i = 3; i < 3 + full; i++) q[i] = (u8)(29 * i + 7); }
    u16 c = crc16(q, 3 + full); q[3 + full] = (u8)(c >> 8); q[4 + full] = (u8)c;
}
static cf32 up[2880 * UP + 1], et[128 * UP];
static void wave(const u8 *q, int t)                     /* one frame at UP x 8 kHz, clipped */
{
    static cf32 X[18][64]; static u8 cb[1792]; double p = 0;
    memset(X, 0, sizeof X);
    for (int e = 0; e < 32; e++) X[0][rx2_ev[e]] = rx2_scv[e];
    for (int a = 0; a < 64; a++) X[1][a].r = rx2_ltf[a];
    rx2_encode(t, q, cb);
    for (int s = 0; s < 16; s++) {
        for (int k = 0; k < 8; k++) X[s + 2][rx2_pi[k]].r = 1;
        for (int k = 0; k < 56; k++) {
            X[s + 2][rx2_di[k]].r = cb[112 * s + 2 * k] ? -0.70710678f : 0.70710678f;
            X[s + 2][rx2_di[k]].i = cb[112 * s + 2 * k + 1] ? -0.70710678f : 0.70710678f;
        }
    }
    for (int s = 0; s < 18; s++) for (int n = 0; n < 160 * UP; n++) {
        int u = (n + 96 * UP) % (128 * UP); float r = 0, i = 0;
        for (int a = 0; a < 64; a++) { cf32 w = et[(rx2_f(a) + 128 * UP) * u % (128 * UP)]; r += X[s][a].r * w.r - X[s][a].i * w.i; i += X[s][a].r * w.i + X[s][a].i * w.r; }
        cf32 *o = &up[160 * UP * s + n]; o->r = r / sqrtf(128); o->i = i / sqrtf(128); p += o->r * o->r + o->i * o->i;
    }
    up[2880 * UP] = up[2880 * UP - 1];
    double A = sqrt(p / (2880 * UP) * pow(10, 0.7));
    for (int n = 0; n <= 2880 * UP; n++) { double m = hypot(up[n].r, up[n].i); if (m > A) { up[n].r *= (float)(A / m); up[n].i *= (float)(A / m); } }
}
/* ---- channel */
static int np; static double tau[24], ar[24], ai[24], fd[24];
static void channel(const char *kind, double v)
{
    static const double hd[8] = { 0, 0, 0, 0, 3.3, 4.8, 8.3, 0 }, ha[8] = { 1, 0, 0, 0, 0.25, 0.05, 0.05, 0.2 };
    double e = 0, f1 = v * 33000 / 1480; int xo = !strcmp(kind, "xo"), be = !strcmp(kind, "be");
    np = xo ? 24 : 8;
    for (int i = 0; i < np; i++) {
        if (xo) {
            tau[i] = -7.2 * log(rnd()); if (tau[i] > 25.6) tau[i] = 25.6;
            double a = exp(-tau[i] / 14.4); ar[i] = a * gauss(); ai[i] = a * gauss(); fd[i] = (2 * rnd() - 1) * f1;
        } else {
            double p = PI2 * rnd(), a;
            if (be) { tau[i] = i ? 8 * (0.05 + 0.45 * rnd()) : 0; a = i ? 0.245 * sqrt(-2 * log(rnd())) : 1; }
            else { tau[i] = 8 * (i == 0 ? 0 : i < 4 ? 0.8 * rnd() : i == 7 ? 1 + 2 * rnd() : hd[i]); a = i && i < 4 ? 0.35 * sqrt(-2 * log(rnd())) : ha[i]; }
            ar[i] = a * cos(p); ai[i] = a * sin(p); fd[i] = (i ? 2 * rnd() - 1 : (rnd() < 0.5 ? -1 : 1) * (0.5 + 0.5 * rnd())) * f1;
        }
        e += ar[i] * ar[i] + ai[i] * ai[i];
    }
    for (int i = 0; i < np; i++) { ar[i] /= sqrt(e); ai[i] /= sqrt(e); }
}
/* ---- result of one frame */
static int nall, nfound, nold, ntrk, nbad_old, nbad_trk, hist[RX2_TR + 1];
static void score(int r, const rx2_info *I, const u8 *q, const u8 *m, int t)
{
    nfound++;
    if (!r) return;
    int ok = I->type == t && !memcmp(q, m, t == 1 ? FEC_INFO_BYTES : R2_INFO_BYTES);
    if (I->how < 6) { if (ok) nold++; else nbad_old++; }
    else if (ok) { ntrk++; hist[I->how - 6]++; } else nbad_trk++;
}
/* ---- recorded frames */
static cf32 x[1 << 20], y[RX2_FRAME]; static int fs[1000]; static float fc[1000];
static int load(const char *path)                        /* finds the frames once, on the filtered samples; returns how many */
{
    static u32 w[1 << 20]; char l[256]; int n = 0, nx = 0, nf = 0, on = 0, i, j; rx2_info I;
    const char *ext = strrchr(path, '.'); FILE *f = fopen(path, "rb");
    if (!f) { fprintf(stderr, "cannot open %s\n", path); exit(2); }
    if (ext && !strcmp(ext, ".bin")) n = (int)fread(w, 4, 1 << 20, f);
    else while (fgets(l, sizeof l, f)) {
        if (!strncmp(l, "RAW_BEGIN", 9)) { on = 1; n = 0; } else if (!strncmp(l, "RAW_END", 7)) on = 0;
        else if (on && n < 1 << 20 && sscanf(l, "%d,%d", &i, &j) == 2) w[n++] = (u32)(u16)(s16)i | (u32)(u16)(s16)j << 16;
    }
    fclose(f); rx2_reset();
    for (int p = 0; p < n; p += RAW_PKT) {
        int c = n - p < RAW_PKT ? n - p : RAW_PKT; rx2_push(w + p, c);
        memcpy(x + nx, rx2_x + rx2_nx - c, (size_t)c * sizeof *x); nx += c;
        for (;;) {
            int d1 = rx2_nx - RX2_FRAME, r = rx2_search(rx2_x, rx2_pos, d1, &I);
            if (r == 0) { if (d1 > rx2_pos) rx2_pos = d1; break; }
            if (r == 2) { rx2_pos = I.t0; break; }
            if (nf < 1000) { fs[nf] = (int)rx2_base + I.t0; fc[nf++] = I.cfo; }
            rx2_pos = I.t0 + RX2_FRAME - RX2_PEAK; if (rx2_pos > rx2_nx) rx2_pos = rx2_nx;
        }
    }
    return nf;
}
static double power(const cf32 *a, int n) { double p = 0; for (int k = 0; k < n; k++) p += (a[k].r * a[k].r + a[k].i * a[k].i) / n; return p; }
static double pause_noise(int nf)                        /* median power of the pauses, without the first 63 ms (echoes) */
{
    static double g[1000]; int n = 0;
    for (int k = 0; k + 1 < nf; k++) {
        int a = fs[k] + RX2_FRAME + 500, b = fs[k + 1] - 60; if (b - a < 100 || b - a > 2000) continue;
        double p = power(x + a, b - a); int j = n++; while (j > 0 && g[j - 1] > p) { g[j] = g[j - 1]; j--; } g[j] = p;
    }
    return n ? g[n / 2] : 0;
}
int main(int argc, char **argv)
{
    static u32 w[4096]; u8 q[FEC_INFO_BYTES], m[FEC_INFO_BYTES]; rx2_info I;
    if (argc < 7 || ((!strcmp(argv[1], "sim") || !strcmp(argv[1], "spd")) && argc < 8)) { fprintf(stderr, "usage: see the head of rx2_mc.c\n"); return 2; }
    make_whiten(); fec_init(); rep2_init(); rx2_init(); rx2_reset();
    for (int k = 0; k < 128 * UP; k++) { et[k].r = (float)cos(PI2 * k / (128 * UP)); et[k].i = (float)sin(PI2 * k / (128 * UP)); }
    if (!strcmp(argv[1], "sim")) {
        double v = atof(argv[3]), snr = atof(argv[4]), sg = 100 * sqrt(0.5 * pow(10, -snr / 10)); int n = atoi(argv[5]), t = atoi(argv[7]), text = argc > 8 ? atoi(argv[8]) : 0;
        seed(atoi(argv[6]));
        for (int k = 0; k < n; k++) {
            info(k, t, text, m); wave(m, t); channel(argv[2], v);
            double t0 = 250 + 300 * rnd();
            for (int i = 0; i < 4096; i++) {
                double r = 0, j = 0;
                for (int a = 0; a < np; a++) {
                    double u = ((i - t0) * (1 + fd[a] / 33000) - tau[a]) * UP; if (u < 0 || u >= 2880 * UP) continue;
                    int b = (int)u; double g = u - b, x = up[b].r * (1 - g) + up[b + 1].r * g, y = up[b].i * (1 - g) + up[b + 1].i * g;
                    double p = PI2 * fd[a] * (i - t0) / 8000, c = cos(p), s = sin(p), hr = ar[a] * c - ai[a] * s, hi = ar[a] * s + ai[a] * c;
                    r += x * hr - y * hi; j += x * hi + y * hr;
                }
                r = 100 * r + sg * gauss(); j = 100 * j + sg * gauss();
                w[i] = (u32)(u16)(s16)lrint(r) | (u32)(u16)(s16)lrint(j) << 16;
            }
            u32 st; memset(&I, 0, sizeof I); rx2_reset(); rx2_push(w, 4096); nall++;
            int r = rx2_next(t, 3 - t, 7, 0, q, &I, &st);
            if (r >= 0) score(r, &I, q, m, t);
        }
    } else if (!strcmp(argv[1], "spd")) {
        enum { NB = 5, NS = 12 }; static const int lim[NB + 1] = { 0, 10, 20, 30, 45, 1000 };     /* cm/s */
        static long nt[NB + 1][NS], no[NB + 1][NS], nr[NB + 1][NS]; int cnt[NB + 1] = { 0 }, ns = 0, reps = atoi(argv[2]), t = atoi(argv[4]);
        double sn[NS], cfo0 = atof(argv[5]), h2 = rx2_lpf[0] * rx2_lpf[0]; long bad = 0;
        for (int k = 1; k <= RX2_LP; k++) h2 += 2 * rx2_lpf[k] * rx2_lpf[k];                      /* noise bandwidth of the low-pass */
        for (char *p = strtok(argv[6], ","); p && ns < NS; p = strtok(NULL, ",")) sn[ns++] = atof(p);
        seed(atoi(argv[3]));
        for (int a = 7; a < argc; a++) {
            int nf = load(argv[a]), o0 = 0, k0 = 0; double nx = pause_noise(nf), nb = nx / h2 / 2, sv = 0, mv = 0, sd = 0;
            for (int g = 0; g < nf; g++) {
                const cf32 *f = x + fs[g]; double S = power(f, RX2_FRAME) - nx;
                memset(&I, 0, sizeof I); I.cfo = fc[g];
                if (rx2_frame(f, t, 3 - t, 7, q, &I)) { k0++; o0 += I.how < 6; }
                double v = fabs(I.cfo - cfo0) / (33000 / 1500.0) * 100; int c = 0; while (v >= lim[c + 1]) c++;
                cnt[c]++; cnt[NB]++; sv += v / nf; if (v > mv) mv = v; sd += 10 * log10(S / nb) / nf;
                for (int z = 0; z < ns; z++) {
                    double s2 = S * pow(10, -sn[z] / 10) - nb; if (s2 < 0) continue;              /* recording noisier than this SNR */
                    double sg = sqrt(s2); nt[c][z] += reps; nt[NB][z] += reps;
                    for (int e = 0; e < reps; e++) {
                        for (int k = 0; k < RX2_FRAME; k++) { y[k].r = f[k].r + (float)(sg * gauss()); y[k].i = f[k].i + (float)(sg * gauss()); }
                        memset(&I, 0, sizeof I); I.cfo = fc[g];
                        if (!rx2_frame(y, t, 3 - t, 7, q, &I)) continue;
                        info(q[0], t, 0, m);
                        if (I.type != t || memcmp(q, m, t == 1 ? FEC_INFO_BYTES : R2_INFO_BYTES)) { bad++; continue; }
                        nr[c][z]++; nr[NB][z]++; if (I.how < 6) { no[c][z]++; no[NB][z]++; }
                    }
                }
            }
            const char *b = strrchr(argv[a], '/'); if (!b) b = strrchr(argv[a], '\\');
            printf("%s: %d frames, speed mean %.0f, max %.0f cm/s, S/N %.1f dB, right %d -> %d\n", b ? b + 1 : argv[a], nf, sv, mv, sd, o0, k0);
        }
        printf("right %%, old steps -> with tracking\n  cm/s  frames"); for (int z = 0; z < ns; z++) printf(" | %6.0f dB ", sn[z]);
        for (int c = 0; c <= NB; c++) if (cnt[c]) {
            if (c == NB) printf("\n   all "); else if (c == NB - 1) printf("\n  %3d- ", lim[c]); else printf("\n%3d-%-3d", lim[c], lim[c + 1]);
            printf(" %6d", cnt[c]);
            for (int z = 0; z < ns; z++) if (nt[c][z]) printf(" | %3.0f -> %3.0f", 100.0 * no[c][z] / nt[c][z], 100.0 * nr[c][z] / nt[c][z]); else printf(" |     -     ");
        }
        printf("\nwrong but CRC ok: %ld\n", bad);
        return 0;
    } else {
        double snr = atof(argv[3]); int reps = atoi(argv[4]), t = atoi(argv[6]), nf = load(argv[2]);
        seed(atoi(argv[5]));
        for (int g = 0; g < nf; g++) for (int e = 0; e < reps; e++) {
            const cf32 *a = x + fs[g]; double ps = 0;
            for (int k = 0; k < RX2_FRAME; k++) ps += (a[k].r * a[k].r + a[k].i * a[k].i) / RX2_FRAME;
            double sg = snr >= 90 ? 0 : sqrt(ps * pow(10, -snr / 10));
            for (int k = 0; k < RX2_FRAME; k++) { y[k].r = a[k].r + (float)(sg * gauss()); y[k].i = a[k].i + (float)(sg * gauss()); }
            memset(&I, 0, sizeof I); I.cfo = fc[g]; nall++;
            int r = rx2_frame(y, t, 3 - t, 7, q, &I);
            info(r ? q[0] : 0, t, 0, m); score(r, &I, q, m, t);
        }
    }
    for (int k = 1; k < argc; k++) printf("%s ", argv[k]);
    printf("| frames %d, found %d | right %.1f %% -> %.1f %% | wrong but CRC ok: %d old steps, %d tracking | rounds", nall, nfound,
           100.0 * nold / nall, 100.0 * (nold + ntrk) / nall, nbad_old, nbad_trk);
    for (int k = 0; k <= RX2_TR; k++) printf(" %d", hist[k]);
    printf("\n");
    return 0;
}

/* rx2_host.c -- host (PC) build of the second receiver (RX2 block of sw/ofdm33_app.c), runs on recorded raw baseband.
 *
 * As soft_decode_host.c, the receiver source is NOT copied here: extract from sw/ofdm33_app.c
 *   fec_block.inc = crc16() + the block FEC_BEGIN..FEC_END,   rx2_block.inc = the block RX2_BEGIN..RX2_END
 * into the build folder and compile with a host C compiler:   gcc -O2 -o rx2_host rx2_host.c -lm
 *
 * Usage : rx2_host <file> [type 1|2] [comb 0|1] [nstep 1..7]
 *   file : *.bin = int16 I,Q (command D + XSCT), else text with RAW_BEGIN <n> / "I,Q" lines / RAW_END (command d)
 *   type : coded type tried first (1 FEC, 2 REP2; default 1), comb: combine repeated frames (default 1)
 *   nstep: steps of rx2_frame (default 7 = all; 6 = without channel tracking, as app 4.1 .. 4.3)
 * Output: one line per frame   R <start> <M> <cfo Hz> <snr dB> <type> <how> <ncomb> <ok> <seq> <total> <len> <chan_err>
 *         then                 T <samples> <frames> <ok> <time ms> */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <math.h>
#include <time.h>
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

static u32 *load(const char *path, int *n)
{
    const char *ext = strrchr(path, '.');
    FILE *f = fopen(path, "rb");
    u32 *w; int cap = 1 << 16, m = 0;
    if (!f) { fprintf(stderr, "cannot open %s\n", path); exit(2); }
    w = malloc((size_t)cap * 4);
    if (ext && !strcmp(ext, ".bin")) {
        u8 b[4];
        while (fread(b, 1, 4, f) == 4) {
            if (m == cap) w = realloc(w, (size_t)(cap *= 2) * 4);
            w[m++] = (u32)b[0] | (u32)b[1] << 8 | (u32)b[2] << 16 | (u32)b[3] << 24;
        }
    } else {
        char l[256]; int on = 0, i, q;
        while (fgets(l, sizeof l, f)) {
            if (!strncmp(l, "RAW_BEGIN", 9)) { on = 1; continue; }
            if (!strncmp(l, "RAW_END", 7)) break;
            if (on && sscanf(l, "%d,%d", &i, &q) == 2) {
                if (m == cap) w = realloc(w, (size_t)(cap *= 2) * 4);
                w[m++] = (u32)(u16)(s16)i | (u32)(u16)(s16)q << 16;
            }
        }
    }
    fclose(f); *n = m;
    return w;
}
int main(int argc, char **argv)
{
    if (argc < 2) { fprintf(stderr, "usage: %s file [type 1|2] [comb 0|1] [nstep]\n", argv[0]); return 2; }
    int t = argc > 2 ? atoi(argv[2]) : 1, comb = argc > 3 ? atoi(argv[3]) : 1, ns = argc > 4 ? atoi(argv[4]) : 7, n, nf = 0, nok = 0;
    u32 *w = load(argv[1], &n);
    make_whiten(); fec_init(); rep2_init(); rx2_init(); rx2_reset();
    clock_t c0 = clock();
    for (int p = 0; p < n; p += RAW_PKT) {
        rx2_push(w + p, n - p < RAW_PKT ? n - p : RAW_PKT);
        for (;;) {
            rx2_info I; u8 q[FEC_INFO_BYTES]; u32 st;
            memset(&I, 0, sizeof I); memset(q, 0, sizeof q);
            int r = rx2_next(t, 3 - t, ns, comb, q, &I, &st);
            if (r < 0) break;
            nf++; nok += r;
            printf("R %lu %.2f %+.1f %.1f %d %d %d %d %d %d %d %d\n", (unsigned long)st, I.m, I.cfo, I.snr_db, I.type, I.how, I.ncomb, r,
                   r ? q[0] : -1, r ? q[1] : -1, r ? q[2] : -1, r ? rx2_chan_err(I.type, q) : -1);
        }
    }
    printf("T %d %d %d %.0f\n", n, nf, nok, 1e3 * (double)(clock() - c0) / CLOCKS_PER_SEC);
    return 0;
}

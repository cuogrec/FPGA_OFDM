/* soft_decode_host.c -- host (PC) build of the rev 4.0 soft frame decoder of sw/ofdm33_app.c
 * (frame_decode_soft: soft Viterbi S0 / R2s, clamp, hard fallback), for the bit-exact test
 * matlab/test_soft_dec.m.
 *
 * As frame_decode_host.c, the decoder source is NOT copied here: test_soft_dec.m extracts crc16() and
 * the block FEC_BEGIN..FEC_END of ofdm33_app.c into fec_block.inc in the build folder and compiles
 * this file with a host C compiler (e.g. the MinGW gcc shipped with Vitis).
 *
 * Usage : soft_decode_host frames.bin > out.txt
 *   frames.bin : N records of 1794 bytes = 1 byte 'expect' (0 uncoded, 1 FEC, 2 REP2), 1 byte clamp (0/1),
 *                1792 lambda bytes (int8, as the DMA delivers them: not de-whitened)
 *   out.txt    : one line per record:
 *                <type> <crc_ok> <nraw> <nerase> <path> <clip> <448 hex chars of p>
 *   last line  : "T <frames> <total decode time in us>" (host time, only an indication for the A53)
 */
#include <stdio.h>
#include <string.h>
#include <stdint.h>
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
static int popcount8(u8 v) { int n = 0; while (v) { n += v & 1; v >>= 1; } return n; }

#include "fec_block.inc"

int main(int argc, char **argv)
{
    if (argc < 2) { fprintf(stderr, "usage: %s frames.bin\n", argv[0]); return 2; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { fprintf(stderr, "cannot open %s\n", argv[1]); return 2; }
    make_whiten();
    fec_init();
    rep2_init();
    static u8 rec[2 + SOFT_BYTES];
    long nfr = 0;
    double us = 0;
    while (fread(rec, 1, sizeof rec, f) == sizeof rec) {
        u8 p[FRAME_BYTES];
        int type = -9, nraw = -9, nerase = -9, path = -9;
        clock_t c0 = clock();
        int ok = frame_decode_soft((const s8 *)(rec + 2), (int)rec[0], (int)rec[1], p, &type, &nraw, &nerase, &path);
        us += (double)(clock() - c0) * 1e6 / CLOCKS_PER_SEC;
        nfr++;
        printf("%d %d %d %d %d %d ", type, ok, nraw, nerase, path, soft_clip);
        for (int i = 0; i < FRAME_BYTES; i++) printf("%02x", p[i]);
        printf("\n");
    }
    fclose(f);
    printf("T %ld %.0f\n", nfr, us);
    (void)fec_test_biterr; (void)rep2_test_biterr;
    return 0;
}

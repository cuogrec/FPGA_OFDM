/* frame_decode_host.c -- host (PC) build of the frame decoders of sw/ofdm33_app.c (rev 3.9),
 * for the bit-exact test matlab/test_rep2.m.
 *
 * The decoder source is NOT copied here: test_rep2.m extracts from ofdm33_app.c the crc16()
 * function and every line between "FEC_BEGIN" and "FEC_END" (fec_decode, rep2_decode,
 * frame_try, frame_decode, ...) into fec_block.inc in the build folder, then compiles this
 * file with a host C compiler (e.g. the MinGW gcc shipped with Vitis).
 *
 * Usage : frame_decode_host frames.bin > out.txt
 *   frames.bin : N records of 225 bytes = 1 byte 'expect' (0 uncoded, 1 FEC, 2 REP2)
 *                + 224 de-whitened frame bytes
 *   out.txt    : one line per record: <type> <crc_ok> <nraw> <nerase> <448 hex chars of p>
 */
#include <stdio.h>
#include <string.h>
#include <stdint.h>

typedef uint8_t  u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef int8_t   s8;      /* rev 4.0: the block also holds the soft decoder (soft_decode_host.c) */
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
    fec_init();
    rep2_init();
    u8 rec[1 + FRAME_BYTES];
    while (fread(rec, 1, sizeof rec, f) == sizeof rec) {
        u8 p[FRAME_BYTES];
        int type = -9, nraw = -9, nerase = -9;
        int ok = frame_decode(rec + 1, (int)rec[0], p, &type, &nraw, &nerase);
        printf("%d %d %d %d ", type, ok, nraw, nerase);
        for (int i = 0; i < FRAME_BYTES; i++) printf("%02x", p[i]);
        printf("\n");
    }
    fclose(f);
    (void)fec_test_biterr; (void)rep2_test_biterr; (void)frame_decode_soft; (void)make_whiten;
    return 0;
}

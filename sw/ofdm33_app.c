/* ============================================================================
 *  ofdm33_app.c -- bare-metal (standalone, A53 #0) control app for the 33 kHz
 *  OFDM receiver on ZCU104.  Register-level access only (no driver IDs), so it
 *  builds the same with classic Vitis and the Vitis Unified (SDT) flow.
 *
 *  UART 115200 8N1, menu:
 *    h  help                    s  status (counters, CFO, settings)
 *    n  noise floor -> sets rmin (play NOTHING from the Focusrite)
 *    l  level meter (play a 33 kHz TONE: run_tx.m S.mode='tone')
 *    e  frame type tried first, cycles off -> FEC -> REP2: FEC = rate-1/2 K=7 convolutional
 *       code (run_tx.m S.fec = true), REP2 = FEC + x2 frequency repetition (S.fec = 'rep2');
 *       Viterbi on PS. Every frame is still decoded as whatever type passes the CRC.
 *    k  test mode on/off: known payload from run_tx.m S.mode='test', count bit errors
 *    m  monitor a test tone (tone_forever.m): CSV line per 0.5 s, any key stops
 *    d  capture raw baseband, dump over UART (for MATLAB read_uart_dump.m)
 *    D  capture raw baseband into DDR only, print "RAWMEM <addr> <words>" (read with XSCT)
 *    g  run receiver: print every decoded frame (any key stops)
 *    S  soft decision on/off (rev 4.0, bitstream rev 5)   K  clamp of the soft values on/off
 *    a  auto level on/off: AGC picks gain_shift and rmin from the measured level
 *    + / -  gain_shift up / down      t  threshold   o  timing offset
 *    b  bb_shift                      c  ADC channel L/R     r  rmin
 *
 *  Rev 4.0 (19/12/2026), needs bitstream rev 5 for the soft mode (runs on rev 4 with hard decision only):
 *    * soft decision (docs/CLAUDE_TASK_SOFT.md phase C, docs/ben_soft_design.md 1.5): with soft_en
 *      (gpio_cfg ch 1 bit 7) the PL sends 1792 bytes per frame, one 8-bit lambda per channel bit, instead
 *      of 224 bytes of hard bits. FEC frames: soft Viterbi on the 1792 de-interleaved values (S0); REP2:
 *      both copies added, soft Viterbi (R2s); uncoded: hard decision. Clamp of |lambda| at 4 x median of the
 *      frame before the Viterbi (impulse noise, phase A), default on. If no CRC matches, the coded types
 *      are tried again with the rev 3.9 hard decoders on the sign bits (hard fallback). Details and the
 *      exact definitions at frame_decode_soft(); bit-exact MATLAB model ofdm_soft_decode.m.
 *    * PL detection: soft_en inverts bit 15 of the demap frame counter (gpio_stat ch 2) on bitstream rev 5.
 *      At start the app writes bit 7 = 0 / 1 and compares; soft is on by default when the PL has it.
 *      Rev 4 PL: hard only, one '#' warning, 'S' answers "PL khong ho tro". Every reading of the demap
 *      counter keeps bits [14:0].
 *    * new commands: 'S' soft on/off, 'K' clamp on/off ('o' stays toffs). 's' adds "soft 0|1  clamp 0|1
 *      pl 5|4" (pl 5 = PL with soft output).
 *    * the bits DMA is always armed for 1792 bytes; the length received (S2MM_LEN) says hard (224) or soft
 *      (1792), so the first frame after a mode change is decoded correctly whatever the PL latched.
 *    * frame lines: soft frames (1792 bytes) end with "  soft" (soft Viterbi) or "  hard" (hard decision:
 *      uncoded frame or hard fallback); hard frames are printed exactly as rev 3.9. For soft frames
 *      "fixed <n>" / F field 8 = channel bits whose sign differs from the codeword re-encoded from the
 *      decoded info (= channel bit errors, both REP2 copies counted) and REP2 "erased <n>" / F field 9 =
 *      coded bits with |lambda1 + lambda2| <= 2 ("soft erasures"). The "fec:" summary adds nraw as is.
 *      'g' prints "SOFT ON (...)" after the FEC line; the stop line adds
 *      "| soft <n>, hard <n> | decode avg <ms> ms, max <ms> ms" (frames decoded OK by the soft Viterbi /
 *      by hard decision among the soft frames; decode time of every frame, XTime).
 *
 *  Rev 3.9 (08/12/2026):
 *    * new robust frame type REP2 (docs/CLAUDE_TASK_BEN.md, phase 2; PL/bitstream unchanged):
 *      55 info bytes (seq, total, len, 50 text bytes, CRC-16) -> same rate-1/2 K=7 code ->
 *      896 coded bits, each sent twice: data subcarrier i and i + 28 (~1.75-2 kHz apart), same
 *      symbol, same I/Q (interleaver/repetition table in rep2_init(), = MATLAB ofdm_rep2_map.m).
 *      Receiver: equal copies -> that bit, different copies -> erasure; hard Viterbi that skips
 *      erased bits. Simulation (matlab/ben_results): +5.5..12 dB over FEC on the lake / tank
 *      channels, half the text rate (50 instead of 106 bytes per frame).
 *    * frame type detection now tries three types: the one 'e' selects first, then the others
 *      (0 uncoded, 1 FEC, 2 REP2); the first CRC match wins. 'e' cycles off -> FEC -> REP2;
 *      's' prints "fec 0|1|2"; 'g' prints "FEC REP2 (...)" when REP2 is selected.
 *    * frame lines: unchanged for uncoded / FEC frames. REP2 frames add "  erased <n>" after
 *      "fixed <n>" (n = coded bits whose two copies differed) and, in test mode, a 9th CSV field
 *      F,...,raw_err,erased. A frame of another type than selected is tagged "(REP2 frame)" like
 *      "(FEC frame)" / "(uncoded frame)". REP2 in the "fec:" summary counts channel bit errors as
 *      erased + 2 x fixed (each erasure = one wrong copy, each corrected bit = both copies wrong).
 *
 *  Rev 3.8 (05/12/2026):
 *    * raw buffer 16 -> 64 packets of 4096 samples (1 MB in .bss, 32.8 s of baseband).
 *    * new command 'D': same question and capture as 'd' (default 16 packets), but
 *      the samples are NOT printed; one machine-readable line
 *          RAWMEM 0x<address> <number of 32-bit words>
 *      followed by the XSCT command line (sw/tools/get_raw.tcl) to read them over
 *      JTAG while the app keeps running (MATLAB: rx_log('d', ..., 'xsct', true)).
 *      'd' is unchanged (same prompt, same RAW_BEGIN/RAW_END output).
 *
 *  Rev 3.7 (30/11/2026):
 *    * auto rmin no longer collapses on one misjudged packet (tank test: 160778 ->
 *      1500 in one packet while the noise was Rn ~3700-4345 -> mass false triggers,
 *      BAD frames with fixed ~220-230, real frames lost):
 *        - a packet counts as "frame present" only when Rs >= 8 Rn (was 2 Rn);
 *        - rmin goes DOWN by at most 4x per packet (going up: unchanged);
 *        - rmin is never below 4 x the Rn of the latest packet (and never below
 *          RMIN_FLOOR); this floor is checked on every packet while auto level is on.
 *
 *  Rev 3.6 (14/11/2026):
 *    * compact display in 'g' (default; 'v' toggles verbose): one short line per
 *      frame without the text, '#' info lines hidden (CLIP warning kept), the
 *      assembled message printed once between separator lines; a repeat of the
 *      same message only prints '>>> message repeated (k)'.
 *    * AGC: the slow gain increase during silence (gain < 2) is skipped when the
 *      last frame would then come within 8 dB of full scale (it clipped the first
 *      frame of the next transmission).
 *
 *  Rev 3 (12/11/2026):
 *    * auto level ('a', on after reset): while 'g' runs, the raw tap is captured
 *      back to back (4096 samples = 0.512 s). From every packet:
 *        - AGC: >= 8 samples near clipping -> gain_shift - 2 at once; >= 8 samples
 *          above 0.40 of full scale (or a frame crest factor below 2.2) in 2
 *          packets -> - 1; frame present and peak below 0.15 in 2 packets -> + 1
 *          or + 2 (max AGC_GAIN_MAX); silence -> hold. Applied right after a
 *          frame (in the gap).
 *        - rmin: Rn = quietest 128-sample window, Rs = 75th percentile window.
 *          frame present (Rs >= 2 Rn): rmin = max(sqrt(Rn Rs), Rs / 32, min(16 Rn, Rs / 6))
 *          silence                   : rmin = 6 Rs (nb off) or 1.1 Rn (nb on); never below RMIN_FLOOR.
 *      A manual '+', '-', 'r' or 'n' switches auto level off (old scripts work).
 *    * FEC is detected per frame: the CRC is tried the way 'e' says first, then
 *      the other way. 'e' only sets what is tried first / counted in test mode.
 *    * defaults after reset: gain_shift 2, thr 180, FEC expected, auto level on.
 *    * lines starting with '#' are information (ignored by rx_log.m).
 *
 *  Rev 2 (30/10/2026):
 *    * raw capture (n/l/d) no longer returns a stale packet from the previous
 *      capture: the packet the tap has already started is drained afterwards.
 *    * the frame detector (sync_en) only runs inside 'g'; on entry the bits FIFO
 *      is flushed, so 'g' never prints old frames and the sync buffer can not
 *      overrun while the menu is idle.
 *    * rmin follows gain_shift (x4 / /4 per step) and is clamped to 32 bit.
 *    * level meter: OFDM peak = tone level (MATLAB normalises the peak to S.amp).
 *    * frames with a wrong DMA length are reported as BAD.
 * ========================================================================== */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <math.h>
#include "xparameters.h"
#include "xil_io.h"
#include "xil_cache.h"
#include "xuartps_hw.h"
#include "sleep.h"
#if defined(__has_include) && __has_include("xiltimer.h")
#  include "xiltimer.h"                /* Vitis Unified (SDT): XTime_GetTime, COUNTS_PER_SECOND */
#else
#  include "xtime_l.h"                 /* classic Vitis */
#endif

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* ---------------- base addresses (from xparameters.h) ---------------------- */
#if defined(XPAR_I2S_RX_BASEADDR)
#  define I2S_BASE   XPAR_I2S_RX_BASEADDR
#elif defined(XPAR_I2S_RX_S_AXI_CTRL_BASEADDR)
#  define I2S_BASE   XPAR_I2S_RX_S_AXI_CTRL_BASEADDR
#else
#  error "I2S base address not found: set I2S_BASE from the Vivado Address Editor"
#endif
#ifndef XPAR_DMA_BITS_BASEADDR
#  error "XPAR_DMA_BITS_BASEADDR missing (cell dma_bits)"
#endif
#ifndef XPAR_DMA_RAW_BASEADDR
#  error "XPAR_DMA_RAW_BASEADDR missing (cell dma_raw)"
#endif
#ifndef XPAR_GPIO_CFG_BASEADDR
#  error "XPAR_GPIO_CFG_BASEADDR missing (cell gpio_cfg)"
#endif
#ifndef XPAR_GPIO_STAT_BASEADDR
#  error "XPAR_GPIO_STAT_BASEADDR missing (cell gpio_stat)"
#endif
#define DMA_BITS   XPAR_DMA_BITS_BASEADDR
#define DMA_RAW    XPAR_DMA_RAW_BASEADDR
#define GPIO_CFG   XPAR_GPIO_CFG_BASEADDR
#define GPIO_STAT  XPAR_GPIO_STAT_BASEADDR
#ifndef STDIN_BASEADDRESS
#  define STDIN_BASEADDRESS 0xFF000000u
#endif

/* ---------------- register offsets ---------------------------------------- */
#define I2S_VER   0x00
#define I2S_CFG   0x04
#define I2S_CTRL  0x08
#define I2S_ISR   0x14
#define I2S_TIM   0x20     /* SCLK divider = MCLK / (2*SCLK)                 */
#define I2S_CH01  0x30

#define S2MM_CR   0x30
#define S2MM_SR   0x34
#define S2MM_DA   0x48
#define S2MM_DAH  0x4C
#define S2MM_LEN  0x58
#define SR_IDLE   (1u << 1)
#define SR_ERR    (7u << 4)
#define SR_IOC    (1u << 12)

#define GPIO_DATA  0x00
#define GPIO2_DATA 0x08

/* ---------------- OFDM frame constants (match RTL / MATLAB) --------------- */
#define FRAME_BYTES   224
#define FRAME_BITS    1792
#define RAW_PKT       4096            /* samples per tap packet (axis_tap_pkt) */
#define RAW_NPKT_MAX  64              /* rev 3.8: 16 -> 64 (1 MB, 32.8 s)       */
#define FSB           8000.0
#define DF            62.5            /* subcarrier spacing Hz                 */
#define FIR_GAIN      0.50            /* DC gain of FIR Compiler (approx.)     */

#define FRAME_SOFT_BYTES 1792         /* rev 4.0: soft frame = 1792 lambda bytes (PL rev 5, soft_en)   */
static u8  bits_buf[FRAME_SOFT_BYTES * 4]     __attribute__((aligned(64)));   /* always armed for 1792 */
static u32 raw_buf[RAW_PKT * RAW_NPKT_MAX]    __attribute__((aligned(64)));
static u32 drain_buf[RAW_PKT]                 __attribute__((aligned(64)));   /* scratch for dma_drain */

/* ---------------- settings (gpio_cfg) ------------------------------------- */
static struct {
    unsigned gain;      /* 0..15  */
    unsigned ch;        /* 0 L / 1 R */
    unsigned sync_en;
    unsigned tap_en;
    unsigned thr;       /* 1/256 */
    int      toffs;     /* -128..127 */
    unsigned bbsh;      /* 0..7 */
    u32      rmin;
    unsigned test;      /* 1 = frames carry the known test payload */
    unsigned fec;       /* frame type tried first: 0 uncoded, 1 FEC, 2 REP2 (rev 3.9) */
    unsigned agc;       /* 1 = auto level: gain_shift + rmin follow the signal */
    unsigned nboff;     /* 1 = narrow-band (lag-32) rejection in ofdm_sync_sc off */
    unsigned ltf;       /* rev 3.5: extra LTF after every 'ltf' data symbols (0 = none); needs bitstream rev 3 */
    unsigned verbose;   /* rev 3.6: 1 = print text and '#' info lines in 'g' (0 = compact display) */
    unsigned soft;      /* rev 4.0: 1 = soft decision (soft_en, gpio_cfg bit 7); only written when pl_soft */
    unsigned clamp;     /* rev 4.0: 1 = clamp |lambda| at 4 x median of the frame before the soft Viterbi */
} S = { 2, 0, 1, 0, 180, 0, 2, 4000, 0, 1, 1, 0, 0, 0, 0, 1 };
static unsigned pl_soft;   /* rev 4.0: 1 = the PL has soft_en (bitstream rev 5), found by pl_soft_probe() */

static u32 cfg_value(void)                 /* gpio_cfg ch 1 without soft_en (bit 7) */
{
    return (S.gain & 15) | ((S.ch & 1) << 4) | ((S.sync_en & 1) << 5) |
           ((S.tap_en & 1) << 6) | ((S.thr & 255) << 8) |
           (((u32)S.toffs & 255) << 16) | ((S.bbsh & 7) << 24) | ((S.nboff & 1u) << 27) | ((S.ltf & 15u) << 28);
}
static void cfg_write(void)
{
    u32 v = cfg_value() | ((u32)((S.soft && pl_soft) ? 1u : 0u) << 7);   /* rev 4.0: bit 7 = soft_en */
    Xil_Out32(GPIO_CFG + GPIO_DATA, v);
    Xil_Out32(GPIO_CFG + GPIO2_DATA, S.rmin);
}

/* ---------------- UART helpers -------------------------------------------- */
static int key_ready(void) { return XUartPs_IsReceiveData(STDIN_BASEADDRESS); }
static char key_get(void)  { return (char)XUartPs_RecvByte(STDIN_BASEADDRESS); }
static int read_int(const char *prompt, int def)
{
    char b[16]; int n = 0; char c;
    printf("%s [%d]: ", prompt, def); fflush(stdout);
    while (1) {
        c = key_get();
        if (c == '\r' || c == '\n') break;
        if ((c == 8 || c == 127) && n) { n--; printf("\b \b"); fflush(stdout); continue; }
        if (n < 15 && ((c >= '0' && c <= '9') || (c == '-' && n == 0))) {
            b[n++] = c; putchar(c); fflush(stdout);
        }
    }
    b[n] = 0; printf("\r\n");
    if (n == 0) return def;
    return (int)strtol(b, NULL, 10);
}

/* ---------------- AXI DMA (simple mode, S2MM) ----------------------------- */
static void dma_reset(UINTPTR base)
{
    Xil_Out32(base + S2MM_CR, 1u << 2);
    for (int i = 0; i < 100000 && (Xil_In32(base + S2MM_CR) & (1u << 2)); i++) ;
    Xil_Out32(base + S2MM_CR, 1u);                       /* run */
}
static void dma_arm(UINTPTR base, void *buf, u32 len)
{
    Xil_DCacheInvalidateRange((UINTPTR)buf, len);
    Xil_Out32(base + S2MM_SR, SR_IOC);                   /* clear IOC */
    Xil_Out32(base + S2MM_DA, (u32)(UINTPTR)buf);
    Xil_Out32(base + S2MM_DAH, (u32)((u64)(UINTPTR)buf >> 32));
    Xil_Out32(base + S2MM_LEN, len);                     /* starts transfer */
}
/* 1 = done, 0 = busy, -1 = error */
static int dma_done(UINTPTR base)
{
    u32 sr = Xil_In32(base + S2MM_SR);
    if (sr & SR_ERR) return -1;
    return (sr & SR_IOC) ? 1 : 0;
}
/* Swallow every packet still queued in the AXIS FIFO in front of a DMA: keep
 * accepting packets until none completes within wait_ms. Returns the count.
 * An AXI DMA reset does NOT empty the AXIS Data FIFO, so this is the only way
 * to get rid of old data. */
static int dma_drain(UINTPTR base, int wait_ms)
{
    int n = 0;
    for (int it = 0; it < 64; it++) {
        dma_reset(base);
        dma_arm(base, drain_buf, sizeof drain_buf);
        int t = 0, r;
        while ((r = dma_done(base)) == 0 && t < wait_ms) { usleep(1000); t++; }
        if (r != 1) break;                                /* nothing (more) queued */
        n++;
    }
    dma_reset(base);                                      /* cancel the pending transfer */
    return n;
}
static u32 rmin_sat(double r)
{
    if (r > 4294967295.0) return 0xFFFFFFFFu;
    if (r < 64.0) return 64u;
    return (u32)r;
}

/* ---------------- payload: CRC, text (de-whitening: FEC block) ----------- */
static u16 crc16(const u8 *b, int n)     /* CRC-16/CCITT-FALSE */
{
    u16 c = 0xFFFF;
    for (int k = 0; k < n; k++) {
        c ^= (u16)b[k] << 8;
        for (int i = 0; i < 8; i++) c = (c & 0x8000) ? (u16)((c << 1) ^ 0x1021) : (u16)(c << 1);
    }
    return c;
}

/* ---------------- I2S Receiver init --------------------------------------- */
static void i2s_init(void)
{
    Xil_Out32(I2S_BASE + I2S_CTRL, 0);
    Xil_Out32(I2S_BASE + I2S_CH01, 1);                  /* channel 0/1 */
    Xil_Out32(I2S_BASE + I2S_TIM, 2);                   /* 24.576 MHz / (2*6.144 MHz) */
    Xil_Out32(I2S_BASE + I2S_CTRL, 1);                  /* enable */
    u32 ctrl = Xil_In32(I2S_BASE + I2S_CTRL);
    printf("I2S RX: ver 0x%08lx cfg 0x%08lx ctrl 0x%08lx (bit3 32-bit LRCLK = %lu) tim %lu\r\n",
           (unsigned long)Xil_In32(I2S_BASE + I2S_VER), (unsigned long)Xil_In32(I2S_BASE + I2S_CFG),
           (unsigned long)ctrl, (unsigned long)((ctrl >> 3) & 1),
           (unsigned long)Xil_In32(I2S_BASE + I2S_TIM));
    if (!((ctrl >> 3) & 1))
        printf("  !! 32-bit LRCLK mode OFF -> BCK = 48 fs, PCM1808 (256 fs) will NOT lock.\r\n"
               "     Set i2s_rx 'C_32BIT_LR' = 1 in the block design.\r\n");
}

/* ---------------- raw capture ---------------------------------------------- */
static int raw_capture(int npkt)
{
    if (npkt > RAW_NPKT_MAX) npkt = RAW_NPKT_MAX;
    S.tap_en = 0; cfg_write();
    dma_drain(DMA_RAW, 20);                     /* leftovers of an aborted capture */
    dma_reset(DMA_RAW);
    S.tap_en = 1; cfg_write();
    int r = 1; u32 sr = 0;
    for (int p = 0; p < npkt; p++) {
        dma_arm(DMA_RAW, &raw_buf[p * RAW_PKT], RAW_PKT * 4);
        int t = 0;
        while ((r = dma_done(DMA_RAW)) == 0 && t < 3000) { usleep(1000); t++; }
        if (r != 1) { sr = Xil_In32(DMA_RAW + S2MM_SR); break; }
    }
    S.tap_en = 0; cfg_write();
    /* The tap always finishes a packet it has started (4096 samples = 0.51 s)
     * and it has normally started the next one before tap_en drops. Swallow it
     * now, otherwise the NEXT capture would return these old samples. */
    dma_drain(DMA_RAW, 800);
    if (r != 1) {
        printf("raw capture: DMA %s (SR=0x%08lx) -- is the ADC clock running?\r\n",
               r < 0 ? "error" : "timeout", (unsigned long)sr);
        return 0;
    }
    Xil_DCacheInvalidateRange((UINTPTR)raw_buf, npkt * RAW_PKT * 4);
    return npkt * RAW_PKT;
}
static void raw_stats(int n, double *pwr, double *peak, double *mre, double *mim, double *df)
{
    double p = 0, pk = 0, sr = 0, si = 0, cr = 0, ci = 0;
    double pr = 0, pi = 0;
    for (int k = 0; k < n; k++) {
        double re = (s16)(raw_buf[k] & 0xFFFF), im = (s16)(raw_buf[k] >> 16);
        double m = re * re + im * im;
        p += m; if (m > pk) pk = m; sr += re; si += im;
        if (k) { cr += pr * re + pi * im; ci += pr * im - pi * re; }   /* conj(prev)*cur */
        pr = re; pi = im;
    }
    *pwr = p / n; *peak = sqrt(pk); *mre = sr / n; *mim = si / n;
    *df = atan2(ci, cr) * FSB / (2.0 * M_PI);
}

static void cmd_noise(void)
{
    int n = raw_capture(1); if (!n) return;
    double p, pk, mr, mi, df; raw_stats(n, &p, &pk, &mr, &mi, &df);
    double R = 128.0 * p;
    u32 rmin = rmin_sat(8.0 * R);
    S.rmin = rmin; cfg_write();
    printf("Noise: rms %.1f LSB, peak %.0f, R_noise %.0f -> rmin = %lu (8x)\r\n",
           sqrt(p), pk, R, (unsigned long)rmin);
    if (pk >= 32000) printf("  !! baseband clipping -- lower gain\r\n");
}

static void cmd_level(void)
{
    int n = raw_capture(1); if (!n) return;
    double p, pk, mr, mi, df; raw_stats(n, &p, &pk, &mr, &mi, &df);
    double a = sqrt(p);                                        /* tone -> |bb| const */
    double adc = a / (4096.0 * (1 << S.gain) * FIR_GAIN);      /* fraction of ADC FS */
    printf("Tone: |bb| %.0f LSB (peak %.0f), ADC ~ %.1f dBFS (+/-3 dB), offset %+.2f Hz (%+.0f ppm)\r\n",
           a, pk, 20 * log10(adc + 1e-12), df, df / 33000.0 * 1e6);
    double in16 = adc * (double)(1 << S.gain);                  /* 1.0 = clip after gain_shift */
    printf("  MATLAB scales the OFDM peak to S.amp exactly like the tone: the OFDM peak will\r\n"
           "  sit at this level. Use the SAME S.amp for 'text'. Aim: -10 .. -2 dBFS.\r\n");
    if (in16 > 0.8)
        printf("  -> too hot: clipping risk (ADC or gain_shift). Lower Focusrite level / S.amp or '-'\r\n");
    else if (a < 64.0)
        printf("  -> weak: raise Focusrite level / S.amp%s\r\n", S.gain < 15 ? " or '+' gain_shift" : "");
    else
        printf("  -> level OK\r\n");
    if (a * (double)(1 << S.bbsh) / 4.0 > 8191.0)
        printf("  !! OFDM peaks would saturate the CORDIC input: lower bb_shift ('b')\r\n");
    if (fabs(df) > 30) printf("  !! offset > 30 Hz: tone not at 33 kHz or sample-rate mismatch (Focusrite at 96 kHz?)\r\n");
}

/* Continuous tone monitor: for a test tone from tone_forever.m (fixed or step).
 * Every 4096-sample packet (0.512 s) prints one CSV line
 *     M,<k>,<f_Hz>,<dBFS>,<|bb|>,<peak>,<coh>
 * f_Hz = 33000 + measured offset (so no sync with MATLAB is needed), dBFS =
 * ADC level, coh = tone coherence 0..1 (1 = clean single tone, <0.5 = noise /
 * several tones / sweep in progress). Packets are taken back to back (no
 * drain between them), so there is one line per 0.512 s. Any key stops. */
static void tone_coh(int n, double *coh)
{
    double cr = 0, ci = 0, p = 0, pr = 0, pi = 0;
    for (int k = 0; k < n; k++) {
        double re = (s16)(raw_buf[k] & 0xFFFF), im = (s16)(raw_buf[k] >> 16);
        p += re * re + im * im;
        if (k) { cr += pr * re + pi * im; ci += pr * im - pi * re; }
        pr = re; pi = im;
    }
    *coh = (p > 0) ? sqrt(cr * cr + ci * ci) / p : 0.0;
}

static void cmd_monitor(void)
{
    printf("Monitor tone (any key stops). Columns: M,k,f_Hz,dBFS,|bb|,peak,coh\r\n"
           "Save the terminal log, then run read_tone_log.m in MATLAB.\r\n");
    S.sync_en = 0; S.tap_en = 0; cfg_write();
    dma_drain(DMA_RAW, 800);                    /* old packets out */
    dma_reset(DMA_RAW);
    S.tap_en = 1; cfg_write();
    int k = 0, err = 0;
    while (!key_ready()) {
        dma_arm(DMA_RAW, raw_buf, RAW_PKT * 4);
        int t = 0, r;
        while ((r = dma_done(DMA_RAW)) == 0 && t < 3000 && !key_ready()) { usleep(1000); t++; }
        if (r != 1) { err = (r < 0) ? -1 : (t >= 3000); break; }
        Xil_DCacheInvalidateRange((UINTPTR)raw_buf, RAW_PKT * 4);
        double p, pk, mr, mi, df, coh;
        raw_stats(RAW_PKT, &p, &pk, &mr, &mi, &df);
        tone_coh(RAW_PKT, &coh);
        double a = sqrt(p);
        double adc = a / (4096.0 * (1 << S.gain) * FIR_GAIN);
        printf("M,%d,%.1f,%.1f,%.0f,%.0f,%.2f\r\n", k++, 33000.0 + df,
               20 * log10(adc + 1e-12), a, pk, coh);
    }
    S.tap_en = 0; cfg_write();
    if (key_ready()) (void)key_get();           /* swallow the stop key */
    dma_drain(DMA_RAW, 800);
    if (err) printf("monitor: DMA %s -- is the ADC clock running?\r\n", err < 0 ? "error" : "timeout");
    printf("monitor stopped (%d lines)\r\n", k);
}

static void cmd_dump(void)
{
    int np = read_int("packets of 4096 samples (0.512 s each)", 4);
    if (np < 1) np = 1;
    int n = raw_capture(np); if (!n) return;
    printf("XSCT alternative: mrd -bin -file raw.bin 0x%08lx %d\r\n",
           (unsigned long)(UINTPTR)raw_buf, n);
    printf("RAW_BEGIN %d\r\n", n);
    for (int k = 0; k < n; k++)
        printf("%d,%d\r\n", (s16)(raw_buf[k] & 0xFFFF), (s16)(raw_buf[k] >> 16));
    printf("RAW_END\r\n");
}

/* rev 3.8: capture only, the samples stay in raw_buf for XSCT (mrd -bin). The next
 * n / l / m / g / d / D overwrites the start of raw_buf, so read it first. */
static void cmd_dump_mem(void)
{
    int np = read_int("packets of 4096 samples (0.512 s each)", 16);
    if (np < 1) np = 1;
    if (np > RAW_NPKT_MAX) np = RAW_NPKT_MAX;
    int n = raw_capture(np); if (!n) return;
    printf("RAWMEM 0x%08lx %d\r\n", (unsigned long)(UINTPTR)raw_buf, n);
    printf("XSCT: xsct sw/tools/get_raw.tcl 0x%08lx %d raw.bin   (int16 I,Q per word; read before the next n/l/m/g/d/D)\r\n",
           (unsigned long)(UINTPTR)raw_buf, n);
}

/* rev 4.0: bit 15 of the demap frame counter (gpio_stat ch 2 [15:0]) is inverted by soft_en on bitstream
 * rev 5 (version probe), so every reading of that counter keeps bits [14:0] only. */
#define DEMAP_CNT_MASK 0x7FFFu
/* rev 4.0: write soft_en (gpio_cfg bit 7) = 0, then 1, read gpio_stat ch 2 after each: the PL has the soft
 * output when only bit 15 of [15:0] differs (bitstream rev 5). Called with the frame detector off (sync_en 0),
 * so the counter does not move; 3 tries must all agree. Leaves bit 7 at 0. */
static unsigned pl_soft_probe(void)
{
    u32 base = cfg_value();
    int ok = 1;
    for (int i = 0; i < 3; i++) {
        Xil_Out32(GPIO_CFG + GPIO_DATA, base);
        usleep(10);
        u32 a = Xil_In32(GPIO_STAT + GPIO2_DATA);
        Xil_Out32(GPIO_CFG + GPIO_DATA, base | (1u << 7));
        usleep(10);
        u32 b = Xil_In32(GPIO_STAT + GPIO2_DATA);
        if (((a ^ b) & 0xFFFFu) != 0x8000u) ok = 0;
    }
    Xil_Out32(GPIO_CFG + GPIO_DATA, base);
    return ok ? 1u : 0u;
}

static void cmd_status(void)
{
    u32 s1 = Xil_In32(GPIO_STAT + GPIO_DATA), s2 = Xil_In32(GPIO_STAT + GPIO2_DATA);
    s16 ph = (s16)(s1 >> 16);
    printf("sync frames %lu, demap frames %lu, I2S drops %lu, last CFO %+.2f Hz\r\n",
           (unsigned long)(s1 & 0xFFFF), (unsigned long)(s2 & DEMAP_CNT_MASK),
           (unsigned long)(s2 >> 16), ph / 8192.0 * DF);
    printf("gain_shift %u  ch %c  sync_en %u  thr %u (%.2f)  toffs %d  bb_shift %u  rmin %lu  test %u  fec %u  agc %u  nb %u  ltf %u  verbose %u  soft %u  clamp %u  pl %u\r\n",
           S.gain, S.ch ? 'R' : 'L', S.sync_en, S.thr, S.thr / 256.0, S.toffs, S.bbsh,
           (unsigned long)S.rmin, S.test, S.fec, S.agc, S.nboff ? 0u : 1u, S.ltf, S.verbose,
           (S.soft && pl_soft) ? 1u : 0u, S.clamp, pl_soft ? 5u : 4u);
}

/* ---------------- auto level: AGC + rmin from the raw tap ------------------
 * |bb| scale: a passband signal at full scale after gain_shift (16 bit) gives
 * |bb| = 4096 * FIR_GAIN = 2048 (same relation as in cmd_level). */
#define LVL_FS        (4096.0 * FIR_GAIN)   /* |bb| at 16-bit full scale        */
#define LVL_CLIP      (0.88 * LVL_FS)       /* ~1800: samples this high = clipping */
#define LVL_HI        (0.40 * LVL_FS)       /* ~820 : less than 8 dB headroom     */
#define LVL_LO        (0.15 * LVL_FS)       /* ~307 : raise gain below this peak  */
#define LVL_CREST_MIN 2.2                   /* peak/rms of |bb|: OFDM ~2.7-2.9, clipped lower.
                                               Second clipping test, independent of LVL_FS */
#define LVL_PRESENT   8.0                   /* Rs / Rn above this = a frame is in the packet
                                               (noise alone gives ~1.3; rev 3.7: was 2.0,
                                               noise bursts were taken for frames) */
#define RMIN_RN_K     4.0                   /* rev 3.7: rmin >= RMIN_RN_K x Rn of the latest packet */
#define RMIN_DOWN_MAX 4.0                   /* rev 3.7: rmin falls by at most this factor per packet */
#define LVL_CREST_HARD 1.6                  /* crest this low = heavily saturated */
#define LVL_CREST_PK  (0.25 * LVL_FS)       /* crest test only above this peak    */
#define LVL_NSAMP     8                     /* samples needed above CLIP / HI     */
#define AGC_GAIN_MAX  6u
#define RMIN_FLOOR    1500.0                /* above the fixed-point noise of the DDC */
#define LVL_WIN       128                   /* = 2L of the frame detector         */
#define LVL_HOP       64
#define LVL_NWIN      ((RAW_PKT - LVL_WIN) / LVL_HOP + 1)
typedef struct {
    double pk;            /* max |bb|                                   */
    int    n_hi, n_clip;  /* samples above LVL_HI / LVL_CLIP            */
    double rn, rs;        /* R of the quietest window / 75th percentile */
    double crest;         /* pk / rms of the frame (rms from rs)        */
    int    present;       /* a frame is in the packet                   */
} lvl_t;
static void level_analyze(const u32 *buf, lvl_t *L)
{
    static double R[LVL_NWIN];
    static double m2[RAW_PKT];
    double pk2 = 0; int nh = 0, nc = 0;
    const double hi2 = LVL_HI * LVL_HI, cl2 = LVL_CLIP * LVL_CLIP;
    for (int k = 0; k < RAW_PKT; k++) {
        double re = (s16)(buf[k] & 0xFFFF), im = (s16)(buf[k] >> 16);
        double m = re * re + im * im;
        m2[k] = m;
        if (m > pk2) pk2 = m;
        if (m > hi2) nh++;
        if (m >= cl2) nc++;
    }
    for (int w = 0; w < LVL_NWIN; w++) {
        double a = 0;
        for (int k = 0; k < LVL_WIN; k++) a += m2[w * LVL_HOP + k];
        int j = w;                                   /* insertion sort, ascending */
        while (j > 0 && R[j - 1] > a) { R[j] = R[j - 1]; j--; }
        R[j] = a;
    }
    L->pk = sqrt(pk2); L->n_hi = nh; L->n_clip = nc;
    L->rn = R[1] < 1.0 ? 1.0 : R[1];
    L->rs = R[(3 * LVL_NWIN) / 4];
    L->present = (L->rs >= LVL_PRESENT * L->rn);
    L->crest = (L->rs > 0) ? L->pk / sqrt(L->rs / LVL_WIN) : 0.0;
}
static u32 rmin_target(const lvl_t *L)
{
    double t;
    if (L->present) {
        /* weak signal: stay 16x above the quietest window (false triggers were seen
         * at 8..10x), but never closer than 1/6 of the frame level */
        double lo = 16.0 * L->rn < L->rs / 6.0 ? 16.0 * L->rn : L->rs / 6.0;
        t = sqrt(L->rn * L->rs);
        if (t < L->rs / 32.0) t = L->rs / 32.0;
        if (t < lo) t = lo;
    } else if (S.nboff) {
        t = 6.0 * L->rs;               /* old bitstream / rejection off: rmin alone blocks the gap */
    } else {
        /* rejection on (bitstream rev 2): a tone / DC / hum in the gap can no longer trigger,
         * so rmin only has to sit above the quietest window. This keeps frames detectable
         * when a strong tone (rs < 2 rn) or a very weak signal makes the packet look silent. */
        t = 1.1 * L->rn;
    }
    if (t < RMIN_RN_K * L->rn) t = RMIN_RN_K * L->rn;   /* rev 3.7 */
    if (t < RMIN_FLOOR) t = RMIN_FLOOR;
    return rmin_sat(t);
}
/* AGC decision for one packet. c[0..2] = run-length counters (high, low, quiet)
 * kept by the caller. Returns the gain_shift change: -4 .. +2.
 *   clipping (>= 8 samples near full scale)        : -2 at once (-4 when crest < 1.6)
 *   >= 8 samples above LVL_HI in 2 packets         : -1
 *   crest factor of the frame below LVL_CREST_MIN  : -1 (same counter)
 *   frame present, peak < LVL_LO in 2 packets      : +1 (+2 when peak < LVL_LO / 4)
 *   silence: gain is held (the next transmission is probably as loud as the last).
 *            Only when the gain is below AGC_GAIN_IDLE it goes up 1 step per
 *            AGC_QUIET_PKTS silent packets (10 s), so that a signal that is below
 *            1 LSB at a very low gain is found again. */
#define AGC_QUIET_PKTS 20
#define AGC_GAIN_IDLE  2u
static double agc_pk0 = 0;      /* peak of the last packet with a frame, scaled to gain_shift 0 */
static int agc_step(const lvl_t *L, unsigned gain, int *c)
{
    if (L->present) agc_pk0 = L->pk / (double)(1u << gain);
    if (L->n_clip >= LVL_NSAMP) {                 /* crest < 1.6: far into saturation -> 4 steps */
        int d = (L->present && L->crest < LVL_CREST_HARD) ? 4 : 2;
        c[0] = c[1] = c[2] = 0;
        if (d > (int)gain) d = (int)gain;
        return -d;
    }
    if (L->n_hi >= LVL_NSAMP ||
        (L->present && L->pk > LVL_CREST_PK && L->crest < LVL_CREST_MIN)) {
        c[1] = c[2] = 0;
        if (++c[0] >= 2) { c[0] = 0; return gain >= 1 ? -1 : 0; }
        return 0;
    }
    c[0] = 0;
    if (!L->present) {
        c[1] = 0;
        if (++c[2] >= AGC_QUIET_PKTS) {
            c[2] = 0;
            /* only if the last frame stays below LVL_HI after the step (else the next one clips) */
            return (gain < AGC_GAIN_IDLE && agc_pk0 * (double)(1u << (gain + 1)) < LVL_HI) ? 1 : 0;
        }
        return 0;
    }
    c[2] = 0;
    if (L->pk < LVL_LO) {
        if (++c[1] >= 2) {
            c[1] = 0;
            if (gain >= AGC_GAIN_MAX) return 0;
            return (L->pk < LVL_LO / 4.0 && gain + 2 <= AGC_GAIN_MAX) ? 2 : 1;
        }
        return 0;
    }
    c[1] = 0;
    return 0;
}

/* ---------------- measurement helpers ------------------------------------ */
static unsigned long now_ms(void)          /* ARMv8 generic timer, no BSP header needed */
{
    unsigned long long cnt, frq;
    __asm__ volatile ("mrs %0, cntpct_el0" : "=r" (cnt));
    __asm__ volatile ("mrs %0, cntfrq_el0" : "=r" (frq));
    if (frq < 1000ULL) frq = 100000000ULL;   /* CNTFRQ not set: assume 100 MHz */
    return (unsigned long)(cnt / (frq / 1000ULL));
}
/* Known test payload (MATLAB ofdm_test_payloads.m, run_tx.m S.mode = 'test'):
 *   byte 0 = seq, 1 = 0xE5, 2 = 0, 3..221 = (29*k + 7) mod 256, 222..223 = CRC.
 * Bit errors are counted over bytes 1..221 = 1768 bits (seq and CRC excluded). */
#define TEST_MARK  0xE5
#define TEST_BITS  1768
static int popcount8(u8 v) { int n = 0; while (v) { n += v & 1; v >>= 1; } return n; }
static int test_biterr(const u8 *p)
{
    int e = popcount8((u8)(p[1] ^ TEST_MARK)) + popcount8(p[2]);
    for (int k = 3; k < 222; k++) e += popcount8((u8)(p[k] ^ (u8)(29 * k + 7)));
    return e;
}

/* rev 4.0: -DFEC_O2 (UserConfig.cmake USER_COMPILE_DEFINITIONS) compiles the decoders below with -O2 even
 * in a -O0 debug build; only needed if the 'g' stop line shows a decode time above ~100 ms. */
#if defined(FEC_O2) && defined(__GNUC__)
#pragma GCC push_options
#pragma GCC optimize ("O2")
#endif
/* FEC_BEGIN ------------------------------------------------------------------
 * (rev 4.0: the whitening table is part of this block, the soft decoder needs it; host test
 *  harnesses sw/tools/frame_decode_host.c and soft_decode_host.c compile this block.) */
static u8  whiten[FRAME_BYTES];
static void make_whiten(void)            /* PN9 x^9+x^5+1, seed 0x155, LSB first */
{
    unsigned s = 0x155;
    memset(whiten, 0, sizeof whiten);
    for (int k = 0; k < FRAME_BITS; k++) {
        unsigned fb = ((s >> 8) ^ (s >> 4)) & 1;
        if (s & 1) whiten[k >> 3] |= (u8)(1u << (k & 7));
        s = ((s << 1) | fb) & 0x1FF;
    }
}

/* ----------------------------------------------------------------------------
 * Rate-1/2 K=7 convolutional code, generators 133/171 (octal), tail-terminated.
 * Must match MATLAB ofdm_fec_frame.m / ofdm_fec_unframe.m:
 *   111 info bytes -> 888 bits (LSB first) + 2 pad + 6 tail = 896 bits
 *   encoder: reg = (b << 6) | state, out = parity(reg & 0133), parity(reg & 0171),
 *            state = reg >> 1
 *   block interleaver: coded bit k -> transmitted position (k % 112) * 16 + k / 112
 * Hard-decision Viterbi; the final path metric = number of channel bits corrected. */
#define FEC_INFO_BYTES  111
#define FEC_TEXT_BYTES  106
#define FEC_STEPS       896
#define FEC_CODED_BITS  1792
#define FEC_TEST_BITS   864          /* test payload bytes 1..108 */
static u8 fec_o0[128], fec_o1[128];
static unsigned long long fec_surv[FEC_STEPS];
static u8 fec_rx[FEC_CODED_BITS], fec_c[FEC_CODED_BITS], fec_u[FEC_STEPS];
static int fec_par7(unsigned v) { v &= 0x7Fu; v ^= v >> 4; v ^= v >> 2; v ^= v >> 1; return (int)(v & 1u); }
static void fec_init(void)
{
    for (unsigned r = 0; r < 128; r++) { fec_o0[r] = (u8)fec_par7(r & 0x5Bu); fec_o1[r] = (u8)fec_par7(r & 0x79u); }
}
/* in: 224 de-whitened bytes; out: 111 info bytes; returns channel bits corrected */
static int fec_decode(const u8 *in, u8 *out)
{
    unsigned pm[64], npm[64];
    for (int j = 0; j < FEC_CODED_BITS; j++) fec_rx[j] = (u8)((in[j >> 3] >> (j & 7)) & 1u);
    for (int k = 0; k < FEC_CODED_BITS; k++) fec_c[k] = fec_rx[(k % 112) * 16 + k / 112];
    for (int st = 0; st < 64; st++) pm[st] = st ? 100000u : 0u;
    for (int t = 0; t < FEC_STEPS; t++) {
        u8 a = fec_c[2 * t], b = fec_c[2 * t + 1];
        unsigned long long sv = 0;
        for (unsigned ns = 0; ns < 64; ns++) {
            unsigned bin = ns >> 5, s0 = (ns & 31u) << 1, s1 = s0 | 1u;
            unsigned r0 = (bin << 6) | s0, r1 = (bin << 6) | s1;
            unsigned m0 = pm[s0] + (unsigned)(fec_o0[r0] ^ a) + (unsigned)(fec_o1[r0] ^ b);
            unsigned m1 = pm[s1] + (unsigned)(fec_o0[r1] ^ a) + (unsigned)(fec_o1[r1] ^ b);
            if (m1 < m0) { npm[ns] = m1; sv |= 1ULL << ns; } else npm[ns] = m0;
        }
        fec_surv[t] = sv;
        for (int st = 0; st < 64; st++) pm[st] = npm[st];
    }
    unsigned st = 0;
    for (int t = FEC_STEPS - 1; t >= 0; t--) {
        fec_u[t] = (u8)(st >> 5);
        st = ((st & 31u) << 1) | (unsigned)((fec_surv[t] >> st) & 1ULL);
    }
    for (int i = 0; i < FEC_INFO_BYTES; i++) {
        u8 v = 0;
        for (int bt = 0; bt < 8; bt++) v |= (u8)(fec_u[8 * i + bt] << bt);
        out[i] = v;
    }
    return (int)pm[0];
}
static int fec_test_biterr(const u8 *q)
{
    int e = popcount8((u8)(q[1] ^ TEST_MARK)) + popcount8(q[2]);
    for (int k = 3; k < 109; k++) e += popcount8((u8)(q[k] ^ (u8)(29 * k + 7)));
    return e;
}

/* REP2 (rev 3.9): rate 1/2 + x2 frequency repetition. Must match MATLAB ofdm_rep2_frame.m,
 * ofdm_rep2_unframe.m and ofdm_rep2_map.m ('spread'):
 *   55 info bytes -> 440 bits (LSB first) + 2 pad + 6 tail = 448 bits -> encoder above -> 896
 *   coded bits. Coded bit k (j = k % 28, r = k / 28): data subcarrier i = 9 j % 28,
 *   u = (r + 5 j) % 32, symbol s = u % 16, I/Q q = u / 16 -> channel bit n = 112 s + 2 i + q,
 *   second copy at n + 56 (data subcarrier i + 28). Whitening is applied to the 1792 channel
 *   bits AFTER the repetition, like for every frame.
 *   Receiver: equal copies -> that bit, different copies -> erasure; hard-decision Viterbi
 *   whose branch metric skips erased bits (ties keep the branch from s0, as fec_decode).
 *   Path metric = non-erased bits corrected. */
#define R2_INFO_BYTES   55
#define R2_TEXT_BYTES   50
#define R2_STEPS        448
#define R2_CODED_BITS   896
#define R2_TEST_BITS    416          /* test payload bytes 1..52 */
#define R2_ERASED       2u
static u16 r2_pos[R2_CODED_BITS];
static void rep2_init(void)
{
    for (int k = 0; k < R2_CODED_BITS; k++) {
        int j = k % 28, r = k / 28, i = (9 * j) % 28, u = (r + 5 * j) % 32;
        r2_pos[k] = (u16)(112 * (u % 16) + 2 * i + u / 16);
    }
}
static unsigned r2_bm(u8 o, u8 c) { return (c == R2_ERASED) ? 0u : (unsigned)(o ^ c); }
/* in: 224 de-whitened bytes; out: 55 info bytes; *nerase = erased coded bits;
 * returns the non-erased channel bits corrected */
static int rep2_decode(const u8 *in, u8 *out, int *nerase)
{
    unsigned pm[64], npm[64];
    int ne = 0;
    for (int k = 0; k < R2_CODED_BITS; k++) {
        unsigned n = r2_pos[k], m = n + 56u;
        u8 a = (u8)((in[n >> 3] >> (n & 7u)) & 1u), b = (u8)((in[m >> 3] >> (m & 7u)) & 1u);
        if (a == b) fec_c[k] = a; else { fec_c[k] = (u8)R2_ERASED; ne++; }
    }
    for (int st = 0; st < 64; st++) pm[st] = st ? 100000u : 0u;
    for (int t = 0; t < R2_STEPS; t++) {
        u8 a = fec_c[2 * t], b = fec_c[2 * t + 1];
        unsigned long long sv = 0;
        for (unsigned ns = 0; ns < 64; ns++) {
            unsigned bin = ns >> 5, s0 = (ns & 31u) << 1, s1 = s0 | 1u;
            unsigned r0 = (bin << 6) | s0, r1 = (bin << 6) | s1;
            unsigned m0 = pm[s0] + r2_bm(fec_o0[r0], a) + r2_bm(fec_o1[r0], b);
            unsigned m1 = pm[s1] + r2_bm(fec_o0[r1], a) + r2_bm(fec_o1[r1], b);
            if (m1 < m0) { npm[ns] = m1; sv |= 1ULL << ns; } else npm[ns] = m0;
        }
        fec_surv[t] = sv;
        for (int st = 0; st < 64; st++) pm[st] = npm[st];
    }
    unsigned st = 0;
    for (int t = R2_STEPS - 1; t >= 0; t--) {
        fec_u[t] = (u8)(st >> 5);
        st = ((st & 31u) << 1) | (unsigned)((fec_surv[t] >> st) & 1ULL);
    }
    for (int i = 0; i < R2_INFO_BYTES; i++) {
        u8 v = 0;
        for (int bt = 0; bt < 8; bt++) v |= (u8)(fec_u[8 * i + bt] << bt);
        out[i] = v;
    }
    *nerase = ne;
    return (int)pm[0];
}
static int rep2_test_biterr(const u8 *q)
{
    int e = popcount8((u8)(q[1] ^ TEST_MARK)) + popcount8(q[2]);
    for (int k = 3; k < 53; k++) e += popcount8((u8)(q[k] ^ (u8)(29 * k + 7)));
    return e;
}

/* Decode one de-whitened 224-byte frame as type t (0 uncoded, 1 FEC, 2 REP2).
 * p (224 bytes) receives the frame (coded types: the info bytes, rest 0).
 * *nraw = channel bits corrected (FEC / REP2) or -1, *nerase = erased coded bits (REP2) or -1.
 * Returns 1 when the CRC of that type matches. */
static int frame_try(const u8 *d, int t, u8 *p, int *nraw, int *nerase)
{
    u8 q[FEC_INFO_BYTES];
    *nraw = -1; *nerase = -1;
    if (t == 0) {
        memcpy(p, d, FRAME_BYTES);
        return crc16(d, 222) == (u16)((d[222] << 8) | d[223]);
    }
    memset(p, 0, FRAME_BYTES);
    if (t == 1) {
        *nraw = fec_decode(d, q); memcpy(p, q, FEC_INFO_BYTES);
        return crc16(q, 109) == (u16)((q[109] << 8) | q[110]);
    }
    *nraw = rep2_decode(d, q, nerase); memcpy(p, q, R2_INFO_BYTES);
    return crc16(q, 53) == (u16)((q[53] << 8) | q[54]);
}
/* rev 3.9: the type 'expect' (S.fec) is tried first, then the others in the order 0, 1, 2;
 * the first type whose CRC matches is taken (MATLAB: ofdm_frame_decode.m).
 * *type = that type, or 'expect' (decoded again, for the printout) when none matched.
 * Returns 1 when a CRC matched. */
static int frame_decode(const u8 *d, int expect, u8 *p, int *type, int *nraw, int *nerase)
{
    int order[3];
    order[0] = expect;
    order[1] = (expect == 0) ? 1 : 0;
    order[2] = (expect == 2) ? 1 : 2;
    for (int i = 0; i < 3; i++)
        if (frame_try(d, order[i], p, nraw, nerase)) { *type = order[i]; return 1; }
    frame_try(d, expect, p, nraw, nerase);
    *type = expect;
    return 0;
}

/* ---------------- rev 4.0: soft decision (bitstream rev 5, soft_en = gpio_cfg bit 7) ------------
 * DMA frame = 1792 signed bytes: byte n = lambda of channel bit n (n = 112 s + 2 i + q, the index of
 * the hard bit), lambda = sat8(d >>> sh) in -127..127, lambda < 0 <=> hard bit 1 (ofdm_qpsk_demap,
 * SOFT_SH = 16, 'nrmf'; docs/ben_soft_design.md 1.3). Bit-exact MATLAB model: ofdm_soft_decode.m,
 * test matlab/test_soft_dec.m (C here = MATLAB on lambda from the phase A model, S0 and R2s).
 *   hard bits   : h[n] = (lambda[n] < 0) XOR PN9[n]  (= the rev 3.9 de-whitened frame d[]; computed
 *                 BEFORE the clamp, so the hard fallback sees exactly the bits of soft_en = 0)
 *   clamp       : c = floor(SOFT_CLAMP_K x median |lambda|) over the 1792 values of the frame (median of
 *                 an even count = mean of the 896th and 897th smallest), lambda -> [-c, c] ('K', default on)
 *   de-whitening: PN9[n] = 1 -> lambda[n] = -lambda[n]; then > 0 means bit 0
 *   S0  (FEC)   : coded bit k <- lambda[(k % 112) * 16 + k / 112], 896 trellis steps
 *   R2s (REP2)  : coded bit k <- lambda[pos1] + lambda[pos1 + 56] (int16, both copies added), 448 steps
 *   Viterbi     : same K=7 trellis as fec_decode; branch metric = sum of (out bit ? -lambda : +lambda),
 *                 maximised, int32 path metrics (start: state 0 = 0, others SV_NEG), ties keep the
 *                 branch from s0 (m1 > m0 to take s1), trace back from state 0.
 *   reported    : nraw   = channel bits whose hard bit differs from the codeword re-encoded from the
 *                          decoded info bytes (pad / tail 0, as the transmitter) = channel bit errors
 *                          (FEC: same meaning as the hard path metric; REP2: counts both copies)
 *                 nerase = REP2 only: coded bits with |lambda1 + lambda2| <= SOFT_LOWCONF ("soft erasure")
 *                 The same definitions are used for a frame that the hard fallback decoded. */
#define SOFT_BYTES      1792
#define SOFT_CLAMP_K    4
#define SOFT_LOWCONF    2
#define SV_NEG          (-(1 << 28))
static s16 sl_d[SOFT_BYTES];                 /* de-whitened, clamped lambda per channel bit */
static s16 sv_c[FEC_CODED_BITS];             /* soft value per coded bit (> 0 -> 0) */
static int soft_clip = -1;                   /* clamp level of the last frame (-1 = clamp off) */

/* lam: 1792 bytes from the DMA. d: 224 de-whitened hard bytes. Fills sl_d. Returns the clamp level or -1. */
static int soft_prep(const s8 *lam, int clamp, u8 *d)
{
    int c = -1;
    if (clamp) {
        unsigned h[129], cum = 0;
        int a = -1, b = -1;
        memset(h, 0, sizeof h);
        for (int n = 0; n < SOFT_BYTES; n++) { int v = lam[n]; h[v < 0 ? -v : v]++; }
        for (int v = 0; v <= 128; v++) {
            cum += h[v];
            if (a < 0 && cum >= SOFT_BYTES / 2) a = v;               /* 896th smallest */
            if (cum >= SOFT_BYTES / 2 + 1) { b = v; break; }         /* 897th smallest */
        }
        c = (SOFT_CLAMP_K * (a + b)) >> 1;                           /* floor(K x (a + b) / 2), a + b >= 0 */
    }
    memset(d, 0, FRAME_BYTES);
    for (int n = 0; n < SOFT_BYTES; n++) {
        int v = lam[n];
        unsigned w = (whiten[n >> 3] >> (n & 7)) & 1u;
        d[n >> 3] |= (u8)((((unsigned)(v < 0)) ^ w) << (n & 7));
        if (c >= 0) { if (v > c) v = c; else if (v < -c) v = -c; }
        sl_d[n] = (s16)(w ? -v : v);
    }
    soft_clip = c;
    return c;
}
static void sv_decode(int steps, u8 *out, int nbytes)
{
    s32 pm[64], npm[64];
    for (int st = 0; st < 64; st++) pm[st] = st ? SV_NEG : 0;
    for (int t = 0; t < steps; t++) {
        s32 a = sv_c[2 * t], b = sv_c[2 * t + 1];
        unsigned long long sv = 0;
        for (unsigned ns = 0; ns < 64; ns++) {
            unsigned bin = ns >> 5, s0 = (ns & 31u) << 1, s1 = s0 | 1u;
            unsigned r0 = (bin << 6) | s0, r1 = (bin << 6) | s1;
            s32 m0 = pm[s0] + (fec_o0[r0] ? -a : a) + (fec_o1[r0] ? -b : b);
            s32 m1 = pm[s1] + (fec_o0[r1] ? -a : a) + (fec_o1[r1] ? -b : b);
            if (m1 > m0) { npm[ns] = m1; sv |= 1ULL << ns; } else npm[ns] = m0;
        }
        fec_surv[t] = sv;
        for (int st = 0; st < 64; st++) pm[st] = npm[st];
    }
    unsigned st = 0;
    for (int t = steps - 1; t >= 0; t--) {
        fec_u[t] = (u8)(st >> 5);
        st = ((st & 31u) << 1) | (unsigned)((fec_surv[t] >> st) & 1ULL);
    }
    for (int i = 0; i < nbytes; i++) {
        u8 v = 0;
        for (int bt = 0; bt < 8; bt++) v |= (u8)(fec_u[8 * i + bt] << bt);
        out[i] = v;
    }
}
/* REP2: soft erasures of the current sl_d (|lambda1 + lambda2| <= SOFT_LOWCONF); fills sv_c */
static int r2_soft_values(void)
{
    int nl = 0;
    for (int k = 0; k < R2_CODED_BITS; k++) {
        int n = r2_pos[k], v = sl_d[n] + sl_d[n + 56];
        sv_c[k] = (s16)v;
        if (v <= SOFT_LOWCONF && v >= -SOFT_LOWCONF) nl++;
    }
    return nl;
}
/* channel bits of the de-whitened hard frame d that differ from the codeword of info q (type 1 / 2) */
static int chan_err(int t, const u8 *q, const u8 *d)
{
    int ninfo = t == 1 ? 8 * FEC_INFO_BYTES : 8 * R2_INFO_BYTES, steps = t == 1 ? FEC_STEPS : R2_STEPS, e = 0;
    unsigned st = 0;
    for (int i = 0; i < steps; i++) {
        unsigned b = i < ninfo ? (unsigned)((q[i >> 3] >> (i & 7)) & 1u) : 0u, reg = (b << 6) | st;
        unsigned c[2];
        c[0] = fec_o0[reg]; c[1] = fec_o1[reg];
        st = reg >> 1;
        for (int j = 0; j < 2; j++) {
            int k = 2 * i + j;
            if (t == 1) {
                int n = (k % 112) * 16 + k / 112;
                e += (int)(((d[n >> 3] >> (n & 7)) & 1u) != c[j]);
            } else {
                int n = r2_pos[k], m = n + 56;
                e += (int)(((d[n >> 3] >> (n & 7)) & 1u) != c[j]) + (int)(((d[m >> 3] >> (m & 7)) & 1u) != c[j]);
            }
        }
    }
    return e;
}
/* soft decode of the prepared frame (sl_d) as coded type t (1 FEC, 2 REP2); d = hard frame (for nraw) */
static int soft_try(int t, const u8 *d, u8 *p, int *nraw, int *nerase)
{
    u8 q[FEC_INFO_BYTES];
    int ok;
    memset(p, 0, FRAME_BYTES);
    if (t == 1) {
        for (int k = 0; k < FEC_CODED_BITS; k++) sv_c[k] = sl_d[(k % 112) * 16 + k / 112];
        sv_decode(FEC_STEPS, q, FEC_INFO_BYTES); memcpy(p, q, FEC_INFO_BYTES);
        ok = crc16(q, 109) == (u16)((q[109] << 8) | q[110]);
        *nerase = -1;
    } else {
        *nerase = r2_soft_values();
        sv_decode(R2_STEPS, q, R2_INFO_BYTES); memcpy(p, q, R2_INFO_BYTES);
        ok = crc16(q, 53) == (u16)((q[53] << 8) | q[54]);
    }
    *nraw = chan_err(t, q, d);
    return ok;
}
/* rev 4.0: one soft frame (1792 lambda bytes). Order: the type 'expect' first, then the others as
 * frame_decode (0, 1, 2); coded types soft, uncoded = CRC of the hard bits. If no CRC matched (and
 * SOFT_NO_HARD_FALLBACK is not defined): the coded types again with the rev 3.9 hard decoders on the
 * hard bits (erasure Viterbi for REP2), same order. None: 'expect' again (soft if coded) for the printout.
 * *path = 1 soft Viterbi, 0 hard decision. p, *type, *nraw, *nerase as frame_decode (definitions above). */
static int frame_decode_soft(const s8 *lam, int expect, int clamp, u8 *p, int *type, int *nraw, int *nerase, int *path)
{
    u8 d[FRAME_BYTES];
    int order[3];
    order[0] = expect;
    order[1] = (expect == 0) ? 1 : 0;
    order[2] = (expect == 2) ? 1 : 2;
    soft_prep(lam, clamp, d);
    for (int i = 0; i < 3; i++) {
        int t = order[i];
        if (t == 0) {
            if (frame_try(d, 0, p, nraw, nerase)) { *type = 0; *path = 0; return 1; }
        } else if (soft_try(t, d, p, nraw, nerase)) { *type = t; *path = 1; return 1; }
    }
#ifndef SOFT_NO_HARD_FALLBACK
    for (int i = 0; i < 3; i++) {
        int t = order[i];
        if (t == 0) continue;
        if (frame_try(d, t, p, nraw, nerase)) {
            *nraw = chan_err(t, p, d);
            *nerase = (t == 2) ? r2_soft_values() : -1;
            *type = t; *path = 0; return 1;
        }
    }
#endif
    *type = expect;
    if (expect == 0) { frame_try(d, 0, p, nraw, nerase); *path = 0; }
    else             { soft_try(expect, d, p, nraw, nerase); *path = 1; }
    return 0;
}
/* FEC_END -------------------------------------------------------------------- */
#if defined(FEC_O2) && defined(__GNUC__)
#pragma GCC pop_options
#endif

static void cmd_run(void)
{
    static u8 seg[256][220]; static u8 seglen[256]; static u8 have[256];
    static u8 msg_cur[256 * 220], msg_last[256 * 220];
    int msg_last_len = -1, msg_rep = 0;
    int nok = 0, nbad = 0, nfr_msg = 0;
    unsigned long berr = 0, bits = 0, rawerr = 0, rawbits = 0, t0 = now_ms();
    /* level monitor / auto level state */
    lvl_t L;
    int tap_ok = 1, tap_err = 0, skip = 0, pend = 0, npk = 0, nchg = 0;
    int agc_cnt[3] = { 0, 0, 0 };
    unsigned long pend_t = 0, clip_t = 0, ok_t = 0;     /* ok_t: time of the last good frame */
    double pend_pk = 0, pend_cr = 0, pk_max = 0, pk_last = 0, cr_last = 0;
    /* rev 4.0: frames decoded OK by the soft Viterbi / by hard decision (soft frames only), decode time */
    static s8 lam[FRAME_SOFT_BYTES];
    int nsoft = 0, nhard = 0, ndec = 0;
    XTime dec_sum = 0, dec_max = 0;

    memset(have, 0, sizeof have);
    S.sync_en = 0; S.tap_en = 0; cfg_write();
    int stale = dma_drain(DMA_BITS, 20);                /* frames left in fifo_bits */
    if (stale) printf("(discarded %d old frame(s) left in the FIFO)\r\n", stale);
    dma_reset(DMA_BITS);
    dma_drain(DMA_RAW, 20);                             /* leftovers of an aborted capture */
    dma_reset(DMA_RAW);
    u32 st1 = Xil_In32(GPIO_STAT + GPIO_DATA), st2 = Xil_In32(GPIO_STAT + GPIO2_DATA);
    printf("Receiving... (any key = stop)  rmin %lu  gain_shift %u%s\r\n",
           (unsigned long)S.rmin, S.gain, S.test ? "  TEST MODE" : "");
    if (S.fec == 1) printf("FEC ON (rate 1/2, Viterbi)\r\n");
    if (S.fec == 2) printf("FEC REP2 (rate 1/2 + x2 frequency repetition, erasure Viterbi)\r\n");
    if (S.soft && pl_soft)
        printf("SOFT ON (8-bit lambda, soft Viterbi%s, hard fallback)\r\n", S.clamp ? ", clamp 4 x median" : "");
    if (S.agc && S.verbose) printf("# auto level ON: gain_shift and rmin follow the signal ('a' = off)\r\n");
    if (!S.test && !S.verbose) printf("(compact display: 'v' in the menu shows text per frame and AGC info)\r\n");
    if (S.test) printf("F,t_ms,seq,crc_ok,cfo_hz,bit_err,bytes,raw_err\r\n");
    /* rev 4.0: always armed for a soft frame (1792 bytes); a hard frame ends early (TLAST) and
     * S2MM_LEN tells which one came. The PL latches soft_en at the first data symbol of a frame, so
     * after 'S' the first frame may still have the old length: each frame is decoded by its length. */
    dma_arm(DMA_BITS, bits_buf, FRAME_SOFT_BYTES);
    dma_arm(DMA_RAW, raw_buf, RAW_PKT * 4);             /* arm before enabling the tap */
    S.sync_en = 1; S.tap_en = 1; cfg_write();
    while (!key_ready()) {
        /* ---- raw tap: one packet per 0.512 s -> level, AGC, rmin ---------- */
        if (tap_ok) {
            int rr = dma_done(DMA_RAW);
            if (rr < 0) {
                dma_reset(DMA_RAW);
                if (++tap_err > 3) { tap_ok = 0; printf("# level monitor off (raw DMA errors)\r\n"); }
                else dma_arm(DMA_RAW, raw_buf, RAW_PKT * 4);
            } else if (rr == 1) {
                Xil_DCacheInvalidateRange((UINTPTR)raw_buf, RAW_PKT * 4);
                level_analyze(raw_buf, &L);
                dma_arm(DMA_RAW, raw_buf, RAW_PKT * 4);
                if (skip) skip--;                        /* packet spans a gain change */
                else if (!pend) {
                    unsigned long tn = now_ms();
                    npk++; pk_last = L.pk; if (L.pk > pk_max) pk_max = L.pk;
                    if (L.present) cr_last = L.crest;
                    if (L.n_clip >= LVL_NSAMP && (!S.agc || S.gain == 0) && (!clip_t || tn - clip_t > 5000)) {
                        clip_t = tn ? tn : 1;
                        printf("# CLIP: input saturates (peak %.0f, limit %.0f): %s\r\n", L.pk, LVL_FS,
                               S.agc ? "lower S.amp or the amplifier" : "lower gain_shift ('-') or S.amp, or 'a'");
                    }
                    if (S.agc) {
                        int dg = agc_step(&L, S.gain, agc_cnt);
                        if (dg) { pend = dg; pend_t = tn; pend_pk = L.pk; pend_cr = L.crest; }
                        else {
                            double t = (double)S.rmin, lo;
                            const char *why = L.present ? "frame" : "silence";
                            if (L.present || !ok_t || tn - ok_t > 2000) {
                                /* "silence" is only believed when no good frame came for 2 s:
                                 * at low SNR a packet with a frame can look like silence */
                                double tt = (double)rmin_target(&L);
                                /* up only on a 2x change, down already on 1.3x: a too high rmin loses frames */
                                if (tt > 2.0 * t || 1.3 * tt < t) t = tt;
                            }
                            /* rev 3.7: one misjudged packet must not drop rmin to the floor */
                            if (t < (double)S.rmin / RMIN_DOWN_MAX) t = (double)S.rmin / RMIN_DOWN_MAX;
                            /* rev 3.7: never below 4 x the noise of this packet (quietest window) */
                            lo = RMIN_RN_K * L.rn;
                            if (lo < RMIN_FLOOR) lo = RMIN_FLOOR;
                            if (t < lo) { t = lo; why = "noise floor"; }
                            u32 tu = rmin_sat(t);
                            if (tu != S.rmin) {
                                if (S.verbose) printf("# rmin %lu to %lu (%s, Rn %.0f, Rs %.0f)\r\n", (unsigned long)S.rmin,
                                       (unsigned long)tu, why, L.rn, L.rs);
                                S.rmin = tu; cfg_write();
                            }
                        }
                    }
                }
            }
        }
        int r = dma_done(DMA_BITS);
        if (r < 0) { printf("DMA error SR=0x%08lx\r\n", (unsigned long)Xil_In32(DMA_BITS + S2MM_SR));
                     dma_reset(DMA_BITS); dma_arm(DMA_BITS, bits_buf, FRAME_SOFT_BYTES); continue; }
        if (r == 0) {
            if (!pend || now_ms() - pend_t <= 600) continue;
            /* a gain change is pending and no frame came for 0.6 s: change now */
        } else {
            Xil_DCacheInvalidateRange((UINTPTR)bits_buf, FRAME_SOFT_BYTES);
            u32 got = Xil_In32(DMA_BITS + S2MM_LEN);
            int sfr = (got == FRAME_SOFT_BYTES);            /* rev 4.0: soft frame (lambda bytes) */
            u8 d[FRAME_BYTES], p[FRAME_BYTES];
            if (sfr) memcpy(lam, bits_buf, FRAME_SOFT_BYTES);
            else for (int k = 0; k < FRAME_BYTES; k++) d[k] = bits_buf[k] ^ whiten[k];
            dma_arm(DMA_BITS, bits_buf, FRAME_SOFT_BYTES);  /* re-arm early */

            int ftype = 0, nraw = -1, nerase = -1, path = 0, ok;
            XTime ta, tb;
            XTime_GetTime(&ta);
            if (sfr) ok = frame_decode_soft(lam, (int)S.fec, (int)S.clamp, p, &ftype, &nraw, &nerase, &path);
            else     ok = frame_decode(d, (int)S.fec, p, &ftype, &nraw, &nerase) && (got == FRAME_BYTES);
            XTime_GetTime(&tb);
            dec_sum += tb - ta; if (tb - ta > dec_max) dec_max = tb - ta; ndec++;
            if (ok && sfr) { if (path) nsoft++; else nhard++; }
            int maxlen = ftype == 1 ? FEC_TEXT_BYTES : ftype == 2 ? R2_TEXT_BYTES : 219;
            s16 ph = (s16)(Xil_In32(GPIO_STAT + GPIO_DATA) >> 16);
            int len = p[2] > maxlen ? maxlen : p[2];
            char txt[220]; memcpy(txt, &p[3], len); txt[len] = 0;
            if (ok) nok++; else nbad++;
            unsigned long tf = now_ms() - t0;
            if (ok) ok_t = tf + t0 ? tf + t0 : 1;
            if (S.test) {                                    /* machine-readable line */
                int e = ftype == 1 ? fec_test_biterr(p) : ftype == 2 ? rep2_test_biterr(p) : test_biterr(p);
                berr += (unsigned long)e;
                bits += ftype == 1 ? FEC_TEST_BITS : ftype == 2 ? R2_TEST_BITS : TEST_BITS;
                if (nraw >= 0) {                             /* soft frame: nraw = channel bit errors (rev 4.0) */
                    rawerr += (unsigned long)(sfr ? nraw : nerase >= 0 ? nerase + 2 * nraw : nraw);
                    rawbits += FEC_CODED_BITS;
                }
                if (nerase >= 0)                             /* REP2: 9th field = erased coded bits */
                    printf("F,%lu,%u,%d,%+.2f,%d,%lu,%d,%d\r\n", tf, p[0], ok, ph / 8192.0 * DF, e,
                           (unsigned long)got, nraw, nerase);
                else
                    printf("F,%lu,%u,%d,%+.2f,%d,%lu,%d\r\n", tf, p[0], ok, ph / 8192.0 * DF, e,
                           (unsigned long)got, nraw >= 0 ? nraw : e);
            } else {
                if (S.verbose)
                    printf("[%s] t %7lu ms seq %3u/%u len %3d CFO %+6.2f Hz  bytes %lu  \"%s\"",
                           ok ? "OK " : "BAD", tf, p[0], p[1], len, ph / 8192.0 * DF, (unsigned long)got,
                           ok ? txt : "");
                else                                         /* same fields (rx_log.m parses them), no text */
                    printf("[%s] t %lu ms seq %u/%u len %d CFO %+.2f Hz bytes %lu",
                           ok ? "OK " : "BAD", tf, p[0], ok ? p[1] : 0, ok ? len : 0, ph / 8192.0 * DF,
                           (unsigned long)got);
                if (nraw >= 0) printf("  fixed %d", nraw);
                if (nerase >= 0) printf("  erased %d", nerase);
                if (ok && ftype != (int)S.fec) printf("  (%s frame)", ftype == 1 ? "FEC" : ftype == 2 ? "REP2" : "uncoded");
                if (sfr) printf(path ? "  soft" : "  hard");          /* rev 4.0: soft frames only */
                printf("\r\n");
                if (ok && p[1] > 0 && p[0] < p[1]) {        /* assemble multi-frame text */
                    if (!have[p[0]]) { have[p[0]] = 1; memcpy(seg[p[0]], &p[3], len); seglen[p[0]] = (u8)len; nfr_msg++; }
                    if (nfr_msg >= p[1]) {
                        /* message = concatenated segments; compare with the last one printed */
                        int mlen = 0, same;
                        for (int f = 0; f < p[1]; f++) {
                            if (mlen + seglen[f] > (int)sizeof msg_cur) break;
                            memcpy(&msg_cur[mlen], seg[f], seglen[f]); mlen += seglen[f];
                        }
                        same = (mlen == msg_last_len && memcmp(msg_cur, msg_last, (size_t)mlen) == 0);
                        if (same && !S.verbose) {
                            printf(">>> message repeated (%d), same as above\r\n", ++msg_rep);
                        } else {
                            if (!S.verbose) printf("------------------------------------------------------------\r\n");
                            printf(">>> message complete (%d frames): ", p[1]);
                            for (int k = 0; k < mlen; k++) putchar(msg_cur[k]);
                            printf("\r\n");
                            if (!S.verbose) printf("------------------------------------------------------------\r\n");
                            memcpy(msg_last, msg_cur, (size_t)mlen); msg_last_len = mlen; msg_rep = 1;
                        }
                        memset(have, 0, sizeof have); nfr_msg = 0;
                    }
                }
            }
        }
        if (pend) {                                         /* a frame just ended (gap), or timeout */
            int g = (int)S.gain + pend;
            if (g < 0) g = 0;
            if (g > (int)AGC_GAIN_MAX) g = (int)AGC_GAIN_MAX;
            double f = (g >= (int)S.gain) ? (double)(1u << (2 * (g - (int)S.gain)))
                                          : 1.0 / (double)(1u << (2 * ((int)S.gain - g)));
            if (S.verbose) printf("# AGC gain_shift %u to %d (peak %.0f of %.0f, crest %.1f)\r\n", S.gain, g, pend_pk, LVL_FS, pend_cr);
            f *= (double)S.rmin;
            S.rmin = rmin_sat(f < RMIN_FLOOR ? RMIN_FLOOR : f);
            S.gain = (unsigned)g; cfg_write();
            pend = 0; skip = 1; agc_cnt[0] = agc_cnt[1] = agc_cnt[2] = 0; nchg++;
        }
    }
    key_get();
    S.sync_en = 0; S.tap_en = 0; cfg_write();           /* detector idle in the menu */
    u32 e1 = Xil_In32(GPIO_STAT + GPIO_DATA), e2 = Xil_In32(GPIO_STAT + GPIO2_DATA);
    double tps = (double)COUNTS_PER_SECOND / 1000.0;   /* XTime ticks per ms */
    printf("stopped: %d OK, %d CRC errors | detected %u, demapped %u, I2S drops %u | soft %d, hard %d | decode avg %.2f ms, max %.2f ms\r\n",
           nok, nbad, (unsigned)((e1 - st1) & 0xFFFF), (unsigned)((e2 - st2) & DEMAP_CNT_MASK),
           (unsigned)(((e2 >> 16) - (st2 >> 16)) & 0xFFFF), nsoft, nhard,
           ndec ? (double)dec_sum / (double)ndec / tps : 0.0, (double)dec_max / tps);
    if (S.test && bits)
        printf("test: %lu bit errors / %lu bits, BER %.2e, frames with errors %d of %d\r\n",
               berr, bits, (double)berr / (double)bits, nbad, nok + nbad);
    if (rawbits)
        printf("fec: %lu channel bit errors corrected / %lu coded bits, channel BER %.2e\r\n",
               rawerr, rawbits, (double)rawerr / (double)rawbits);
    if (npk)
        printf("level: last peak %.0f, max %.0f of %.0f, crest %.1f | gain_shift %u, rmin %lu, auto %s, %d gain change(s)\r\n",
               pk_last, pk_max, LVL_FS, cr_last, S.gain, (unsigned long)S.rmin, S.agc ? "on" : "off", nchg);
    dma_drain(DMA_RAW, 800);                            /* the tap finishes its last packet */
}

static void help(void)
{
    printf("\r\n--- OFDM 33 kHz RX (ZCU104) ---\r\n"
           " h help   s status   n noise->rmin   l level (33 kHz tone)   d raw dump\r\n"
           " D raw capture to DDR only (up to 64 packets), prints RAWMEM <addr> <words> for XSCT get_raw.tcl\r\n"
           " m monitor tone (level + frequency, one CSV line per 0.5 s)\r\n"
           " k test mode (known payload, bit-error count in 'g')   e frame type tried first: off -> FEC -> REP2\r\n"
           " a auto level (AGC: gain_shift + rmin follow the signal; '+' '-' 'r' 'n' switch it off)\r\n"
           " p narrow-band rejection on/off (needs bitstream rev 2: tone / DC in the gap no longer triggers)\r\n"
           " f LTF repeat: extra LTF every N data symbols (0 = off, 4 or 8; needs bitstream rev 3, TX must match)\r\n"
           " v display in 'g': compact (default) / verbose (text per frame, AGC info)\r\n"
           " S soft decision on/off (8-bit lambda + soft Viterbi; needs bitstream rev 5)\r\n"
           " K clamp of the soft values at 4 x median |lambda| on/off (default on)\r\n"
           " g receive frames    +/- gain_shift   t thr   r rmin   o toffs   b bb_shift   c L/R\r\n"
           " (frame detector runs only inside 'g'; counters are printed when 'g' stops)\r\n");
}

/* a manual gain / rmin command means the user (or a script) wants fixed settings */
static void agc_manual(const char *cmd)
{
    if (!S.agc) return;
    S.agc = 0;
    printf("auto level off (manual '%s'); 'a' turns it on again\r\n", cmd);
}

int main(void)
{
    Xil_DCacheEnable();
    printf("\r\n\r\nOFDM33 RX app rev 4.0 (" __DATE__ " " __TIME__ ")  (I2S 0x%08lx, DMA bits 0x%08lx raw 0x%08lx, GPIO 0x%08lx/0x%08lx)\r\n",
           (unsigned long)I2S_BASE, (unsigned long)DMA_BITS, (unsigned long)DMA_RAW,
           (unsigned long)GPIO_CFG, (unsigned long)GPIO_STAT);
    make_whiten();
    fec_init();
    rep2_init();
    S.sync_en = 0; cfg_write();
    i2s_init();
    dma_reset(DMA_BITS); dma_reset(DMA_RAW);
    usleep(100000);
    S.sync_en = 0; cfg_write();          /* frame detector runs only inside 'g' */
    pl_soft = pl_soft_probe();           /* rev 4.0: soft output in the PL? (bitstream rev 5) */
    S.soft = pl_soft;                    /* default: soft on when the PL has it */
    cfg_write();
    if (!pl_soft)
        printf("# PL without soft output (bitstream rev 4 or older): hard decision only, 'S' is not available\r\n");
    help(); cmd_status();
    while (1) {
        printf("> "); fflush(stdout);
        char c = key_get(); printf("%c\r\n", c);
        switch (c) {
            case 'h': help(); break;
            case 's': cmd_status(); break;
            case 'n': cmd_noise(); agc_manual("n"); break;
            case 'l': cmd_level(); break;
            case 'd': cmd_dump(); break;
            case 'D': cmd_dump_mem(); break;
            case 'm': cmd_monitor(); break;
            case 'g': cmd_run(); break;
            case '+': if (S.gain < 15) { S.gain++; S.rmin = rmin_sat(4.0 * S.rmin); }
                      cfg_write(); printf("gain_shift %u  (rmin -> %lu)\r\n", S.gain, (unsigned long)S.rmin);
                      agc_manual("+"); break;
            case '-': if (S.gain > 0)  { S.gain--; S.rmin = rmin_sat(S.rmin / 4.0); }
                      cfg_write(); printf("gain_shift %u  (rmin -> %lu)\r\n", S.gain, (unsigned long)S.rmin);
                      agc_manual("-"); break;
            case 'p': S.nboff ^= 1u; cfg_write();
                      printf("narrow-band rejection %s (bitstream rev 2 or later)\r\n", S.nboff ? "off" : "ON"); break;
            case 'f': S.ltf = (unsigned)read_int("LTF repeat period (0 = off, 4, 8)", (int)S.ltf) & 15u; cfg_write();
                      printf("LTF repeat %u (bitstream rev 3 or later; transmitter must use the same value)\r\n", S.ltf); break;
            case 'v': S.verbose ^= 1u;
                      printf("display in 'g': %s\r\n", S.verbose ? "VERBOSE (text per frame, AGC/rmin info)" : "compact"); break;
            case 'a': S.agc ^= 1u;
                      printf("auto level %s (AGC + rmin from the measured level while 'g' runs)\r\n", S.agc ? "ON" : "off"); break;
            case 't': S.thr = (unsigned)read_int("thr (1/256, e.g. 150)", S.thr) & 255; cfg_write(); break;
            case 'o': S.toffs = read_int("toffs (samples, signed)", S.toffs); cfg_write(); break;
            case 'b': S.bbsh = (unsigned)read_int("bb_shift 0..7", S.bbsh) & 7; cfg_write(); break;
            case 'c': S.ch ^= 1; cfg_write(); printf("ADC channel %c\r\n", S.ch ? 'R' : 'L'); break;
            case 'S': if (!pl_soft) { printf("soft mode: PL khong ho tro (bitstream rev 4 or older, needs rev 5)\r\n"); break; }
                      S.soft ^= 1u; cfg_write();
                      printf("soft mode %s\r\n", S.soft ? "ON (8-bit lambda, soft Viterbi, hard fallback)" : "off (hard bits, as rev 3.9)");
                      break;
            case 'K': S.clamp ^= 1u;
                      printf("soft clamp %s\r\n", S.clamp ? "ON (|lambda| <= 4 x median of the frame)" : "off"); break;
            case 'k': S.test ^= 1u;
                      printf("test mode %s (MATLAB run_tx.m: S.mode = 'test')\r\n", S.test ? "ON" : "off"); break;
            case 'e': S.fec = (S.fec + 1u) % 3u;           /* rev 3.9: off -> FEC -> REP2 -> off */
                      if (S.fec == 2) printf("FEC REP2 (MATLAB run_tx.m: S.fec = 'rep2')\r\n");
                      else            printf("FEC %s (MATLAB run_tx.m: S.fec = true)\r\n", S.fec ? "ON" : "off");
                      break;
            case 'r': S.rmin = (u32)read_int("rmin", (int)S.rmin); cfg_write(); agc_manual("r"); break;
            default: break;
        }
    }
    return 0;
}

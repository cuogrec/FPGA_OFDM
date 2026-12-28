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
 *    R  second receiver RX2 on/off (rev 4.1)              C  RX2 combining of repeated frames on/off
 *    a  auto level on/off: AGC picks gain_shift and rmin from the measured level
 *    + / -  gain_shift up / down      t  threshold   o  timing offset
 *    b  bb_shift                      c  ADC channel L/R     r  rmin
 *
 *  Rev 4.4 (28/12/2026), runs on bitstream rev 4 and rev 5 (docs/CLAUDE_TASK_RX2D.md):
 *    * RX2 step (C), only for a frame that every earlier step failed to decode: the channel is tracked from symbol
 *      to symbol (at most 24 taps, Kalman filter) in up to 8 rounds with a max-log-MAP decoder. For a moving
 *      transducer, where the channel of the LTF is wrong after a few symbols (docs/rx2/SIM_RX2.md, block 4).
 *      Column <how> of the X lines: 6 = first pass, 7 .. 14 = rounds. One frame may take up to about 100 ms.
 *    * the test after a CRC match also checks the content of a frame (known bytes of a test frame; UTF-8 text
 *      without control characters, zeros after it), because more decoding tries mean more chance CRC matches.
 *      Only the RX2 block (docs/rx2/rx2_block.c) and the number of steps in rxq_step() changed: same commands,
 *      same printed lines, same PL path as rev 4.1 .. 4.3.
 *
 *  Rev 4.3 (25/12/2026), runs on bitstream rev 4 and rev 5 (docs/CLAUDE_TASK_RX2C.md):
 *    * RX2 low-pass filters the raw baseband before the frame search (25 taps, 31-35 kHz stay, -50 dB from
 *      3 kHz off the carrier). Rev 4.2 lost every weak frame while the 30 kHz tone of the tank was on
 *      (docs/MEAS_20261224_RX2.md), because the matched filter divides by the energy of the whole 8 kHz.
 *      Threshold of the matched filter 0.09 -> 0.11. Only the RX2 block (docs/rx2/rx2_block.c) changed: same
 *      commands, same printed lines, same PL path as rev 4.1 and 4.2; t_ms of RX2 frames is 1.5 ms later.
 *
 *  Rev 4.2 (23/12/2026), runs on bitstream rev 4 and rev 5 (docs/CLAUDE_TASK_RX2B.md):
 *    * RX2 searches a CFO range of +-48 Hz (was +-12 Hz), so it also finds frames while the distance changes
 *      by up to +-2.2 m/s (22 Hz per m/s at 33 kHz); rev 4.1 found no frame from about 1.5 m/s on. Matched
 *      filter in 8 segments of 40 samples, 25 CFO steps; the CFO search is skipped where the metric cannot
 *      reach the threshold. Only the RX2 block (docs/rx2/rx2_block.c) changed: same commands, same printed
 *      lines, same PL path as rev 4.1.
 *
 *  Rev 4.1 (22/12/2026), runs on bitstream rev 4 and rev 5 (docs/CLAUDE_TASK_RX2.md phase B):
 *    * second receiver RX2 on the A53: 'g' already receives the whole raw baseband (tap -> dma_raw) for the
 *      level meter; RX2 finds and decodes the frames again from these samples with a better channel estimate
 *      and phase tracking (block copied unchanged from docs/rx2/rx2_block.c, host regression
 *      matlab/test_rx2_host.m). The PL path is unchanged and always served first. FEC and REP2 frames only,
 *      only with ltf 0. New commands: 'R' RX2 on/off, 'C' combining on/off (both on after reset).
 *    * raw tap in 'g': ring of 8 packets instead of one buffer; the DMA is armed again before the packet is
 *      analysed. RX2 takes the packets in order when both DMAs are idle; when it is 7 packets behind it
 *      starts again from the newest one ("overrun" in the stop line).
 *    * text mode: a frame that only RX2 decoded is printed like the others, "bytes 0  fixed <channel bit
 *      errors>" and "  rx2" at the end ("  rx2 x<n>" = n transmissions added up), and goes into the same
 *      message; frames the PL path decoded too are not printed again. Test mode: one line per RX2 frame,
 *          X,t_ms,seq,ok,cfo_hz,bit_err,M,chan_err,snr_db,type,how,ncomb,ms
 *      (frame wrong: seq, bit_err, chan_err = -1; never combined). The F lines are unchanged.
 *      Stop line "rx2: ..."; 's' adds "rx2 0|1  comb 0|1".
 *    * defaults gain_shift 2 -> 7, rmin 4000 -> 10500 (tank 22/12: gain 7 is worth 7 dB over gain 4); the
 *      AGC may use gain 7 and returns to it during silence, 60 s after the last frame even when that frame
 *      was strong (docs/MEAS_20261222_SOFT.md).
 *    * 'n' measures 4 packets and takes the median window, so a short noise burst no longer raises rmin;
 *      extra lines "# noise per packet: ..." and "# noise is not steady".
 *    * the decoders are always compiled with -O2 (RX2 decodes a frame up to 9 times); FEC_O2 is gone.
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
    unsigned rx2;       /* rev 4.1: 1 = second receiver on the raw baseband (RX2) */
    unsigned comb;      /* rev 4.1: 1 = RX2 adds up the repeats of a failed frame (text mode only) */
} S = { 7, 0, 1, 0, 180, 0, 2, 10500, 0, 1, 1, 0, 0, 0, 0, 1, 1, 1 };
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

/* rev 4.1: 4 packets (2 s). R_noise = median over windows of 128 samples (as the frame detector, step 64), so a
 * noise burst shorter than half the time does not raise rmin. Per packet: 128 x mean power (shows the burst). */
#define NOISE_NPKT 4
#define NOISE_NWIN 63                       /* windows per packet: (4096 - 128) / 64 + 1 */
static int cmp_double(const void *a, const void *b)
{
    double x = *(const double *)a, y = *(const double *)b;
    return x < y ? -1 : x > y;
}
static void cmd_noise(void)
{
    static double w[NOISE_NPKT * NOISE_NWIN];
    double rp[NOISE_NPKT], pk = 0, lo = 0, hi = 0;
    int nw = 0;
    if (!raw_capture(NOISE_NPKT)) return;
    for (int p = 0; p < NOISE_NPKT; p++) {
        const u32 *b = &raw_buf[p * RAW_PKT];
        double e = 0;
        for (int k = 0; k < RAW_PKT; k++) {
            double re = (s16)(b[k] & 0xFFFF), im = (s16)(b[k] >> 16), m = re * re + im * im;
            e += m; if (m > pk) pk = m;
        }
        rp[p] = 128.0 * e / RAW_PKT;
        if (p == 0 || rp[p] < lo) lo = rp[p];
        if (p == 0 || rp[p] > hi) hi = rp[p];
        for (int h = 0; h < NOISE_NWIN; h++) {
            double x = 0;
            for (int k = 64 * h; k < 64 * h + 128; k++) {
                double re = (s16)(b[k] & 0xFFFF), im = (s16)(b[k] >> 16);
                x += re * re + im * im;
            }
            w[nw++] = x;
        }
    }
    qsort(w, (size_t)nw, sizeof w[0], cmp_double);
    double R = 0.5 * (w[nw / 2 - 1] + w[nw / 2]);
    pk = sqrt(pk);
    u32 rmin = rmin_sat(8.0 * R);
    S.rmin = rmin; cfg_write();
    printf("Noise: rms %.1f LSB, peak %.0f, R_noise %.0f -> rmin = %lu (8x)\r\n",
           sqrt(R / 128.0), pk, R, (unsigned long)rmin);
    printf("# noise per packet: R %.0f %.0f %.0f %.0f\r\n", rp[0], rp[1], rp[2], rp[3]);
    if (hi > 2.0 * lo) printf("# noise is not steady\r\n");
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
    printf("gain_shift %u  ch %c  sync_en %u  thr %u (%.2f)  toffs %d  bb_shift %u  rmin %lu  test %u  fec %u  agc %u  nb %u  ltf %u  verbose %u  soft %u  clamp %u  pl %u  rx2 %u  comb %u\r\n",
           S.gain, S.ch ? 'R' : 'L', S.sync_en, S.thr, S.thr / 256.0, S.toffs, S.bbsh,
           (unsigned long)S.rmin, S.test, S.fec, S.agc, S.nboff ? 0u : 1u, S.ltf, S.verbose,
           (S.soft && pl_soft) ? 1u : 0u, S.clamp, pl_soft ? 5u : 4u, S.rx2, S.comb);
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
#define AGC_GAIN_MAX  7u                    /* rev 4.1: was 6 (rounding noise of the DDC: 0.3 dB at gain 7) */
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
 *            1 LSB at a very low gain is found again.
 *            rev 3.6: not when the last frame would then come above LVL_HI; rev 4.1: this
 *            condition is dropped after AGC_FORGET_PKTS silent packets in a row (60 s),
 *            else the gain would never come back to 7 after one strong transmission. */
#define AGC_QUIET_PKTS 20
#define AGC_GAIN_IDLE  7u       /* rev 4.1: was 2 */
#define AGC_FORGET_PKTS 117
static int    agc_nsil = 0;     /* silent packets since the last one with a frame */
static double agc_pk0 = 0;      /* peak of the last packet with a frame, scaled to gain_shift 0 */
static int agc_step(const lvl_t *L, unsigned gain, int *c)
{
    if (L->present) { agc_pk0 = L->pk / (double)(1u << gain); agc_nsil = 0; }
    else if (agc_nsil < AGC_FORGET_PKTS) agc_nsil++;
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
            return (gain < AGC_GAIN_IDLE &&
                    (agc_nsil >= AGC_FORGET_PKTS || agc_pk0 * (double)(1u << (gain + 1)) < LVL_HI)) ? 1 : 0;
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

/* rev 4.1: the decoders and RX2 below are always compiled with -O2, also in a -O0 debug build (rev 4.0: only
 * with -DFEC_O2). Integer arithmetic only in the decoders, so the results do not depend on it. */
#if defined(__GNUC__)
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
#if defined(__GNUC__)
#pragma GCC pop_options
#endif

/* rev 4.1: second receiver, unchanged copy of docs/rx2/rx2_block.c (edit there first; matlab/test_rx2_host.m
 * checks that both are the same) */
#if defined(__GNUC__)
#pragma GCC push_options
#pragma GCC optimize ("O2")
#endif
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
#if defined(__GNUC__)
#pragma GCC pop_options
#endif

/* ---------------- text assembly (rev 4.1: shared by the PL path and RX2) --- */
static u8  seg[256][220], seglen[256], have[256];
static u8  msg_cur[256 * 220], msg_last[256 * 220];
static int msg_last_len, msg_rep, nfr_msg;
static void text_reset(void)
{
    memset(have, 0, sizeof have);
    msg_last_len = -1; msg_rep = 0; nfr_msg = 0;
}
/* one good text frame: p = seq, total, len, text; len already limited to the text size of the frame type */
static void text_frame(const u8 *p, int len)
{
    if (p[1] == 0 || p[0] >= p[1]) return;
    if (!have[p[0]]) { have[p[0]] = 1; memcpy(seg[p[0]], &p[3], (size_t)len); seglen[p[0]] = (u8)len; nfr_msg++; }
    if (nfr_msg < p[1]) return;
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

/* ---------------- RX2 in 'g' (rev 4.1) --------------------------------------
 * The raw DMA fills a ring of RXQ_NSLOT packets in raw_buf. rxq_packet() is called for every packet that is
 * complete, rxq_step() whenever both DMAs have nothing to read: it does one rx2_next (10 .. 150 ms), so
 * the PL frames and the raw packets never wait longer than that.
 * Times are ms after the start of 'g'. Packet n since the last restart ends at t0 + 512 n: t0 follows the
 * smallest delay seen (the loop may notice a packet late, never early) and may rise 1 ms per packet, which
 * covers any difference between the ADC clock and the A53 clock. */
#define RXQ_NSLOT  8
#define RXQ_PKT_MS (RAW_PKT / 8)                 /* 512 ms */
#define RXQ_NPL    8
static struct {
    int  on;
    int  wr, rd, n;                              /* slot the DMA fills, next slot for RX2, slots waiting */
    int  more;                                   /* 1 = rx2_next has not returned -1 for the last push */
    long np, t0;                                 /* packets since the last restart, time base */
    int  nfr, nok, nonly, ncomb, novr, npk;      /* counters of the stop line */
    XTime cur, sum, max;                         /* RX2 time: this packet, all packets, longest packet */
    int  npl;                                    /* last frames of the PL path, oldest first */
    struct { long t; int ok, seq; } pl[RXQ_NPL];
} Q;
static void rxq_time(void)                       /* the packet pushed last is finished (or given up) */
{
    if (!Q.more) return;
    Q.more = 0; Q.npk++; Q.sum += Q.cur;
    if (Q.cur > Q.max) Q.max = Q.cur;
}
static void rxq_restart(void)                    /* samples were lost: forget everything before slot wr */
{
    rxq_time();
    rx2_reset();
    Q.rd = Q.wr; Q.n = 0; Q.np = 0;
}
/* slot wr is complete, noticed at t; returns its number. Q.wr = slot to give to the DMA now. */
static int rxq_packet(long t)
{
    if (Q.on && Q.n == RXQ_NSLOT - 1) { rxq_restart(); Q.novr++; }   /* the next slot is still unread */
    int cur = Q.wr;
    Q.wr = (Q.wr + 1) % RXQ_NSLOT;
    if (Q.on) {
        long e = t - RXQ_PKT_MS * ++Q.np;
        Q.t0 = (Q.np == 1 || e < Q.t0 + 1) ? e : Q.t0 + 1;
        Q.n++;
    }
    return cur;
}
static void rxq_pl_frame(long t, int ok, int seq)      /* remember a frame of the PL path */
{
    if (Q.npl == RXQ_NPL) memmove(&Q.pl[0], &Q.pl[1], (RXQ_NPL - 1) * sizeof Q.pl[0]);
    else Q.npl++;
    Q.pl[Q.npl - 1].t = t; Q.pl[Q.npl - 1].ok = ok; Q.pl[Q.npl - 1].seq = seq;
}
/* one step of RX2: push the next packet if the last one is finished, then look for one frame.
 * Returns 1 when a frame was decoded. */
static int rxq_step(void)
{
    XTime a, b;
    rx2_info I; u8 q[FEC_INFO_BYTES]; u32 st = 0;
    int t1 = S.fec ? (int)S.fec : 2;                   /* uncoded expected: try REP2 first, then FEC */
    if (!Q.more) {
        if (Q.n == 0) return 0;
        XTime_GetTime(&a);
        rx2_push(&raw_buf[Q.rd * RAW_PKT], RAW_PKT);   /* copies the samples: the slot is free again */
        XTime_GetTime(&b);
        Q.rd = (Q.rd + 1) % RXQ_NSLOT; Q.n--; Q.more = 1; Q.cur = b - a;
    }
    memset(&I, 0, sizeof I); memset(q, 0, sizeof q);
    XTime_GetTime(&a);
    /* test frames differ only in seq: adding them up would mix different frames */
    int ok = rx2_next(t1, 3 - t1, 7, S.comb && !S.test, q, &I, &st);
    XTime_GetTime(&b);
    Q.cur += b - a;
    if (ok < 0) { rxq_time(); return 0; }

    long t = Q.t0 + (long)((st + RX2_FRAME) / 8u);     /* end of the frame */
    int ce = ok ? rx2_chan_err(I.type, q) : -1, dup = 0;
    for (int k = 0; ok && k < Q.npl; k++) {            /* same frame from the PL path (frames are >= 380 ms apart) */
        long dt = Q.pl[k].t - t;
        if (Q.pl[k].ok && Q.pl[k].seq == q[0] && dt >= -60 && dt <= 250) dup = 1;
    }
    Q.nfr++;
    if (ok) { Q.nok++; if (!dup) Q.nonly++; if (I.ncomb > 1) Q.ncomb++; }
    if (S.test) {
        printf("X,%ld,%d,%d,%+.2f,%d,%.2f,%d,%.1f,%d,%d,%d,%.0f\r\n", t, ok ? q[0] : -1, ok, I.cfo,
               !ok ? -1 : I.type == 1 ? fec_test_biterr(q) : rep2_test_biterr(q), I.m, ce, I.snr_db,
               I.type, I.how, I.ncomb, (double)(b - a) * 1000.0 / (double)COUNTS_PER_SECOND);
    } else if (ok && !dup) {
        printf("[OK ] t %ld ms seq %u/%u len %u CFO %+.2f Hz bytes 0  fixed %d", t, q[0], q[1], q[2], I.cfo, ce);
        if (I.type != (int)S.fec) printf("  (%s frame)", I.type == 1 ? "FEC" : "REP2");
        printf("  rx2");
        if (I.ncomb > 1) printf(" x%d", I.ncomb);
        printf("\r\n");
        text_frame(q, q[2]);                           /* len was checked by rx2_header_ok */
    } else if (!ok && S.verbose) {
        printf("# rx2 bad frame t %ld ms CFO %+.2f Hz M %.2f snr %.1f dB\r\n", t, I.cfo, I.m, I.snr_db);
    }
    return ok;
}

static void cmd_run(void)
{
    int nok = 0, nbad = 0;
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

    text_reset();
    memset(&Q, 0, sizeof Q);
    Q.on = S.rx2 && S.ltf == 0;
    rx2_reset();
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
    if (Q.on)
        printf("RX2 ON (second receiver on the raw baseband%s)\r\n", S.comb && !S.test ? ", repeats combined" : "");
    else if (S.rx2)
        printf("# RX2 is off in this run: it needs ltf 0 (now %u)\r\n", S.ltf);
    if (S.agc && S.verbose) printf("# auto level ON: gain_shift and rmin follow the signal ('a' = off)\r\n");
    if (!S.test && !S.verbose) printf("(compact display: 'v' in the menu shows text per frame and AGC info)\r\n");
    if (S.test) printf("F,t_ms,seq,crc_ok,cfo_hz,bit_err,bytes,raw_err\r\n");
    if (S.test && Q.on) printf("X,t_ms,seq,ok,cfo_hz,bit_err,M,chan_err,snr_db,type,how,ncomb,ms\r\n");
    /* rev 4.0: always armed for a soft frame (1792 bytes); a hard frame ends early (TLAST) and
     * S2MM_LEN tells which one came. The PL latches soft_en at the first data symbol of a frame, so
     * after 'S' the first frame may still have the old length: each frame is decoded by its length. */
    dma_arm(DMA_BITS, bits_buf, FRAME_SOFT_BYTES);
    dma_arm(DMA_RAW, &raw_buf[Q.wr * RAW_PKT], RAW_PKT * 4);     /* arm before enabling the tap */
    S.sync_en = 1; S.tap_en = 1; cfg_write();
    while (!key_ready()) {
        /* ---- raw tap: one packet per 0.512 s -> level, AGC, rmin ---------- */
        if (tap_ok) {
            int rr = dma_done(DMA_RAW);
            if (rr < 0) {
                dma_reset(DMA_RAW);
                rxq_restart();                           /* samples lost */
                if (++tap_err > 3) {
                    tap_ok = 0; printf("# level monitor off (raw DMA errors)\r\n");
                    if (Q.on) printf("# RX2 stopped: no raw samples\r\n");
                }
                else dma_arm(DMA_RAW, &raw_buf[Q.wr * RAW_PKT], RAW_PKT * 4);
            } else if (rr == 1) {
                /* rev 4.1: ring of packets, the DMA gets the next slot before this one is read */
                const u32 *pkt = &raw_buf[rxq_packet((long)(now_ms() - t0)) * RAW_PKT];
                dma_arm(DMA_RAW, &raw_buf[Q.wr * RAW_PKT], RAW_PKT * 4);
                Xil_DCacheInvalidateRange((UINTPTR)pkt, RAW_PKT * 4);
                level_analyze(pkt, &L);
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
            /* rev 4.1: RX2 only when the raw DMA has nothing to read either */
            if (Q.on && dma_done(DMA_RAW) == 0 && rxq_step()) {
                ok_t = now_ms(); if (!ok_t) ok_t = 1;
            }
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
            rxq_pl_frame((long)tf, ok, p[0]);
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
                if (ok) text_frame(p, len);                  /* assemble multi-frame text */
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
    if (Q.on)
        printf("rx2: %d frames, %d OK (%d missed by the PL path, %d by combining) | packet avg %.0f ms, max %.0f ms | overrun %d\r\n",
               Q.nfr, Q.nok, Q.nonly, Q.ncomb, Q.npk ? (double)Q.sum / (double)Q.npk / tps : 0.0, (double)Q.max / tps, Q.novr);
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
           " R second receiver RX2 on/off (raw baseband on the A53, FEC / REP2 frames, ltf 0; default on)\r\n"
           " C RX2 adds up repeats of a failed text frame on/off (default on)\r\n"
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
    printf("\r\n\r\nOFDM33 RX app rev 4.4 (" __DATE__ " " __TIME__ ")  (I2S 0x%08lx, DMA bits 0x%08lx raw 0x%08lx, GPIO 0x%08lx/0x%08lx)\r\n",
           (unsigned long)I2S_BASE, (unsigned long)DMA_BITS, (unsigned long)DMA_RAW,
           (unsigned long)GPIO_CFG, (unsigned long)GPIO_STAT);
    make_whiten();
    fec_init();
    rep2_init();
    XTime ta, tb;
    XTime_GetTime(&ta);
    rx2_init();                          /* rev 4.1: tables and channel matrices of RX2 */
    XTime_GetTime(&tb);
    printf("# rx2: init %.0f ms\r\n", (double)(tb - ta) * 1000.0 / (double)COUNTS_PER_SECOND);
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
            case 'R': S.rx2 ^= 1u;
                      printf("RX2 %s\r\n", S.rx2 ? "ON (second receiver on the raw baseband)" : "off (PL path only)"); break;
            case 'C': S.comb ^= 1u;
                      printf("RX2 combining %s\r\n", S.comb ? "ON (repeats of a failed text frame are added up)" : "off"); break;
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

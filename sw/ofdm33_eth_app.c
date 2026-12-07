/* ============================================================================
 *  ofdm33_app.c -- bare-metal (standalone, A53 #0) control app for the 33 kHz
 *  OFDM receiver on ZCU104.  Register-level access only (no driver IDs), so it
 *  builds the same with classic Vitis and the Vitis Unified (SDT) flow.
 *
 *  UART 115200 8N1, menu:
 *    h  help                    s  status (counters, CFO, settings)
 *    n  noise floor -> sets rmin (play NOTHING from the Focusrite)
 *    l  level meter (play a 33 kHz TONE: run_tx.m S.mode='tone')
 *    e  FEC on/off: rate-1/2 K=7 convolutional code (run_tx.m S.fec = true), Viterbi on PS
 *    k  test mode on/off: known payload from run_tx.m S.mode='test', count bit errors
 *    m  monitor a test tone (tone_forever.m): CSV line per 0.5 s, any key stops
 *    d  capture raw baseband, dump over UART (for MATLAB read_uart_dump.m)
 *    g  run receiver: print every decoded frame (any key stops)
 *    a  auto level on/off: AGC picks gain_shift and rmin from the measured level
 *    + / -  gain_shift up / down      t  threshold   o  timing offset
 *    b  bb_shift                      c  ADC channel L/R     r  rmin
 *
 *  Rev 4.0-eth (04/12/2026), branch eth-lwip, milestone M3 of
 *  eth/ofdm33_ethernet_lwip.md. Receiver results are the same as rev 3.7
 *  (sw/ofdm33_app.c, kept unchanged); what changed is around it:
 *    * non-blocking superloop: lwIP timers + xemacif_input, the 'g' receiver
 *      (one step per pass: poll the DMAs, never wait), UART keys, net_pump.
 *      The DMA drains of 'g' (entry 20 ms x2, exit 800 ms) are state machines
 *      timed with XTime instead of usleep loops; numeric prompts (r t o b f d)
 *      are a line buffer (Enter applies); menu commands stay ONE key without
 *      Enter, so rx_log.m works unchanged.
 *    * every UART byte goes through a 64 KB ring (uart_io.c, --wrap=outbyte):
 *      menu, prompts, frame lines, summaries and the lwIP driver messages, in
 *      printf order. Line formats are rev 3.7 character for character.
 *    * Ethernet (net.c): TCP server 192.168.1.10:5000, one client. Per frame
 *      a status packet (type 3) then the decoded frame (type 2: 111 bytes FEC /
 *      224 bytes uncoded, also for CRC errors); once per second a log packet
 *      (type 4) "alive uptime=..s frames=.. loop_max_us=..".
 *    * inside 'g': '?' prints one '#' status line and keeps running; every
 *      other key stops 'g' as before ('s' too: rx_log.m / test_vitri.m send 's'
 *      first and rely on it to stop a 'g' left running).
 *    * 'g' summary: "stopped: ..." line gets " | uart_dropped N loop_max_us N"
 *      appended (rx_log.m regex unaffected), plus a "# net: ..." line.
 *    * n / l / m / d are still blocking (as rev 3.7) but call the network idle
 *      function inside their wait loops.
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
#include "xiltimer.h"
#include "uart_io.h"
#include "net.h"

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
#define RAW_NPKT_MAX  16
#define FSB           8000.0
#define DF            62.5            /* subcarrier spacing Hz                 */
#define FIR_GAIN      0.50            /* DC gain of FIR Compiler (approx.)     */

static u8  bits_buf[FRAME_BYTES * 4]          __attribute__((aligned(64)));
static u32 raw_buf[RAW_PKT * RAW_NPKT_MAX]    __attribute__((aligned(64)));
static u32 drain_buf[RAW_PKT]                 __attribute__((aligned(64)));   /* scratch for dma_drain */
static u8  whiten[FRAME_BYTES];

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
    unsigned fec;       /* 1 = FEC coded frames expected (tried first)  */
    unsigned agc;       /* 1 = auto level: gain_shift + rmin follow the signal */
    unsigned nboff;     /* 1 = narrow-band (lag-32) rejection in ofdm_sync_sc off */
    unsigned ltf;       /* rev 3.5: extra LTF after every 'ltf' data symbols (0 = none); needs bitstream rev 3 */
    unsigned verbose;   /* rev 3.6: 1 = print text and '#' info lines in 'g' (0 = compact display) */
} S = { 2, 0, 1, 0, 180, 0, 2, 4000, 0, 1, 1, 0, 0, 0 };

static void cfg_write(void)
{
    u32 v = (S.gain & 15) | ((S.ch & 1) << 4) | ((S.sync_en & 1) << 5) |
            ((S.tap_en & 1) << 6) | ((S.thr & 255) << 8) |
            (((u32)S.toffs & 255) << 16) | ((S.bbsh & 7) << 24) | ((S.nboff & 1u) << 27) | ((S.ltf & 15u) << 28);
    Xil_Out32(GPIO_CFG + GPIO_DATA, v);
    Xil_Out32(GPIO_CFG + GPIO2_DATA, S.rmin);
}

/* ---------------- UART helpers -------------------------------------------- */
/* rev 4.0-eth: the blocking read_int() of rev 3.7 is replaced by a line buffer
 * in the superloop (input_begin / input_feed below). key_ready() / key_get()
 * are only used by the blocking commands (m) and never wait when called after
 * key_ready(). */
static int key_ready(void) { return uart_rx_ready(); }
static char key_get(void)  { return uart_rx_get(); }

/* Network + UART housekeeping while a BLOCKING command (n l m d) runs. Main
 * context only (never from an lwIP callback). Defined further down. */
static void bg_idle(void);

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
        while ((r = dma_done(base)) == 0 && t < wait_ms) { bg_idle(); usleep(1000); t++; }
        if (r != 1) break;                                /* nothing (more) queued */
        n++;
    }
    dma_reset(base);                                      /* cancel the pending transfer */
    return n;
}

/* rev 4.0-eth: the same drain as dma_drain(), as a state machine for the
 * superloop ('g' entry / exit). drain_step() never waits: it polls the DMA
 * once and returns 1 when the drain is finished (count in d->n). */
typedef struct {
    UINTPTR base;
    int     wait_ms, it, n, armed, active;
    XTime   t_arm;
} drain_t;
static XTime xt_now(void) { XTime t; XTime_GetTime(&t); return t; }
static void drain_start(drain_t *d, UINTPTR base, int wait_ms)
{
    d->base = base; d->wait_ms = wait_ms; d->it = 0; d->n = 0; d->armed = 0; d->active = 1;
}
static int drain_step(drain_t *d)
{
    if (!d->active) return 1;
    if (!d->armed) {
        dma_reset(d->base);
        dma_arm(d->base, drain_buf, sizeof drain_buf);
        d->t_arm = xt_now(); d->armed = 1;
        return 0;
    }
    int r = dma_done(d->base);
    if (r == 1) {                                         /* one old packet swallowed */
        d->n++; d->armed = 0;
        if (++d->it < 64) return 0;
    } else if (r == 0 && (xt_now() - d->t_arm) < (XTime)COUNTS_PER_SECOND / 1000u * (XTime)d->wait_ms) {
        return 0;                                         /* keep waiting, next pass */
    }
    dma_reset(d->base);                                   /* nothing (more) queued / error */
    d->active = 0;
    return 1;
}
static u32 rmin_sat(double r)
{
    if (r > 4294967295.0) return 0xFFFFFFFFu;
    if (r < 64.0) return 64u;
    return (u32)r;
}

/* ---------------- payload: de-whitening, CRC, text ------------------------ */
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
        while ((r = dma_done(DMA_RAW)) == 0 && t < 3000) { bg_idle(); usleep(1000); t++; }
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
        while ((r = dma_done(DMA_RAW)) == 0 && t < 3000 && !key_ready()) { bg_idle(); usleep(1000); t++; }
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

/* np comes from the "packets of 4096 samples" prompt (line buffer, see 'd') */
static void cmd_dump(int np)
{
    if (np < 1) np = 1;
    int n = raw_capture(np); if (!n) return;
    printf("XSCT alternative: mrd -bin -file raw.bin 0x%08lx %d\r\n",
           (unsigned long)(UINTPTR)raw_buf, n);
    printf("RAW_BEGIN %d\r\n", n);
    for (int k = 0; k < n; k++) {
        printf("%d,%d\r\n", (s16)(raw_buf[k] & 0xFFFF), (s16)(raw_buf[k] >> 16));
        bg_idle();                       /* the UART ring drains at 115200 baud meanwhile */
    }
    printf("RAW_END\r\n");
}

static void cmd_status(void)
{
    u32 s1 = Xil_In32(GPIO_STAT + GPIO_DATA), s2 = Xil_In32(GPIO_STAT + GPIO2_DATA);
    s16 ph = (s16)(s1 >> 16);
    printf("sync frames %lu, demap frames %lu, I2S drops %lu, last CFO %+.2f Hz\r\n",
           (unsigned long)(s1 & 0xFFFF), (unsigned long)(s2 & 0xFFFF),
           (unsigned long)(s2 >> 16), ph / 8192.0 * DF);
    printf("gain_shift %u  ch %c  sync_en %u  thr %u (%.2f)  toffs %d  bb_shift %u  rmin %lu  test %u  fec %u  agc %u  nb %u  ltf %u  verbose %u\r\n",
           S.gain, S.ch ? 'R' : 'L', S.sync_en, S.thr, S.thr / 256.0, S.toffs, S.bbsh,
           (unsigned long)S.rmin, S.test, S.fec, S.agc, S.nboff ? 0u : 1u, S.ltf, S.verbose);
    printf("# net: 192.168.1.10:%d link %s (%lu changes), client %s, packets sent %lu dropped %lu, tick %s | uart_dropped %lu\r\n",
           NET_PORT, net_link_up() ? "up" : "down", (unsigned long)net_link_changes(),
           net_client() ? "connected" : "none",
           (unsigned long)net_sent(), (unsigned long)net_dropped(), net_tick_source(),
           (unsigned long)uart_dropped());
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

/* FEC_BEGIN ------------------------------------------------------------------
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
/* FEC_END -------------------------------------------------------------------- */

/* Decode one de-whitened 224-byte frame. The CRC is tried the way 'expect_fec'
 * says first, then the other way. p (224 bytes) receives the frame (FEC frame:
 * 111 info bytes, rest 0). *is_fec = type that passed the CRC, or the expected
 * type when neither passed. *nraw = channel bits corrected (FEC) or -1.
 * Returns 1 when a CRC matched. */
static int frame_decode(const u8 *d, int expect_fec, u8 *p, int *is_fec, int *nraw)
{
    u8 q[FEC_INFO_BYTES];
    int nr = -1;
    int ok_u = (crc16(d, 222) == (u16)((d[222] << 8) | d[223]));
    if (!expect_fec && ok_u) { memcpy(p, d, FRAME_BYTES); *is_fec = 0; *nraw = -1; return 1; }
    nr = fec_decode(d, q);
    int ok_f = (crc16(q, 109) == (u16)((q[109] << 8) | q[110]));
    if (ok_f || (expect_fec && !ok_u)) {
        memset(p, 0, FRAME_BYTES); memcpy(p, q, FEC_INFO_BYTES);
        *is_fec = 1; *nraw = nr; return ok_f;
    }
    memcpy(p, d, FRAME_BYTES); *is_fec = 0; *nraw = -1;
    return ok_u;
}

/* ============================================================================
 *  rev 4.0-eth: superloop. Everything below replaces cmd_run() and main() of
 *  rev 3.7; the receiver logic inside g_body() is rev 3.7's loop body, line
 *  for line (locals became fields of G, 'continue' became 'return').
 * ========================================================================== */

/* ---------------- PL counters extended to 32 bit -------------------------- *
 * gpio_stat holds 16-bit counters. They are read on EVERY pass of the main
 * loop (and in bg_idle), so between two reads they move by a few counts at
 * most. A step larger than max_step can only be a reset of the PL counter
 * (e.g. when 'g' re-enables the detector): the counter then counted 'raw'
 * since the reset, and that is added. A 16-bit wrap is a small step. */
typedef struct { u16 last; u32 acc; int init; } cnt16_t;
static cnt16_t cnt_sync, cnt_i2s;
#define CNT_SYNC_MAX_STEP  1024u    /* a frame takes > 100 ms, a pass < 10 ms   */
#define CNT_I2S_MAX_STEP   16384u   /* I2S samples dropped between two passes  */
static void cnt16_update(cnt16_t *c, u16 raw, u16 max_step)
{
    if (!c->init) { c->last = raw; c->acc = 0; c->init = 1; return; }   /* 0 at boot */
    u16 d = (u16)(raw - c->last);
    if (d > max_step) c->acc += raw;       /* PL counter was reset */
    else              c->acc += d;         /* normal step, also across the wrap */
    c->last = raw;
}
static void counters_update(void)
{
    u32 s1 = Xil_In32(GPIO_STAT + GPIO_DATA), s2 = Xil_In32(GPIO_STAT + GPIO2_DATA);
    cnt16_update(&cnt_sync, (u16)(s1 & 0xFFFF), CNT_SYNC_MAX_STEP);
    cnt16_update(&cnt_i2s,  (u16)(s2 >> 16),    CNT_I2S_MAX_STEP);
}

/* ---------------- background: alive log, loop timing ---------------------- */
static unsigned long frames_total;  /* frames handled by 'g' since boot          */
static XTime t_boot, t_alive;
static u32   loop_max_win;          /* us, longest pass since the last alive log */
static u32   loop_max_g;            /* us, longest pass of the current 'g'       */
static int   blocking_ran;          /* a blocking command ran in this pass       */

static void alive_tick(void)
{
    XTime t = xt_now();
    if (t - t_alive < (XTime)COUNTS_PER_SECOND) return;
    t_alive += (XTime)COUNTS_PER_SECOND;
    if (t - t_alive >= (XTime)COUNTS_PER_SECOND) t_alive = t;   /* after a long blocking command */
    char b[96];
    int n = snprintf(b, sizeof b, "alive uptime=%lus frames=%lu loop_max_us=%lu",
                     (unsigned long)((t - t_boot) / (XTime)COUNTS_PER_SECOND), frames_total,
                     (unsigned long)loop_max_win);
    loop_max_win = 0;
    if (n > (int)sizeof b - 1) n = (int)sizeof b - 1;
    if (n > 0) net_send(PKT_LOG, b, (u32)n);
}

static void bg_idle(void)
{
    blocking_ran = 1;                   /* this pass is not counted in loop_max */
    net_idle();
    counters_update();
    alive_tick();
    uart_tx_pump();
}

/* ---------------- modes --------------------------------------------------- */
enum { M_MENU, M_INPUT, M_RUN };
static int mode = M_MENU;
static void menu_prompt(void) { printf("> "); fflush(stdout); }

/* ---------------- 'g' as a state machine ---------------------------------- */
enum { G_DRAIN_BITS, G_DRAIN_RAW, G_RUN, G_DRAIN_OUT };
static struct {
    int state, stop;
    drain_t dr;
    int msg_last_len, msg_rep;
    int nok, nbad, nfr_msg;
    unsigned long berr, bits, rawerr, rawbits, t0;
    /* level monitor / auto level state */
    lvl_t L;
    int tap_ok, tap_err, skip, pend, npk, nchg;
    int agc_cnt[3];
    unsigned long pend_t, clip_t, ok_t;     /* ok_t: time of the last good frame */
    double pend_pk, pend_cr, pk_max, pk_last, cr_last;
    u32 st1, st2;
} G;
static u8 seg[256][220]; static u8 seglen[256]; static u8 have[256];
static u8 msg_cur[256 * 220], msg_last[256 * 220];

static void g_start(void)
{
    memset(&G, 0, sizeof G);
    G.msg_last_len = -1; G.tap_ok = 1; G.t0 = now_ms();
    memset(have, 0, sizeof have);
    S.sync_en = 0; S.tap_en = 0; cfg_write();
    drain_start(&G.dr, DMA_BITS, 20);                   /* frames left in fifo_bits */
    G.state = G_DRAIN_BITS;
    loop_max_g = 0;
    mode = M_RUN;
}

static void g_begin(void)                               /* after both drains */
{
    G.st1 = Xil_In32(GPIO_STAT + GPIO_DATA); G.st2 = Xil_In32(GPIO_STAT + GPIO2_DATA);
    printf("Receiving... (any key = stop)  rmin %lu  gain_shift %u%s\r\n",
           (unsigned long)S.rmin, S.gain, S.test ? "  TEST MODE" : "");
    if (S.fec) printf("FEC ON (rate 1/2, Viterbi)\r\n");
    if (S.agc && S.verbose) printf("# auto level ON: gain_shift and rmin follow the signal ('a' = off)\r\n");
    if (!S.test && !S.verbose) printf("(compact display: 'v' in the menu shows text per frame and AGC info)\r\n");
    if (S.test) printf("F,t_ms,seq,crc_ok,cfo_hz,bit_err,bytes,raw_err\r\n");
    dma_arm(DMA_BITS, bits_buf, FRAME_BYTES);
    dma_arm(DMA_RAW, raw_buf, RAW_PKT * 4);             /* arm before enabling the tap */
    S.sync_en = 1; S.tap_en = 1; cfg_write();
}

/* status (type 3) then the decoded frame (type 2), for every frame */
static void g_send_frame(int ok, s16 ph, int nraw, int is_fec, const u8 *p)
{
    status_t st;
    counters_update();
    st.frame_no      = cnt_sync.acc;
    st.i2s_dropped   = cnt_i2s.acc;
    st.net_dropped   = net_dropped();
    st.cfo_phase     = ph;
    st.crc_ok        = (uint8_t)(ok ? 1 : 0);
    st.gain_shift    = (uint8_t)S.gain;
    st.viterbi_fixed = (uint16_t)(nraw >= 0 ? nraw : 0);
    st.reserved      = 0;
    st.rmin          = S.rmin;
    net_send(PKT_STATUS, &st, sizeof st);
    net_send(PKT_PAYLOAD, p, is_fec ? FEC_INFO_BYTES : FRAME_BYTES);
}

/* one pass of rev 3.7's receive loop */
static void g_body(void)
{
    /* ---- raw tap: one packet per 0.512 s -> level, AGC, rmin ---------- */
    if (G.tap_ok) {
        int rr = dma_done(DMA_RAW);
        if (rr < 0) {
            dma_reset(DMA_RAW);
            if (++G.tap_err > 3) { G.tap_ok = 0; printf("# level monitor off (raw DMA errors)\r\n"); }
            else dma_arm(DMA_RAW, raw_buf, RAW_PKT * 4);
        } else if (rr == 1) {
            Xil_DCacheInvalidateRange((UINTPTR)raw_buf, RAW_PKT * 4);
            level_analyze(raw_buf, &G.L);
            dma_arm(DMA_RAW, raw_buf, RAW_PKT * 4);
            if (G.skip) G.skip--;                        /* packet spans a gain change */
            else if (!G.pend) {
                unsigned long tn = now_ms();
                G.npk++; G.pk_last = G.L.pk; if (G.L.pk > G.pk_max) G.pk_max = G.L.pk;
                if (G.L.present) G.cr_last = G.L.crest;
                if (G.L.n_clip >= LVL_NSAMP && (!S.agc || S.gain == 0) && (!G.clip_t || tn - G.clip_t > 5000)) {
                    G.clip_t = tn ? tn : 1;
                    printf("# CLIP: input saturates (peak %.0f, limit %.0f): %s\r\n", G.L.pk, LVL_FS,
                           S.agc ? "lower S.amp or the amplifier" : "lower gain_shift ('-') or S.amp, or 'a'");
                }
                if (S.agc) {
                    int dg = agc_step(&G.L, S.gain, G.agc_cnt);
                    if (dg) { G.pend = dg; G.pend_t = tn; G.pend_pk = G.L.pk; G.pend_cr = G.L.crest; }
                    else {
                        double t = (double)S.rmin, lo;
                        const char *why = G.L.present ? "frame" : "silence";
                        if (G.L.present || !G.ok_t || tn - G.ok_t > 2000) {
                            /* "silence" is only believed when no good frame came for 2 s:
                             * at low SNR a packet with a frame can look like silence */
                            double tt = (double)rmin_target(&G.L);
                            /* up only on a 2x change, down already on 1.3x: a too high rmin loses frames */
                            if (tt > 2.0 * t || 1.3 * tt < t) t = tt;
                        }
                        /* rev 3.7: one misjudged packet must not drop rmin to the floor */
                        if (t < (double)S.rmin / RMIN_DOWN_MAX) t = (double)S.rmin / RMIN_DOWN_MAX;
                        /* rev 3.7: never below 4 x the noise of this packet (quietest window) */
                        lo = RMIN_RN_K * G.L.rn;
                        if (lo < RMIN_FLOOR) lo = RMIN_FLOOR;
                        if (t < lo) { t = lo; why = "noise floor"; }
                        u32 tu = rmin_sat(t);
                        if (tu != S.rmin) {
                            if (S.verbose) printf("# rmin %lu to %lu (%s, Rn %.0f, Rs %.0f)\r\n", (unsigned long)S.rmin,
                                   (unsigned long)tu, why, G.L.rn, G.L.rs);
                            S.rmin = tu; cfg_write();
                        }
                    }
                }
            }
        }
    }
    int r = dma_done(DMA_BITS);
    if (r < 0) { printf("DMA error SR=0x%08lx\r\n", (unsigned long)Xil_In32(DMA_BITS + S2MM_SR));
                 dma_reset(DMA_BITS); dma_arm(DMA_BITS, bits_buf, FRAME_BYTES); return; }
    if (r == 0) {
        if (!G.pend || now_ms() - G.pend_t <= 600) return;
        /* a gain change is pending and no frame came for 0.6 s: change now */
    } else {
        Xil_DCacheInvalidateRange((UINTPTR)bits_buf, FRAME_BYTES);
        u32 got = Xil_In32(DMA_BITS + S2MM_LEN);
        u8 d[FRAME_BYTES], p[FRAME_BYTES];
        for (int k = 0; k < FRAME_BYTES; k++) d[k] = bits_buf[k] ^ whiten[k];
        dma_arm(DMA_BITS, bits_buf, FRAME_BYTES);       /* re-arm early */

        int is_fec = 0, nraw = -1;
        int ok = frame_decode(d, (int)S.fec, p, &is_fec, &nraw) && (got == FRAME_BYTES);
        int maxlen = is_fec ? FEC_TEXT_BYTES : 219;
        s16 ph = (s16)(Xil_In32(GPIO_STAT + GPIO_DATA) >> 16);
        int len = p[2] > maxlen ? maxlen : p[2];
        char txt[220]; memcpy(txt, &p[3], len); txt[len] = 0;
        if (ok) G.nok++; else G.nbad++;
        unsigned long tf = now_ms() - G.t0;
        if (ok) G.ok_t = tf + G.t0 ? tf + G.t0 : 1;
        if (S.test) {                                    /* machine-readable line */
            int e = is_fec ? fec_test_biterr(p) : test_biterr(p);
            G.berr += (unsigned long)e; G.bits += is_fec ? FEC_TEST_BITS : TEST_BITS;
            if (nraw >= 0) { G.rawerr += (unsigned long)nraw; G.rawbits += FEC_CODED_BITS; }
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
            if (ok && is_fec != (int)S.fec) printf("  (%s frame)", is_fec ? "FEC" : "uncoded");
            printf("\r\n");
            if (ok && p[1] > 0 && p[0] < p[1]) {        /* assemble multi-frame text */
                if (!have[p[0]]) { have[p[0]] = 1; memcpy(seg[p[0]], &p[3], len); seglen[p[0]] = (u8)len; G.nfr_msg++; }
                if (G.nfr_msg >= p[1]) {
                    /* message = concatenated segments; compare with the last one printed */
                    int mlen = 0, same;
                    for (int f = 0; f < p[1]; f++) {
                        if (mlen + seglen[f] > (int)sizeof msg_cur) break;
                        memcpy(&msg_cur[mlen], seg[f], seglen[f]); mlen += seglen[f];
                    }
                    same = (mlen == G.msg_last_len && memcmp(msg_cur, msg_last, (size_t)mlen) == 0);
                    if (same && !S.verbose) {
                        printf(">>> message repeated (%d), same as above\r\n", ++G.msg_rep);
                    } else {
                        if (!S.verbose) printf("------------------------------------------------------------\r\n");
                        printf(">>> message complete (%d frames): ", p[1]);
                        for (int k = 0; k < mlen; k++) putchar(msg_cur[k]);
                        printf("\r\n");
                        if (!S.verbose) printf("------------------------------------------------------------\r\n");
                        memcpy(msg_last, msg_cur, (size_t)mlen); G.msg_last_len = mlen; G.msg_rep = 1;
                    }
                    memset(have, 0, sizeof have); G.nfr_msg = 0;
                }
            }
        }
        frames_total++;
        g_send_frame(ok, ph, nraw, is_fec, p);           /* rev 4.0-eth: Ethernet */
    }
    if (G.pend) {                                       /* a frame just ended (gap), or timeout */
        int g = (int)S.gain + G.pend;
        if (g < 0) g = 0;
        if (g > (int)AGC_GAIN_MAX) g = (int)AGC_GAIN_MAX;
        double f = (g >= (int)S.gain) ? (double)(1u << (2 * (g - (int)S.gain)))
                                      : 1.0 / (double)(1u << (2 * ((int)S.gain - g)));
        if (S.verbose) printf("# AGC gain_shift %u to %d (peak %.0f of %.0f, crest %.1f)\r\n", S.gain, g, G.pend_pk, LVL_FS, G.pend_cr);
        f *= (double)S.rmin;
        S.rmin = rmin_sat(f < RMIN_FLOOR ? RMIN_FLOOR : f);
        S.gain = (unsigned)g; cfg_write();
        G.pend = 0; G.skip = 1; G.agc_cnt[0] = G.agc_cnt[1] = G.agc_cnt[2] = 0; G.nchg++;
    }
}

static void g_stop(void)                                /* the stop key was read by uart_poll() */
{
    S.sync_en = 0; S.tap_en = 0; cfg_write();           /* detector idle in the menu */
    u32 e1 = Xil_In32(GPIO_STAT + GPIO_DATA), e2 = Xil_In32(GPIO_STAT + GPIO2_DATA);
    printf("stopped: %d OK, %d CRC errors | detected %u, demapped %u, I2S drops %u | uart_dropped %lu loop_max_us %lu\r\n",
           G.nok, G.nbad, (unsigned)((e1 - G.st1) & 0xFFFF), (unsigned)((e2 - G.st2) & 0xFFFF),
           (unsigned)(((e2 >> 16) - (G.st2 >> 16)) & 0xFFFF),
           (unsigned long)uart_dropped(), (unsigned long)loop_max_g);
    if (S.test && G.bits)
        printf("test: %lu bit errors / %lu bits, BER %.2e, frames with errors %d of %d\r\n",
               G.berr, G.bits, (double)G.berr / (double)G.bits, G.nbad, G.nok + G.nbad);
    if (G.rawbits)
        printf("fec: %lu channel bit errors corrected / %lu coded bits, channel BER %.2e\r\n",
               G.rawerr, G.rawbits, (double)G.rawerr / (double)G.rawbits);
    if (G.npk)
        printf("level: last peak %.0f, max %.0f of %.0f, crest %.1f | gain_shift %u, rmin %lu, auto %s, %d gain change(s)\r\n",
               G.pk_last, G.pk_max, LVL_FS, G.cr_last, S.gain, (unsigned long)S.rmin, S.agc ? "on" : "off", G.nchg);
    printf("# net: link %s, client %s, packets sent %lu dropped %lu since boot, next seq %lu\r\n",
           net_link_up() ? "up" : "down", net_client() ? "connected" : "none",
           (unsigned long)net_sent(), (unsigned long)net_dropped(), (unsigned long)net_seq());
    drain_start(&G.dr, DMA_RAW, 800);                   /* the tap finishes its last packet */
    G.state = G_DRAIN_OUT;
}

static void g_status_line(void)                         /* '?' inside 'g' */
{
    counters_update();
    printf("# g: %d OK, %d CRC errors | frame_no %lu, I2S drops %lu (since boot) | gain_shift %u, rmin %lu"
           " | net %s, dropped %lu | loop_max_us %lu, uart_dropped %lu\r\n",
           G.nok, G.nbad, (unsigned long)cnt_sync.acc, (unsigned long)cnt_i2s.acc, S.gain,
           (unsigned long)S.rmin, net_client() ? "connected" : "no client",
           (unsigned long)net_dropped(), (unsigned long)loop_max_g, (unsigned long)uart_dropped());
}

static void g_step(void)
{
    switch (G.state) {
    case G_DRAIN_BITS:
        if (!drain_step(&G.dr)) return;
        if (G.dr.n) printf("(discarded %d old frame(s) left in the FIFO)\r\n", G.dr.n);
        dma_reset(DMA_BITS);
        drain_start(&G.dr, DMA_RAW, 20);                /* leftovers of an aborted capture */
        G.state = G_DRAIN_RAW;
        return;
    case G_DRAIN_RAW:
        if (!drain_step(&G.dr)) return;
        dma_reset(DMA_RAW);
        g_begin();
        G.state = G_RUN;
        return;
    case G_RUN:
        if (G.stop) g_stop(); else g_body();
        return;
    case G_DRAIN_OUT:
        if (!drain_step(&G.dr)) return;
        mode = M_MENU;
        menu_prompt();                                  /* rev 3.7: "> " after cmd_run returned */
        return;
    }
}

static void help(void)
{
    printf("\r\n--- OFDM 33 kHz RX (ZCU104) ---\r\n"
           " h help   s status   n noise->rmin   l level (33 kHz tone)   d raw dump\r\n"
           " m monitor tone (level + frequency, one CSV line per 0.5 s)\r\n"
           " k test mode (known payload, bit-error count in 'g')   e FEC on/off\r\n"
           " a auto level (AGC: gain_shift + rmin follow the signal; '+' '-' 'r' 'n' switch it off)\r\n"
           " p narrow-band rejection on/off (needs bitstream rev 2: tone / DC in the gap no longer triggers)\r\n"
           " f LTF repeat: extra LTF every N data symbols (0 = off, 4 or 8; needs bitstream rev 3, TX must match)\r\n"
           " v display in 'g': compact (default) / verbose (text per frame, AGC info)\r\n"
           " g receive frames    +/- gain_shift   t thr   r rmin   o toffs   b bb_shift   c L/R\r\n"
           " (frame detector runs only inside 'g'; counters are printed when 'g' stops)\r\n"
           " inside 'g': '?' prints one status line and keeps running, any other key stops\r\n"
           " Ethernet: TCP server 192.168.1.10:%d (Ofdm33Monitor): status + frame per frame, log 1/s\r\n",
           NET_PORT);
}

/* a manual gain / rmin command means the user (or a script) wants fixed settings */
static void agc_manual(const char *cmd)
{
    if (!S.agc) return;
    S.agc = 0;
    printf("auto level off (manual '%s'); 'a' turns it on again\r\n", cmd);
}

/* ---------------- blocking commands (n l m d), as in rev 3.7 -------------- */
static void blocking_begin(void) { uart_set_blocking(1); blocking_ran = 1; }
static void blocking_end(void)   { uart_set_blocking(0); }

/* ---------------- numeric prompt: line buffer, Enter applies --------------- */
static struct { char b[16]; int n; char cmd; int def; } IN;

static void input_begin(char cmd, const char *prompt, int def)
{
    printf("%s [%d]: ", prompt, def); fflush(stdout);
    IN.n = 0; IN.cmd = cmd; IN.def = def;
    mode = M_INPUT;
}

static void input_done(char cmd, int v)
{
    switch (cmd) {
        case 'f': S.ltf = (unsigned)v & 15u; cfg_write();
                  printf("LTF repeat %u (bitstream rev 3 or later; transmitter must use the same value)\r\n", S.ltf); break;
        case 't': S.thr = (unsigned)v & 255; cfg_write(); break;
        case 'o': S.toffs = v; cfg_write(); break;
        case 'b': S.bbsh = (unsigned)v & 7; cfg_write(); break;
        case 'r': S.rmin = (u32)v; cfg_write(); agc_manual("r"); break;
        case 'd': blocking_begin(); cmd_dump(v); blocking_end(); break;
        default: break;
    }
}

static void input_feed(char c)                          /* rev 3.7 read_int(), one key per call */
{
    if (c == '\r' || c == '\n') {
        int v = IN.def;
        IN.b[IN.n] = 0; printf("\r\n");
        if (IN.n != 0) v = (int)strtol(IN.b, NULL, 10);
        mode = M_MENU;
        input_done(IN.cmd, v);
        if (mode == M_MENU) menu_prompt();
        return;
    }
    if ((c == 8 || c == 127) && IN.n) { IN.n--; printf("\b \b"); fflush(stdout); return; }
    if (IN.n < 15 && ((c >= '0' && c <= '9') || (c == '-' && IN.n == 0))) {
        IN.b[IN.n++] = c; putchar(c); fflush(stdout);
    }
}

/* ---------------- menu: one key, no Enter (rx_log.m sends single keys) ---- */
static void menu_cmd(char c)
{
    switch (c) {
        case 'h': help(); break;
        case 's': cmd_status(); break;
        case 'n': blocking_begin(); cmd_noise(); blocking_end(); agc_manual("n"); break;
        case 'l': blocking_begin(); cmd_level(); blocking_end(); break;
        case 'd': input_begin('d', "packets of 4096 samples (0.512 s each)", 4); break;
        case 'm': blocking_begin(); cmd_monitor(); blocking_end(); break;
        case 'g': g_start(); break;
        case '+': if (S.gain < 15) { S.gain++; S.rmin = rmin_sat(4.0 * S.rmin); }
                  cfg_write(); printf("gain_shift %u  (rmin -> %lu)\r\n", S.gain, (unsigned long)S.rmin);
                  agc_manual("+"); break;
        case '-': if (S.gain > 0)  { S.gain--; S.rmin = rmin_sat(S.rmin / 4.0); }
                  cfg_write(); printf("gain_shift %u  (rmin -> %lu)\r\n", S.gain, (unsigned long)S.rmin);
                  agc_manual("-"); break;
        case 'p': S.nboff ^= 1u; cfg_write();
                  printf("narrow-band rejection %s (bitstream rev 2 or later)\r\n", S.nboff ? "off" : "ON"); break;
        case 'f': input_begin('f', "LTF repeat period (0 = off, 4, 8)", (int)S.ltf); break;
        case 'v': S.verbose ^= 1u;
                  printf("display in 'g': %s\r\n", S.verbose ? "VERBOSE (text per frame, AGC/rmin info)" : "compact"); break;
        case 'a': S.agc ^= 1u;
                  printf("auto level %s (AGC + rmin from the measured level while 'g' runs)\r\n", S.agc ? "ON" : "off"); break;
        case 't': input_begin('t', "thr (1/256, e.g. 150)", (int)S.thr); break;
        case 'o': input_begin('o', "toffs (samples, signed)", S.toffs); break;
        case 'b': input_begin('b', "bb_shift 0..7", (int)S.bbsh); break;
        case 'c': S.ch ^= 1; cfg_write(); printf("ADC channel %c\r\n", S.ch ? 'R' : 'L'); break;
        case 'k': S.test ^= 1u;
                  printf("test mode %s (MATLAB run_tx.m: S.mode = 'test')\r\n", S.test ? "ON" : "off"); break;
        case 'e': S.fec ^= 1u;
                  printf("FEC %s (MATLAB run_tx.m: S.fec = true)\r\n", S.fec ? "ON" : "off"); break;
        case 'r': input_begin('r', "rmin", (int)S.rmin); break;
        default: break;
    }
}

/* ---------------- UART keys, never waits ----------------------------------- */
static void uart_poll(void)
{
    if (mode == M_RUN) {
        /* during the drains of 'g' keys stay in the UART FIFO (as in rev 3.7);
         * only the first key after the start is taken: '?' = status, other = stop */
        if (G.state != G_RUN || G.stop || !uart_rx_ready()) return;
        char c = uart_rx_get();
        if (c == '?') g_status_line(); else G.stop = 1;
        return;
    }
    if (!uart_rx_ready()) return;
    char c = uart_rx_get();
    if (mode == M_INPUT) { input_feed(c); return; }
    printf("%c\r\n", c);
    menu_cmd(c);
    if (mode == M_MENU) menu_prompt();
}

int main(void)
{
    Xil_DCacheEnable();
    setvbuf(stdout, NULL, _IONBF, 0);    /* printf -> outbyte at once: one queue with xil_printf */
    uart_set_blocking(1);                /* start-up: nothing may be lost */
    XTime_GetTime(&t_boot); t_alive = t_boot;
    printf("\r\n\r\nOFDM33 RX app rev 4.0-eth (rev 3.7 + Ethernet M3, " __DATE__ " " __TIME__ ")  (I2S 0x%08lx, DMA bits 0x%08lx raw 0x%08lx, GPIO 0x%08lx/0x%08lx)\r\n",
           (unsigned long)I2S_BASE, (unsigned long)DMA_BITS, (unsigned long)DMA_RAW,
           (unsigned long)GPIO_CFG, (unsigned long)GPIO_STAT);
    make_whiten();
    fec_init();
    S.sync_en = 0; cfg_write();
    i2s_init();
    dma_reset(DMA_BITS); dma_reset(DMA_RAW);
    usleep(100000);
    S.sync_en = 0; cfg_write();          /* frame detector runs only inside 'g' */
    /* GIC (once, inside the first XSetupInterruptSystem), TTC, lwIP, GEM3, port 5000 */
    if (net_init() == 0)
        printf("Ethernet: 192.168.1.10 TCP port %d (one client)\r\n", NET_PORT);
    else
        printf("!! Ethernet init failed: the receiver runs without network\r\n");
    counters_update();
    help(); cmd_status();
    uart_set_blocking(0);                /* superloop: the receiver never waits for the UART */
    menu_prompt();
    for (;;) {
        XTime a = xt_now();
        blocking_ran = 0;
        net_idle();                      /* 1. lwIP timers, link, xemacif_input, net_pump */
        counters_update();
        if (mode == M_RUN) g_step();     /* 2. receiver: poll, never wait                 */
        uart_poll();                     /* 3. one UART key                               */
        alive_tick();
        net_pump();                      /* 4. packets of this pass -> TCP                */
        uart_tx_pump();                  /*    UART ring -> TX FIFO                       */
        if (!blocking_ran) {
            u32 us = (u32)((xt_now() - a) * 1000000ull / (XTime)COUNTS_PER_SECOND);
            if (us > loop_max_win) loop_max_win = us;
            if (mode == M_RUN && us > loop_max_g) loop_max_g = us;
        }
    }
    return 0;
}

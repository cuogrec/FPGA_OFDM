/* app_sim_cost.h -- included in the patched app after the RX2 block: charges simulated CPU time to the slow calls
 * (A53 times measured 22/12: soft REP2 3.45 ms, soft FEC 6.7 ms, failed frame 23-27 ms; RX2: sim_us_lag, sim_us_try). */
static void sim_level_analyze(const u32 *b, lvl_t *L) { level_analyze(b, L); sim_cpu(3000); }
#define level_analyze sim_level_analyze
static int sim_frame_decode(const u8 *d, int e, u8 *p, int *t, int *r, int *n)
{ int ok = frame_decode(d, e, p, t, r, n); sim_cpu(ok ? 5000 : 15000); return ok; }
#define frame_decode sim_frame_decode
static int sim_frame_decode_soft(const s8 *l, int e, int c, u8 *p, int *t, int *r, int *n, int *path)
{ int ok = frame_decode_soft(l, e, c, p, t, r, n, path); sim_cpu(ok ? 5000 : 25000); return ok; }
#define frame_decode_soft sim_frame_decode_soft
static int sim_rx2_busy;                                 /* number of rx2_push calls */
#ifdef RX2_FRAME
static double sim_rx2_us, sim_rx2_max;                   /* RX2 time of this packet, longest */
static void sim_rx2_push(const u32 *w, int n) { rx2_push(w, n); sim_rx2_us = 300; sim_cpu(300); sim_rx2_busy++; }
#define rx2_push sim_rx2_push
static int sim_rx2_next(int t, int t2, int ns, int comb, u8 *q, rx2_info *I, u32 *st)
{
    u32 p0 = rx2_base + (u32)rx2_pos;
    int r = rx2_next(t, t2, ns, comb, q, I, st);
    double us = (r < 0 ? (double)(rx2_base + (u32)rx2_pos - p0) : (double)(*st - p0) + RX2_PEAK) * sim_us_lag + (r < 0 ? 0.0 : I->ntry * sim_us_try);
    sim_rx2_us += us; if (sim_rx2_us > sim_rx2_max) sim_rx2_max = sim_rx2_us;
    sim_cpu(us);
    return r;
}
#define rx2_next sim_rx2_next
#endif

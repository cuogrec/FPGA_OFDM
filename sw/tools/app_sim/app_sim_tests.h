/* app_sim_tests.h -- tests of app rev 4.1 (docs/CLAUDE_TASK_RX2.md, phase B) */
/* number of printed messages of n frames whose text is exactly the one sent (last n frames of tx[] with that total) */
static int msg_right(int n)
{
    static char m[256 * 110]; char h[64]; int L = 0, k = ntx - 1, c = 0; const char *p = ulog;
    while (k >= 0 && !(tx[k].info[1] == n && tx[k].info[0] == n - 1)) k--;
    if (k < n - 1) return 0;
    for (int f = k - n + 1; f <= k; f++) { memcpy(m + L, tx[f].info + 3, tx[f].info[2]); L += tx[f].info[2]; }
    m[L] = 0; int hl = snprintf(h, sizeof h, ">>> message complete (%d frames): ", n);
    while ((p = strstr(p, h)) != 0) { p += hl; if (!strncmp(p, m, (size_t)L) && p[L] == '\r') c++; }
    return c;
}
/* strong text: PL decodes everything, RX2 finds the same frames and prints none of them, gain stays at 7 */
static void t_strong(void)
{
    double e = tx_text(3, 2, 12, 3, 150, 300);
    key_at(200, "e"); key_at(500, "s"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(num("sync frames", "sync frames ") == 0 && num("gain_shift 7", "gain_shift ") == 7, "power-on: gain_shift %g", num("gain_shift ", "gain_shift "));
    check(count("[OK ]") == 36 && count("[BAD]") == 0, "36 frames sent, %d OK lines, %d BAD", count("[OK ]"), count("[BAD]"));
    check(rx2_lines() == 0, "RX2 lines (all frames were already decoded by the PL path): %d", rx2_lines());
    check(count(">>> message complete (12 frames)") == 1 && count(">>> message repeated") == 2, "message complete %d, repeated %d", count(">>> message complete"), count(">>> message repeated"));
    check(msg_right(12) == 1, "printed text = text sent");
    check(num("rx2:", "rx2: ") == 36, "RX2 found %g frames", num("rx2:", "rx2: "));
    check(num("level:", "gain_shift ") == 7 && count("CLIP") == 0, "gain at the end %g", num("level:", "gain_shift "));
}
/* text at 6 dB, rmin set by hand (6000): PL gets a part, RX2 the rest; every frame printed exactly once */
static void t_mixed(void)
{
    double e = tx_text(3, 2, 12, 3, 60, snr2rms(6)); int s = -1, n = -1, l = -1, f = -1; double c = 0; long t = -1; char z[8] = "";
    key_at(200, "e"); key_at(300, "r6000\r"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    int pl = count("[OK ]") - rx2_lines();
    check(count("[OK ]") == 36, "36 frames sent, %d OK lines (PL %d, RX2 %d)", count("[OK ]"), pl, rx2_lines());
    check(pl > 5 && pl < 36, "PL path decodes a part: %d", pl);
    check(num("rx2:", "rx2: ") == 36 && num("rx2:", "frames, ") == 36, "RX2 found %g, OK %g", num("rx2:", "rx2: "), num("rx2:", "frames, "));
    check(num("rx2:", "OK (") == rx2_lines(), "missed by the PL path: %g", num("rx2:", "OK ("));
    const char *p = last("  rx2\r"); while (p && p > ulog && p[-1] != '\n') p--;
    check(p && sscanf(p, "[OK ] t %ld ms seq %d/%d len %d CFO %lf Hz bytes 0  fixed %d  rx%7[^\r]", &t, &s, &n, &l, &c, &f, z) == 7 && n == 12 && !strcmp(z, "2"),
          "format of an RX2 line: %.*s", p ? (int)strcspn(p, "\r") : 0, p ? p : "");
    check(count(">>> message complete (12 frames)") == 1 && count(">>> message repeated") == 2, "message complete %d, repeated %d", count(">>> message complete"), count(">>> message repeated"));
}
/* text at -2.5 dB: PL finds nothing, RX2 needs the repeats */
static void t_weak(void)
{
    double e = tx_text(3, 2, 12, 3, 150, snr2rms(-2.5));
    key_at(200, "e"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(count("[OK ]") - rx2_lines() == 0, "PL path: %d frames", count("[OK ]") - rx2_lines());
    check(num("rx2:", "rx2: ") >= 35, "RX2 found %g of 36", num("rx2:", "rx2: "));
    check(count("  rx2 x") >= 6, "decoded by combining: %d", count("  rx2 x"));
    check(count(">>> message complete (12 frames)") >= 1 && msg_right(12) >= 1, "message complete %d, text right %d", count(">>> message complete"), msg_right(12));
}
/* the same without combining: message must not complete, nothing wrong printed */
static void t_weak_nocomb(void)
{
    double e = tx_text(3, 2, 12, 3, 150, snr2rms(-2.5));
    key_at(200, "e"); key_at(300, "C"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(count("  rx2 x") == 0, "decoded by combining with 'C' off: %d", count("  rx2 x"));
    check(count(">>> message complete") == 0, "message complete %d", count(">>> message complete"));
}
/* test mode, 60 frames at 3 dB, then 40 at -1 dB: one X line per frame (also for failed frames), never combined */
static void t_test(void)
{
    double e = tx_test(tx_test(3, 2, 60, 150, snr2rms(3)), 2, 40, 150, snr2rms(-1));
    key_at(200, "ek"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    int nx = 0, ok = 0, ok2 = 0, comb = 0, bad = 0, sq = 1; const char *p = ulog; double t0 = 0, dmax = 0;
    while ((p = strstr(p, "\nX,")) != 0) {
        double v[12]; int n = 0; const char *q = p + 3;
        if (*q == 't') { p += 3; continue; }
        while (n < 12) { v[n++] = atof(q); q = strchr(q, ','); if (!q) break; q++; }
        if (n == 12) {
            double t = v[0] / 1000 + 1.0;                 /* 'g' was pressed at 1.0 s */
            if (nx == 0) t0 = t;
            if (fabs(t - t0 - nx * 0.51) > dmax) dmax = fabs(t - t0 - nx * 0.51);
            if (nx < 60) ok += v[2] == 1; else ok2 += v[2] == 1;
            comb += v[10] != 1; bad += v[2] == 1 ? v[4] != 0 : v[1] != -1 || v[4] != -1 || v[6] != -1;
            if (v[2] == 1 && (int)v[1] != (nx < 60 ? nx : nx - 60) % 50) sq = 0;
        } else bad++;
        nx++; p += 3;
    }
    check(count("\nX,t_ms,") == 1, "X header line");
    check(nx == 100 && ok >= 59 && ok2 > 5 && ok2 < 40, "60 + 40 frames sent, X lines %d, ok %d + %d", nx, ok, ok2);
    check(bad == 0 && sq, "wrong lines (bit errors in an ok frame, no -1 in a failed one): %d, seq in order: %d", bad, sq);
    check(comb == 0, "combined frames in test mode: %d", comb);
    check(fabs(t0 - 3.36) < 0.03 && dmax < 0.01, "t_ms: first frame ends at %.3f s (sent 3.360), worst step error %.1f ms", t0, 1e3 * dmax);
}
/* AGC: strong signal lowers the gain, 75 s of silence bring it back to 7, then weak frames */
static void t_agc(void)
{
    double e = tx_text(3, 2, 12, 2, 150, 900); double w = e + 110;
    double e2 = tx_text(w, 2, 12, 1, 150, snr2rms(3));
    key_at(200, "e"); key_at(300, "v"); key_at(1000, "g"); key_at(1000 * e2 + 1500, "x"); run_app();
    int gmin = 15; const char *p = ulog;
    while ((p = strstr(p, "# AGC gain_shift")) != 0) { int a, b; if (sscanf(p, "# AGC gain_shift %d to %d", &a, &b) == 2 && b < gmin) gmin = b; p += 10; }
    check(gmin <= 6, "strong signal: gain went down to %d", gmin);
    check(num("level:", "gain_shift ") == 7, "gain after 110 s of silence: %g", num("level:", "gain_shift "));
    check(count(">>> message complete") >= 2 || count(">>> message repeated") >= 1, "message complete %d, repeated %d", count(">>> message complete"), count(">>> message repeated"));
}
/* 'n' during a noise burst: median, not mean */
static void t_noise(void)
{
    nb[nnb].t0 = 1.2; nb[nnb].t1 = 1.45; nb[nnb++].gain = 6;
    key_at(200, "a"); key_at(800, "n"); key_at(8000, "n"); key_at(14000, "s"); run_app();
    const char *p = strstr(ulog, "R_noise "); double a = p ? atof(p + 8) : 0, b = num("Noise:", "R_noise ");
    check(a > 2600 && a < 3500, "R_noise with a burst: %.0f (3056 without)", a);
    check(b > 2600 && b < 3500, "R_noise without: %.0f", b);
    check(count("not steady") == 1, "warnings: %d", count("not steady"));
}
/* slow CPU: 330 ms per packet for the search, nothing may be lost */
static void t_slow(void)
{
    double e = tx_text(3, 1, 6, 6, 50, snr2rms(6));
    sim_us_lag = 80; sim_us_try = 14000;
    key_at(1000, "g"); key_at(1000 * e + 3000, "x"); run_app();
    check(count("[OK ]") == 36, "36 frames sent, %d OK lines", count("[OK ]"));
    check(raw_lost == 0 && bits_lost == 0, "FIFO overflow: raw %d, bits %d", raw_lost, bits_lost);
    check(!(num("rx2:", "overrun ") > 0), "overruns %g", num("rx2:", "overrun "));
}
/* CPU far too slow for RX2 (820 ms per 512 ms packet of noise): the PL path must not lose anything, 'g' must stop,
 *    the stop line must show the problem. Frames printed twice are accepted here. */
static void t_overload(void)
{
    double e = tx_text(40, 2, 12, 4, 50, 300);
    sim_us_lag = 200;
    key_at(200, "e"); key_at(1000, "g"); key_at(1000 * e + 3000, "x"); run_app();
    check(num("stopped:", "stopped: ") == 48 && bits_lost == 0, "PL path: %g of 48 frames, lost in the FIFO %d", num("stopped:", "stopped: "), bits_lost);
    check(raw_lost == 0, "raw samples lost in the FIFO: %d", raw_lost);
    check(num("rx2:", "overrun ") > 0, "overruns reported: %g", num("rx2:", "overrun "));
    check(num("rx2:", "max ") > 512, "time per packet reported: max %g ms", num("rx2:", "max "));
}
/* bitstream rev 4: hard frames from the PL, RX2 as usual */
static void t_rev4(void)
{
    double e = tx_text(3, 2, 12, 2, 150, snr2rms(3)); pl_rev5 = 0;
    key_at(200, "e"); key_at(500, "s"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(num("sync_en", "  pl ") == 4, "pl %g", num("sync_en", "  pl "));
    check(num("rx2:", "frames, ") >= 23, "RX2 OK %g of 24", num("rx2:", "frames, "));
    check(count(">>> message complete (12 frames)") == 1, "message complete %d", count(">>> message complete"));
}
/* ltf 4: RX2 must stay off and say so; 'R' off: no RX2 */
static void t_off(void)
{
    double e = tx_text(3, 2, 12, 1, 150, 300);
    key_at(200, "e"); key_at(300, "R"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(rx2_lines() == 0 && !(num("rx2:", "rx2: ") > 0), "RX2 switched off with 'R': %d lines", rx2_lines());
    check(count("[OK ]") == 12, "PL path: %d of 12", count("[OK ]"));
    check(sim_rx2_busy == 0, "rx2_push calls: %d", sim_rx2_busy);
}
static void t_ltf(void)
{
    key_at(200, "f4\r"); key_at(1000, "g"); key_at(6000, "x"); run_app();
    check(sim_rx2_busy == 0, "ltf 4: rx2_push calls %d", sim_rx2_busy);
    check(count("RX2 ON") == 0, "no 'RX2 ON' line");
}
/* 10 minutes with a wrong ADC clock (600 ppm, far more than real): PL and RX2 times must stay together */
static void drift(double ppm)
{
    double e = 3; sim_ppm = ppm;
    for (int k = 0; k < 6; k++) e = tx_text(k * 120 + 3, 2, 12, 4, 150, 300);
    key_at(200, "e"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(count("[OK ]") == 288 && rx2_lines() == 0, "288 frames sent, %d OK lines, %d of them from RX2", count("[OK ]"), rx2_lines());
    check(num("rx2:", "rx2: ") == 288, "RX2 found %g", num("rx2:", "rx2: "));
}
static void t_slowclk(void) { drift(600); }
static void t_fastclk(void) { drift(-600); }
/* one-frame message, short gap: the same seq every 410 ms is not a duplicate of the frame before */
static void t_single(void)
{
    double e = tx_text(3, 2, 1, 40, 20, snr2rms(5.5));
    key_at(200, "e"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(count("[OK ]") == 40, "40 frames sent, %d OK lines (RX2 %d)", count("[OK ]"), rx2_lines());
}
/* the board expects FEC, the transmitter sends REP2 */
static void t_type(void)
{
    double e = tx_text(3, 2, 12, 1, 150, snr2rms(3));
    key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(count("  (REP2 frame)  rx2") == 12, "12 REP2 frames sent, RX2 lines with (REP2 frame): %d", count("  (REP2 frame)  rx2"));
    check(count(">>> message complete (12 frames)") == 1, "message complete %d", count(">>> message complete"));
}
/* 'g' twice: the second run starts clean (stopped in the middle of a message, 2.3 s in the menu between) */
static void t_twice(void)
{
    double e = tx_text(3, 2, 12, 2, 150, snr2rms(3)), w = e + 1.0;
    double e2 = tx_text(w, 2, 7, 1, 150, snr2rms(3));
    key_at(200, "e"); key_at(1000, "g"); key_at(1000 * e - 1700, "x"); key_at(1000 * e + 600, "g"); key_at(1000 * e2 + 1500, "x"); run_app();
    check(count("Receiving...") == 2 && count("stopped:") == 2, "'g' run %d times", count("stopped:"));
    check(num("rx2:", "rx2: ") == 7 && num("rx2:", "frames, ") == 7, "second run: RX2 found %g, OK %g of 7", num("rx2:", "rx2: "), num("rx2:", "frames, "));
    check(count(">>> message complete (12 frames)") == 1 && count(">>> message complete (7 frames)") == 1, "messages complete: %d with 12 frames, %d with 7", count(">>> message complete (12 frames)"), count(">>> message complete (7 frames)"));
    check(msg_right(7) == 1, "second run: printed text = text sent");
    double t = 0; const char *p = last("Receiving..."); p = p ? strstr(p, "[OK ] t ") : 0; if (p) t = atof(p + 8);
    check(fabs(t / 1000 + (e + 0.6) - (w + 0.36)) < 0.1, "second run: first frame at %.0f ms after 'g' (sent %.0f)", t, 1000 * (w + 0.36 - e - 0.6));
}
/* second path 0.8 turning at 2 Hz: the later steps of RX2 (pilot interpolation, decision directed) are needed */
static void t_moving(void)
{
    double e = tx_text(3, 1, 6, 6, 150, snr2rms(15)); sim_a2 = 0.8; sim_dop = 2;
    key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(num("rx2:", "rx2: ") == 36, "RX2 found %g of 36", num("rx2:", "rx2: "));
    check(num("rx2:", "frames, ") >= 32, "RX2 OK %g of 36 (step A alone: 3)", num("rx2:", "frames, "));
}
/* second path 0.7, 1.5 ms later, turning at 2 Hz, 12 dB: only the channel tracking of RX2 (app 4.4) follows it */
static void t_track(void)
{
    double e = tx_text(3, 1, 6, 6, 150, snr2rms(12)); sim_a2 = 0.7; sim_dop = 2; sim_d2 = 12;
    key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(num("rx2:", "rx2: ") == 36, "RX2 found %g of 36", num("rx2:", "rx2: "));
    check(num("rx2:", "frames, ") >= 34, "RX2 OK %g of 36 (app 4.3: 5)", num("rx2:", "frames, "));
    check(count(">>> message complete") == 1 && msg_right(6) == 1, "message complete %d, text right %d", count(">>> message complete"), msg_right(6));
    check(raw_lost == 0 && bits_lost == 0 && !(num("rx2:", "overrun ") > 0), "FIFO overflow: raw %d, bits %d, overruns %g", raw_lost, bits_lost, num("rx2:", "overrun "));
}
/* 2 m/s towards / away from the receiver (CFO +-44 Hz), 6 dB: RX2 must find and decode the frames like standing still */
static void fast(double v)
{
    double e = tx_text(3, 1, 6, 4, 150, snr2rms(6)); sim_mps = v;
    key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(num("rx2:", "rx2: ") == 24 && num("rx2:", "frames, ") >= 23, "24 frames sent at %.1f m/s, RX2 found %g, OK %g", v, num("rx2:", "rx2: "), num("rx2:", "frames, "));
    check(count(">>> message complete") == 1 && msg_right(6) == 1, "message complete %d, text right %d", count(">>> message complete"), msg_right(6));
}
static void t_fast(void) { fast(2); }
static void t_away(void) { fast(-2); }
/* strong 30 kHz tone beside the band (tank 24/12), weak text: RX2 must find every frame as without the tone */
static void t_tone30(void)
{
    double e = tx_text(3, 2, 12, 3, 150, snr2rms(3)); sim_tone = 20;
    key_at(200, "e"); key_at(1000, "g"); key_at(1000 * e + 1500, "x"); run_app();
    check(num("rx2:", "rx2: ") == 36 && num("rx2:", "frames, ") >= 35, "36 frames sent, RX2 found %g, OK %g", num("rx2:", "rx2: "), num("rx2:", "frames, "));
    check(count(">>> message complete") == 1 && msg_right(12) == 1, "message complete %d, text right %d", count(">>> message complete"), msg_right(12));
}
/* silence: nothing printed */
static void t_silence(void)
{
    key_at(1000, "g"); key_at(121000, "x"); run_app();
    check(count("[OK ]") == 0 && rx2_lines() == 0, "120 s of noise: OK lines %d", count("[OK ]"));
    check(num("rx2:", "rx2: ") == 0, "RX2 found %g", num("rx2:", "rx2: "));
}
typedef struct { const char *name, *what; void (*f)(void); } tst;
static const tst tests[] = {
    { "strong",  "text REP2, strong signal", t_strong },
    { "mixed",   "text REP2, 6 dB: PL and RX2 share the work", t_mixed },
    { "weak",    "text REP2 x3, -2.5 dB: only RX2 with combining", t_weak },
    { "nocomb",  "the same, 'C' off", t_weak_nocomb },
    { "test",    "test mode REP2, 3 dB and -1 dB: X lines", t_test },
    { "agc",     "strong signal, silence, weak signal", t_agc },
    { "noise",   "'n' hit by a noise burst", t_noise },
    { "slow",    "slow CPU, FEC text, gap 50 ms", t_slow },
    { "overload","CPU too slow for RX2", t_overload },
    { "rev4",    "bitstream rev 4", t_rev4 },
    { "off",     "RX2 switched off", t_off },
    { "ltf",     "ltf 4", t_ltf },
    { "slowclk", "10 min, ADC clock 600 ppm slow", t_slowclk },
    { "fastclk", "10 min, ADC clock 600 ppm fast", t_fastclk },
    { "single",  "one-frame message, gap 20 ms", t_single },
    { "type",    "board set to FEC, REP2 received", t_type },
    { "twice",   "'g' started twice", t_twice },
    { "moving",  "second path 0.8 turning at 2 Hz", t_moving },
    { "track",   "second path 0.7, 1.5 ms later, turning at 2 Hz", t_track },
    { "fast",    "2 m/s towards the receiver", t_fast },
    { "away",    "2 m/s away", t_away },
    { "tone30",  "text REP2, 3 dB, strong 30 kHz tone beside the band", t_tone30 },
    { "silence", "2 min of noise", t_silence },
};
#define NTESTS ((int)(sizeof tests / sizeof tests[0]))

// ============================================================================
// tb_qpsk_demap : XSim unit test of rtl/ofdm_qpsk_demap.v
//  Part 1 (soft_en = 0, rev 4 test unchanged)
//    Stimulus : Z = Y*conj(H) (24-bit re/im, tuser = {last_sym,0,i}, tlast at i=63)
//               = Python eq_model + cmpy model (16x16 -> 33 bit, 24 MSB, truncate)
//    Checks   : every output word + TLAST vs py/ref_model.py demap_model (bit-exact)
//               and bit errors vs the transmitted frames (sim/gen_vectors.py bits)
//  Part 2 (soft_en = 1, rev 5)
//    Stimulus : Z of the frames in sim/mc/results/soft_vectors.mat (sim/mc/soft_selftest.py:
//               sim/mc ADC level and board levels |bb| ~6..55 LSB incl. 45 and 15 LSB)
//    Checks   : every byte (lambda) + TLAST vs lam_nrmf_16 of soft_vectors.mat
//               (bit-exact model sim/mc/soft_model.py, SOFT_SH = 16), 448 words/frame;
//               sign of every lambda vs the hard bits of ref_model.demap_model;
//               soft_en is flipped in the middle of every frame (must be ignored:
//               the mode is latched at the first data symbol of the frame)
//  Part 3 (switching) : frames 0..7 again, soft_en per frame from soft_sw_mode.txt,
//               expected hard words (soft_en = 0) or soft words (soft_en = 1)
//  frame_cnt : counts every frame; bit 15 inverted while soft_en = 1
//  Handshake: random input gaps, random m_axis_tready
// ============================================================================
`timescale 1ns/1ps
module tb_qpsk_demap;
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;

    reg [1023:0] vdir;
    reg [56:0] zin [0:8191]; integer nin;
    reg [32:0] ew  [0:1023]; integer new_;
    reg [31:0] tx  [0:1023]; integer ntx;
    // soft vectors
    reg [56:0] szin [0:65535]; integer nsz;
    reg [32:0] sew  [0:32767]; integer nse;          // expected soft words, 448 / frame
    reg [32:0] shw  [0:8191];  integer nsh;          // hard words of the same frames, 56 / frame
    integer slvl [0:63];
    reg [32:0] swe  [0:8191];  integer nswe;         // switching test: expected words
    integer swm [0:15]; integer nswm;
    integer fd, r; reg [63:0] hv; integer iv;
    initial begin
        if (!$value$plusargs("vec=%s", vdir)) vdir = "vec";
        fd = $fopen({vdir, "/demap_in.hex"}, "r"); nin = 0;
        if (fd == 0) begin $display("FATAL: cannot open demap_in.hex"); $finish; end
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin zin[nin] = hv[56:0]; nin = nin + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/demap_words.hex"}, "r"); new_ = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin ew[new_] = hv[32:0]; new_ = new_ + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/tx_words.hex"}, "r"); ntx = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin tx[ntx] = hv[31:0]; ntx = ntx + 1; end end
        $fclose(fd);
        $display("tb_qpsk_demap: %0d Z samples (%0d symbols), %0d expected words, %0d TX words", nin, nin / 64, new_, ntx);
        fd = $fopen({vdir, "/soft_in.hex"}, "r"); nsz = 0;
        if (fd == 0) begin $display("FATAL: cannot open soft_in.hex"); $finish; end
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin szin[nsz] = hv[56:0]; nsz = nsz + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/soft_exp.hex"}, "r"); nse = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin sew[nse] = hv[32:0]; nse = nse + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/soft_hard.hex"}, "r"); nsh = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin shw[nsh] = hv[32:0]; nsh = nsh + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/soft_lvl.txt"}, "r"); r = 0;
        while (!$feof(fd)) begin if ($fscanf(fd, "%d\n", iv) == 1) begin slvl[r] = iv; r = r + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/soft_sw_exp.hex"}, "r"); nswe = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin swe[nswe] = hv[32:0]; nswe = nswe + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/soft_sw_mode.txt"}, "r"); nswm = 0;
        while (!$feof(fd)) begin if ($fscanf(fd, "%d\n", iv) == 1) begin swm[nswm] = iv; nswm = nswm + 1; end end
        $fclose(fd);
        $display("tb_qpsk_demap soft: %0d Z samples (%0d frames), %0d expected soft words, %0d hard words; switching test %0d frames, %0d words",
                 nsz, nsz / 1024, nse, nsh, nswm, nswe);
    end

    // ---------------- DUT ----------------
    reg  [47:0] s_d = 0; reg [7:0] s_u = 0; reg s_l = 0, s_v = 0; wire s_r;
    wire [31:0] w_d; wire w_l, w_v; reg w_r = 0; wire [15:0] fcnt;
    reg soft_en = 0;
    ofdm_qpsk_demap #(.SOFT_SH(16)) u_dem (.aclk(clk), .aresetn(rstn), .soft_en(soft_en),
        .s_axis_tdata(s_d), .s_axis_tuser(s_u), .s_axis_tlast(s_l), .s_axis_tvalid(s_v), .s_axis_tready(s_r),
        .m_axis_tdata(w_d), .m_axis_tlast(w_l), .m_axis_tvalid(w_v), .m_axis_tready(w_r), .frame_cnt(fcnt));

    // waveform helpers
    wire signed [23:0] z_re = s_d[23:0], z_im = s_d[47:24];
    wire signed [15:0] c_re = u_dem.Cr, c_im = u_dem.Ci;
    wire bit_i = u_dem.dre[40], bit_q = u_dem.dim[40];
    wire signed [7:0] lam_i = u_dem.lam_i, lam_q = u_dem.lam_q;
    wire [5:0] lam_sh = u_dem.sh;
    integer sym = 0;

    // ---------------- stimulus ----------------
    integer part = 1;                       // 1 hard, 2 soft, 3 switching
    integer seed = 23, k = 0, fr = 0, nframes_in = 0, sw_frame = 0;
    task send(input [56:0] v); begin
        while (($random(seed) & 7) == 0) @(posedge clk);
        s_d <= v[47:0]; s_u <= v[55:48]; s_l <= v[56]; s_v <= 1;
        @(posedge clk); while (!s_r) @(posedge clk);
        s_v <= 0;
        if (v[56]) sym = sym + 1;
    end endtask
    reg fc_ok;
    initial begin
        fc_ok = 1;
        repeat (10) @(posedge clk); rstn <= 1;
        repeat (5) @(posedge clk);
        // ---- part 1: hard, original vectors
        for (k = 0; k < nin; k = k + 1) send(zin[k]);
        nframes_in = nin / 1024;
        repeat (2000) @(posedge clk);
        // ---- part 2: soft, every frame of soft_vectors.mat; soft_en flipped after symbol 8
        part = 2;
        for (fr = 0; fr < nsz / 1024; fr = fr + 1) begin
            soft_en <= 1;
            for (k = 0; k < 1024; k = k + 1) begin
                if (k == 8 * 64) soft_en <= 0;          // mid-frame change: must have no effect
                send(szin[fr * 1024 + k]);
            end
        end
        nframes_in = nframes_in + nsz / 1024;
        soft_en <= 1;
        repeat (3000) @(posedge clk);
        // ---- part 3: switching between frames, opposite value in the middle of the frame
        part = 3;
        for (fr = 0; fr < nswm; fr = fr + 1) begin
            soft_en <= swm[fr];
            for (k = 0; k < 1024; k = k + 1) begin
                if (k == 5 * 64) soft_en <= !swm[fr];
                send(szin[fr * 1024 + k]);
            end
        end
        nframes_in = nframes_in + nswm;
        repeat (3000) @(posedge clk);
        // ---- frame_cnt: bit 15 follows soft_en (version probe), counter itself unchanged
        soft_en <= 0; repeat (3) @(posedge clk);
        if (fcnt !== nframes_in[15:0]) fc_ok = 0;
        $display("frame_cnt soft_en=0: %0d (frames sent %0d)", fcnt, nframes_in);
        soft_en <= 1; repeat (3) @(posedge clk);
        if (fcnt !== (nframes_in[15:0] ^ 16'h8000)) fc_ok = 0;
        $display("frame_cnt soft_en=1: 0x%04h (expected 0x%04h)", fcnt, nframes_in[15:0] ^ 16'h8000);
        soft_en <= 0; repeat (3) @(posedge clk);
        finish_test;
    end

    // ---------------- checks ----------------
    always @(posedge clk) w_r <= ($random(seed) & 3) != 0;
    integer nw = 0, wmis = 0, nerr = 0, txerr = 0, txerr_fr = 0, b, j;
    integer snw = 0, sbmis = 0, sbmis_fr = 0, stl = 0, ssign = 0, ssign_fr = 0, sat_fr = 0, sfr = 0;
    integer swnw = 0, swmis = 0, swfr = 0, swmis_fr = 0;
    reg [31:0] x; reg [31:0] hw; reg signed [7:0] by, eb;
    always @(posedge clk) if (rstn && w_v && w_r) begin
        if (part == 1) begin
            if (nw >= new_ || {w_l, w_d} !== ew[nw]) begin
                wmis = wmis + 1;
                if (wmis <= 10) $display("ERROR word[%0d] = %h l=%b exp %h l=%b", nw, w_d, w_l, ew[nw][31:0], ew[nw][32]);
            end
            if (nw < ntx) begin
                x = w_d ^ tx[nw];
                for (b = 0; b < 32; b = b + 1) txerr_fr = txerr_fr + x[b];
            end
            if (w_l) begin
                $display("t=%0t frame %0d done: %0d words, bit errors vs TX = %0d / 1792", $time, nw / 56, nw % 56 + 1, txerr_fr);
                txerr = txerr + txerr_fr; txerr_fr = 0;
            end
            nw = nw + 1;
        end else if (part == 2) begin
            // bytes vs soft_vectors.mat
            for (j = 0; j < 4; j = j + 1) begin
                by = w_d[8 * j +: 8]; eb = sew[snw][8 * j +: 8];
                if (snw >= nse || by !== eb) begin
                    sbmis_fr = sbmis_fr + 1;
                    if (sbmis + sbmis_fr <= 10) $display("ERROR soft frame %0d byte %0d = %0d exp %0d", snw / 448, (snw % 448) * 4 + j, by, eb);
                end
                if (by == 127 || by == -127) sat_fr = sat_fr + 1;
                // sign vs hard bit n = 4*(snw%448)+j of frame snw/448
                hw = shw[(snw / 448) * 56 + ((snw % 448) * 4 + j) / 32][31:0];
                if (by[7] !== hw[((snw % 448) * 4 + j) % 32]) ssign_fr = ssign_fr + 1;
            end
            if (w_l !== sew[snw][32]) stl = stl + 1;
            if (w_l) begin
                if (snw % 448 != 447) stl = stl + 1;
                $display("soft frame %0d (|bb| %0d LSB): %0d words, byte mismatches %0d / 1792, sign != hard bit %0d, saturated %0d",
                         sfr, slvl[sfr], snw % 448 + 1, sbmis_fr, ssign_fr, sat_fr);
                sbmis = sbmis + sbmis_fr; ssign = ssign + ssign_fr; sbmis_fr = 0; ssign_fr = 0; sat_fr = 0;
                sfr = sfr + 1;
            end
            snw = snw + 1;
        end else begin
            if (swnw >= nswe || {w_l, w_d} !== swe[swnw]) begin
                swmis_fr = swmis_fr + 1;
                if (swmis + swmis_fr <= 10) $display("ERROR switch word[%0d] = %h l=%b exp %h l=%b", swnw, w_d, w_l, swe[swnw][31:0], swe[swnw][32]);
            end
            if (w_l) begin
                $display("soft switch frame %0d soft_en=%0d: word mismatches %0d", swfr, swm[swfr], swmis_fr);
                swmis = swmis + swmis_fr; swmis_fr = 0; swfr = swfr + 1;
            end
            swnw = swnw + 1;
        end
    end

    initial begin
        $dumpfile("tb_qpsk_demap_sym.vcd");
        $dumpvars(1, tb_qpsk_demap); $dumpvars(1, tb_qpsk_demap.u_dem);
        $dumpoff;
        wait (rstn); $dumpon;
        wait (sym == 2); repeat (300) @(posedge clk); $dumpoff;
    end

    task finish_test; begin
        $display("------------------------------------------------------------");
        $display("words %0d (exp %0d) mismatches %0d, frame_cnt %0d", nw, new_, wmis, fcnt);
        $display("bit errors vs transmitted frames: %0d", txerr);
        $display("soft words %0d (exp %0d), frames %0d, byte mismatches %0d, TLAST errors %0d, sign != hard %0d",
                 snw, nse, sfr, sbmis, stl, ssign);
        $display("soft switch words %0d (exp %0d), frames %0d, word mismatches %0d", swnw, nswe, swfr, swmis);
        $display("frame_cnt / soft_en bit 15 probe: %s", fc_ok ? "ok" : "WRONG");
        if (nw != new_) nerr = nerr + 1;
        nerr = nerr + wmis;
        if (snw != nse || sfr != nsz / 1024) nerr = nerr + 1;
        nerr = nerr + sbmis + stl + ssign;
        if (swnw != nswe || swfr != nswm) nerr = nerr + 1;
        nerr = nerr + swmis;
        if (!fc_ok) nerr = nerr + 1;
        if (nerr == 0) $display("RESULT tb_qpsk_demap: PASS");
        else           $display("RESULT tb_qpsk_demap: FAIL (%0d errors)", nerr);
        $finish;
    end endtask
endmodule

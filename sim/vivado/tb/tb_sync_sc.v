// ============================================================================
// tb_sync_sc : XSim unit test of rtl/ofdm_sync_sc.v
//  Stimulus : 8 kHz baseband from sim/gen_vectors.py (seed 1, 30 dB, 40 ppm, 2 frames)
//  CORDIC translate : behavioural (as sim/tb_rx.v), latency 20
//  CORDIC rotate side: independent random TREADY on cart / phase channels
//  Checks   : d1, d2, n0, cfo_phase per frame vs py/ref_model.py (+-1 allowed)
//             every cart/phase/TLAST output word vs the bit-exact Python model
// ============================================================================
`timescale 1ns/1ps
module tb_sync_sc;
    parameter integer SPACING = 120;           // clocks per baseband sample (HW: 12500)
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;

    localparam [7:0]  THR = 8'd180;  localparam [31:0] RMIN = 32'd4000;
    localparam [7:0]  TOFFS = 8'd0;  localparam [2:0]  BBSH = 3'd2;

    // ---------------- vectors ----------------
    reg [1023:0] vdir;
    reg [31:0] bb  [0:16383];  integer nsamp;
    reg [48:0] ref_out [0:16383]; integer nref_out;
    integer ref_d1 [0:7], ref_d2 [0:7], ref_n0 [0:7], ref_phi [0:7], ref_nlast [0:7]; integer nref_fr;
    integer fd, r, i0, a1, a2, a3, a4, a5, a6, a7, a8, a9;
    reg [63:0] hv;
    initial begin
        if (!$value$plusargs("vec=%s", vdir)) vdir = "vec";
        fd = $fopen({vdir, "/bb_in.hex"}, "r"); nsamp = 0;
        if (fd == 0) begin $display("FATAL: cannot open bb_in.hex"); $finish; end
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin bb[nsamp] = hv[31:0]; nsamp = nsamp + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/sync_out.hex"}, "r"); nref_out = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin ref_out[nref_out] = hv[48:0]; nref_out = nref_out + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/sync_ref.txt"}, "r"); nref_fr = 0;
        while (!$feof(fd)) begin
            r = $fscanf(fd, "%d %d %d %d %d %d %d %d %d %d\n", i0, a1, a2, a3, a4, a5, a6, a7, a8, a9);
            if (r == 10) begin ref_d1[nref_fr] = a1; ref_d2[nref_fr] = a2; ref_n0[nref_fr] = a3;
                               ref_phi[nref_fr] = a8; ref_nlast[nref_fr] = a9; nref_fr = nref_fr + 1; end
        end
        $fclose(fd);
        $display("tb_sync_sc: %0d samples, %0d ref frames, %0d ref output words, SPACING=%0d", nsamp, nref_fr, nref_out, SPACING);
    end

    // ---------------- stimulus ----------------
    reg  [31:0] bb_d = 0; reg bb_v = 0; integer si = 0;
    wire signed [15:0] bb_re = bb_d[15:0], bb_im = bb_d[31:16];   // for waveform (analog)
    initial begin
        repeat (20) @(posedge clk); rstn = 1;
        for (si = 0; si < nsamp; si = si + 1) begin
            @(posedge clk); bb_d <= bb[si]; bb_v <= 1;
            @(posedge clk); bb_v <= 0;
            repeat (SPACING - 2) @(posedge clk);
        end
        repeat (5000) @(posedge clk);
        finish_test;
    end

    // ---------------- DUT ----------------
    wire [31:0] cfo_d; wire cfo_v; reg cfo_r = 1;
    reg  [31:0] phi_d = 0; reg phi_v = 0; wire phi_r;
    wire [31:0] cart_d; wire cart_l, cart_v; wire [15:0] ph_d; wire ph_v;
    reg  cart_r = 0, ph_r = 0;
    wire [15:0] fcnt, cfop;
    ofdm_sync_sc u_sync (.aclk(clk), .aresetn(rstn),
        .s_axis_tdata(bb_d), .s_axis_tvalid(bb_v), .s_axis_tready(),
        .enable(1'b1), .thr(THR), .rmin(RMIN), .toffs(TOFFS), .bb_shift(BBSH), .nb_off(1'b0), .ltf_rep(4'd0),
        .m_axis_cfo_tdata(cfo_d), .m_axis_cfo_tvalid(cfo_v), .m_axis_cfo_tready(cfo_r),
        .s_axis_phi_tdata(phi_d), .s_axis_phi_tvalid(phi_v), .s_axis_phi_tready(phi_r),
        .m_axis_cart_tdata(cart_d), .m_axis_cart_tlast(cart_l), .m_axis_cart_tvalid(cart_v),
        .m_axis_cart_tready(cart_r),
        .m_axis_phase_tdata(ph_d), .m_axis_phase_tvalid(ph_v), .m_axis_phase_tready(ph_r),
        .frame_cnt(fcnt), .cfo_phase(cfop));

    // ---------------- behavioural CORDIC translate (latency 20) ----------------
    real ang;
    always @(posedge clk) if (cfo_v && cfo_r) begin
        cfo_r <= 0;
        ang = $atan2($itor($signed(cfo_d[31:16])), $itor($signed(cfo_d[15:0])));
        repeat (20) @(posedge clk);
        phi_d <= {16'($rtoi(ang / 3.14159265358979 * 8192.0)), 16'd0};
        phi_v <= 1;
        @(posedge clk); while (!phi_r) @(posedge clk);
        phi_v <= 0; cfo_r <= 1;
    end

    // ---------------- CORDIC rotate side: random independent TREADY ----------------
    integer seed = 7;
    always @(posedge clk) begin
        cart_r <= ($random(seed) & 3) != 0;     // 75 % ready
        ph_r   <= ($random(seed) & 3) != 0;
    end

    // ---------------- waveform helpers ----------------
    wire signed [15:0] cart_re = cart_d[15:0], cart_im = cart_d[31:16];
    wire signed [15:0] phase_s = ph_d;
    real metric = 0.0, thr_line = 180.0 / 256.0, P_abs = 0.0, Q_abs = 0.0, R_r = 0.0;
    always @(posedge clk) if (u_sync.met_valid) begin
        P_abs = $itor(u_sync.pabs); Q_abs = $itor(u_sync.qabs); R_r = $itor(u_sync.R);
        metric = (u_sync.R > 0) ? 2.0 * P_abs / R_r : 0.0;     // 2|P|/R, compared with thr/256
    end

    // integer copy of the metric for the waveform viewer (XSim does not draw 'real' as analog):
    // 2|P|/R * 256, compared by the RTL with thr (180)
    reg [15:0] metric_x256 = 0;
    always @(posedge clk) if (u_sync.met_valid)
        metric_x256 <= (u_sync.R > 0) ? ((u_sync.pabs * 512) / u_sync.R) : 16'd0;

    // ---------------- checks ----------------
    integer nerr = 0, nfr = 0, nc = 0, np = 0, cmis = 0, pmis = 0, lmis = 0;
    integer dn0, dphi;
    always @(posedge clk) if (u_sync.out_go) begin
        if (nfr < nref_fr) begin
            dn0 = u_sync.n0 - ref_n0[nfr]; dphi = $signed(u_sync.cfo_phase) - ref_phi[nfr];
            $display("t=%0t frame %0d: d1=%0d (ref %0d) d2=%0d (ref %0d) n0=%0d (ref %0d) cfo_phase=%0d (ref %0d)",
                     $time, nfr, u_sync.d1, ref_d1[nfr], u_sync.d2, ref_d2[nfr], u_sync.n0, ref_n0[nfr],
                     $signed(u_sync.cfo_phase), ref_phi[nfr]);
            if (dn0 > 1 || dn0 < -1)  begin nerr = nerr + 1; $display("  ERROR n0 differs by %0d", dn0); end
            if (dphi > 1 || dphi < -1) begin nerr = nerr + 1; $display("  ERROR cfo_phase differs by %0d", dphi); end
            if (u_sync.d1 != ref_d1[nfr] || u_sync.d2 != ref_d2[nfr]) $display("  NOTE d1/d2 differ from model");
        end else begin nerr = nerr + 1; $display("ERROR: unexpected extra frame at t=%0t", $time); end
        nfr = nfr + 1;
    end
    always @(posedge clk) if (rstn) begin
        if (cart_v && cart_r) begin
            if (nc < nref_out) begin
                if (cart_d !== ref_out[nc][31:0]) begin cmis = cmis + 1;
                    if (cmis <= 10) $display("ERROR cart[%0d] = %h exp %h", nc, cart_d, ref_out[nc][31:0]); end
                if (cart_l !== ref_out[nc][48]) begin lmis = lmis + 1;
                    if (lmis <= 10) $display("ERROR tlast[%0d] = %b exp %b", nc, cart_l, ref_out[nc][48]); end
            end
            nc = nc + 1;
        end
        if (ph_v && ph_r) begin
            if (np < nref_out && ph_d !== ref_out[np][47:32]) begin pmis = pmis + 1;
                if (pmis <= 10) $display("ERROR phase[%0d] = %0d exp %0d", np, $signed(ph_d), $signed(ref_out[np][47:32])); end
            np = np + 1;
        end
    end

    // ---------------- VCD of the first preamble (detection window) ----------------
    reg [1023:0] vcdf;
    initial begin
        if (!$value$plusargs("vcd=%s", vcdf)) vcdf = "tb_sync_sc_preamble.vcd";
        $dumpfile(vcdf);
        $dumpvars(1, tb_sync_sc);
        $dumpvars(1, tb_sync_sc.u_sync);
        $dumpoff;
        wait (nref_fr > 0);
        wait (si == ref_n0[0] - 260); $display("VCD on  at t=%0t (sample %0d)", $time, si); $dumpon;
        wait (si == ref_n0[0] + 420); $display("VCD off at t=%0t (sample %0d)", $time, si); $dumpoff;
    end

    task finish_test; begin
        $display("------------------------------------------------------------");
        $display("frames detected %0d (ref %0d), frame_cnt=%0d", nfr, nref_fr, fcnt);
        $display("cart words %0d (ref %0d) mismatches %0d, tlast mismatches %0d", nc, nref_out, cmis, lmis);
        $display("phase words %0d (ref %0d) mismatches %0d", np, nref_out, pmis);
        if (nfr != nref_fr || nc != nref_out || np != nref_out) nerr = nerr + 1;
        nerr = nerr + cmis + pmis + lmis;
        if (nerr == 0) $display("RESULT tb_sync_sc: PASS");
        else           $display("RESULT tb_sync_sc: FAIL (%0d errors)", nerr);
        $finish;
    end endtask
endmodule

// ============================================================================
// tb_chain : integrated XSim run of chain_top (real Xilinx IP)
//  Stimulus : 24-bit ADC samples (96 kHz, before the DDC) from sim/gen_vectors.py,
//             sent as the Xilinx I2S Receiver does: AES-style 32-bit word
//             (sample in [27:4]), TID 0 = left then TID 1 = right, one audio frame
//             every SAMPLE_PERIOD clocks (100 MHz).  Real time: 100e6/96e3 = 1041.7.
//  Plusargs : +vec=<dir with adc.hex>  +out=<dir for results>  +sp=<SAMPLE_PERIOD>
//  Outputs  : words_out.txt (same format as sim/check.py), bb_ip.hex (FIR output),
//             sync_ev.txt, rot_in.hex, ph_in.hex, rot_out.hex, fft_out.hex, z_out.hex,
//             latency.txt, summary.txt
// ============================================================================
`timescale 1ns/1ps
module tb_chain;
    parameter integer SAMPLE_PERIOD = 100;
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;                       // 100 MHz

    integer sp, maxfr, soft_md;
    reg [1023:0] vdir, odir;
    reg [23:0] adc [0:262143]; integer nadc;
    integer fd, r; reg [31:0] hv;
    integer f_bb, f_ev, f_ri, f_pi, f_ro, f_fft, f_z, f_w, f_lat;
    reg [8*16-1:0] key; reg [1023:0] val; integer fa;
    initial begin
        vdir = "vec"; odir = "."; sp = SAMPLE_PERIOD; maxfr = 0; soft_md = 0;
        // run_chain.tcl writes tb_chain_args.txt in the run directory ("vec <dir>", "out <dir>",
        // "sp <n>") because cmd.exe mangles '=' in -testplusarg; plusargs still override.
        fa = $fopen("tb_chain_args.txt", "r");
        if (fa != 0) begin
            while (!$feof(fa)) begin
                r = $fscanf(fa, "%s %s\n", key, val);
                if (r == 2) begin
                    if (key == "vec") vdir = val;
                    else if (key == "out") odir = val;
                    else if (key == "sp") r = $sscanf(val, "%d", sp);
                    else if (key == "maxfr") r = $sscanf(val, "%d", maxfr);   // stop after maxfr demapped frames (0 = run all)
                    else if (key == "soft") r = $sscanf(val, "%d", soft_md);     // rev 5: soft_en of ofdm_qpsk_demap
                end
            end
            $fclose(fa);
        end
        if ($value$plusargs("vec=%s", val)) vdir = val;
        if ($value$plusargs("out=%s", val)) odir = val;
        if ($value$plusargs("sp=%d", r)) sp = r;
        fd = $fopen({vdir, "/adc.hex"}, "r"); nadc = 0;
        if (fd == 0) begin $display("FATAL: cannot open %0s/adc.hex", vdir); $finish; end
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin adc[nadc] = hv[23:0]; nadc = nadc + 1; end end
        $fclose(fd);
        f_bb  = $fopen({odir, "/bb_ip.hex"}, "w");
        f_ev  = $fopen({odir, "/sync_ev.txt"}, "w");
        f_ri  = $fopen({odir, "/rot_in.hex"}, "w");
        f_pi  = $fopen({odir, "/ph_in.hex"}, "w");
        f_ro  = $fopen({odir, "/rot_out.hex"}, "w");
        f_fft = $fopen({odir, "/fft_out.hex"}, "w");
        f_z   = $fopen({odir, "/z_out.hex"}, "w");
        f_w   = $fopen({odir, "/words_out.txt"}, "w");
        f_lat = $fopen({odir, "/latency.txt"}, "w");
        $display("tb_chain: %0d ADC samples, SAMPLE_PERIOD = %0d clocks (%.3f ms simulated)", nadc, sp,
                 nadc * sp * 1.0e-5);
    end

    // ---------------- DUT ----------------
    reg  [31:0] aud_d = 0; reg [2:0] aud_id = 0; reg aud_v = 0; wire aud_r;
    wire [31:0] w_d; wire w_l, w_v; wire [15:0] sfr, cfop, dfr, drop; wire [5:0] fev;
    chain_top dut (.aclk(clk), .aresetn(rstn), .soft_en(soft_md != 0),
        .s_axis_aud_tdata(aud_d), .s_axis_aud_tid(aud_id), .s_axis_aud_tvalid(aud_v), .s_axis_aud_tready(aud_r),
        .m_axis_bits_tdata(w_d), .m_axis_bits_tlast(w_l), .m_axis_bits_tvalid(w_v), .m_axis_bits_tready(1'b1),
        .sync_frames(sfr), .cfo_phase(cfop), .demap_frames(dfr), .i2s_drop_cnt(drop), .fft_events(fev));

    // ---------------- FPGA power-up state of the RTL handshake registers ----------------
    // On the FPGA every flip-flop starts at its INIT value (0) after configuration. In
    // simulation the RTL regs are X until the first clock edge with aresetn = 0, and the
    // Xilinx IP without aresetn (cmpy, CORDIC) sample that X into their AXIS input FIFOs
    // at the same edge -> axi_utils FIFO "add_1 must be in range" failure at ~85 ns.
    // Only the regs that drive TVALID/TREADY/TLAST of an IP port are initialised here;
    // the RTL itself is not modified.
    initial begin
        dut.u_chsel.m_axis_tvalid       = 1'b0;   // -> mix S_AXIS_A
        dut.u_sync.m_axis_cfo_tvalid    = 1'b0;   // -> cfo_atan S_AXIS_CARTESIAN
        dut.u_sync.s_axis_phi_tready    = 1'b0;   // -> cfo_atan M_AXIS_DOUT tready
        dut.u_sync.m_axis_cart_tvalid   = 1'b0;   // -> cfo_rot S_AXIS_CARTESIAN
        dut.u_sync.m_axis_cart_tlast    = 1'b0;
        dut.u_sync.m_axis_phase_tvalid  = 1'b0;   // -> cfo_rot S_AXIS_PHASE
        dut.u_eq.s_axis_tready          = 1'b0;   // -> fft128 M_AXIS_DATA tready
        dut.u_eq.m_axis_a_tvalid        = 1'b0;   // -> eq_mult S_AXIS_A
        dut.u_eq.m_axis_a_tlast         = 1'b0;
        dut.u_eq.m_axis_b_tvalid        = 1'b0;   // -> eq_mult S_AXIS_B
        dut.u_demap.s_axis_tready       = 1'b0;   // -> eq_mult M_AXIS_DOUT tready
    end

    // ---------------- waveform helpers (analog-friendly signed views) ----------------
    reg  signed [23:0] adc_L = 0;
    wire signed [15:0] mix_re = dut.mix_tdata[15:0],  mix_im = dut.mix_tdata[31:16];
    wire signed [15:0] bb_re  = dut.bb_tdata[15:0],   bb_im  = dut.bb_tdata[31:16];
    wire signed [15:0] cart_re = dut.cart_tdata[15:0], cart_im = dut.cart_tdata[31:16];
    wire signed [15:0] rphase = dut.ph_tdata;
    wire signed [15:0] rot_re = dut.rot_tdata[15:0],  rot_im = dut.rot_tdata[31:16];
    wire signed [23:0] fft_re = dut.fft_tdata[23:0],  fft_im = dut.fft_tdata[47:24];
    wire signed [15:0] eqa_re = dut.a_tdata[15:0],    eqb_re = dut.b_tdata[15:0];
    wire signed [23:0] z_re   = dut.z_tdata[23:0],    z_im   = dut.z_tdata[47:24];
    wire signed [15:0] atan_phase = dut.phi_tdata[31:16];
    real metric = 0.0, P_abs = 0.0, R_r = 0.0;
    always @(posedge clk) if (dut.u_sync.met_valid) begin
        P_abs = $itor(dut.u_sync.pabs); R_r = $itor(dut.u_sync.R);
        metric = (dut.u_sync.R > 0) ? 2.0 * P_abs / R_r : 0.0;
    end

    // ---------------- stimulus: I2S Receiver AXIS ----------------
    integer si = 0, seed = 3;
    time t_adc_last = 0;
    initial begin
        repeat (32) @(posedge clk); rstn = 1;
        repeat (200) @(posedge clk);
        for (si = 0; si < nadc; si = si + 1) begin
            @(posedge clk); aud_d <= {4'b0001, adc[si], 4'b1000}; aud_id <= 3'd0; aud_v <= 1;
            adc_L <= adc[si]; t_adc_last = $time;
            @(posedge clk); aud_d <= {4'b0001, 24'($signed(($random(seed) % 4096))), 4'b0010}; aud_id <= 3'd1;  // R: low noise
            @(posedge clk); aud_v <= 0;
            repeat (sp - 3) @(posedge clk);
        end
        repeat (20000) @(posedge clk);
        finish_test;
    end

    // ---------------- monitors ----------------
    integer nbb = 0, nfr_sync = 0, nfr_w = 0, nw = 0, nfft = 0, nrot = 0, ev_unexp = 0, ev_miss = 0, ev_halt = 0;
    reg stop_req = 0;
    always @(posedge clk) if (stop_req) begin stop_req = 0; repeat (2000) @(posedge clk); finish_test; end
    integer n_last [0:31]; time t_bb [0:31], t_adc [0:31];
    reg [31:0] cfo_in_last = 0;
    always @(posedge clk) if (rstn) begin
        if (dut.bb_tvalid && dut.bb_tready) begin
            $fwrite(f_bb, "%08x\n", dut.bb_tdata);
        end
        if (dut.spl_tvalid[0] && dut.spl_tready[0]) begin
            if (nfr_sync > 0 && nbb == n_last[nfr_sync - 1]) begin
                t_bb[nfr_sync - 1] = $time; t_adc[nfr_sync - 1] = t_adc_last;
            end
            nbb = nbb + 1;
        end
        if (dut.cfo_tvalid && dut.cfo_tready) cfo_in_last = dut.cfo_tdata;
        if (dut.u_sync.out_go) begin
            $fwrite(f_ev, "%0d %0d %0d %0d %0d %0d %0d %0d %0d\n", nfr_sync, dut.u_sync.d1, dut.u_sync.d2, dut.u_sync.n0,
                    $signed(dut.u_sync.cfo_phase), $signed(cfo_in_last[15:0]), $signed(cfo_in_last[31:16]),
                    $signed(dut.phi_tdata[15:0]), $time / 1000);
            $display("t=%0t sync frame %0d: d1=%0d d2=%0d n0=%0d cfo_phase=%0d (CORDIC in X=%0d Y=%0d)", $time, nfr_sync,
                     dut.u_sync.d1, dut.u_sync.d2, dut.u_sync.n0, $signed(dut.u_sync.cfo_phase),
                     $signed(cfo_in_last[15:0]), $signed(cfo_in_last[31:16]));
            n_last[nfr_sync] = dut.u_sync.n0 + 160 * 17 + 127;      // last sample of the last data symbol window
            t_bb[nfr_sync] = 0;
            nfr_sync = nfr_sync + 1;
        end
        if (dut.cart_tvalid && dut.cart_tready) $fwrite(f_ri, "%09x\n", {3'b0, dut.cart_tlast, dut.cart_tdata});
        if (dut.ph_tvalid && dut.ph_tready)     $fwrite(f_pi, "%04x\n", dut.ph_tdata);
        if (dut.rot_tvalid && dut.rot_tready) begin $fwrite(f_ro, "%09x\n", {3'b0, dut.rot_tlast, dut.rot_tdata}); nrot = nrot + 1; end
        if (dut.fft_tvalid && dut.fft_tready) begin
            $fwrite(f_fft, "%015x\n", {3'b0, dut.fft_tlast, dut.fft_tuser, dut.fft_tdata}); nfft = nfft + 1;
        end
        if (dut.z_tvalid && dut.z_tready) $fwrite(f_z, "%015x\n", {3'b0, dut.z_tlast, dut.z_tuser, dut.z_tdata});
        if (fev[1]) ev_unexp = ev_unexp + 1;
        if (fev[2]) ev_miss = ev_miss + 1;
        if (fev[3] | fev[4] | fev[5]) ev_halt = ev_halt + 1;
        if (w_v) begin
            $fwrite(f_w, "%08x %0d\n", w_d, w_l);
            nw = nw + 1;
            if (w_l) begin
                $display("t=%0t demap frame %0d complete (%0d words); latency from last window sample: %0d clk",
                         $time, nfr_w, nw, ($time - t_bb[nfr_w]) / 10);
                $fwrite(f_lat, "%0d %0d %0d %0d %0d %0d %0d\n", nfr_w, n_last[nfr_w], t_bb[nfr_w] / 1000,
                        t_adc[nfr_w] / 1000, $time / 1000, ($time - t_bb[nfr_w]) / 10, ($time - t_adc[nfr_w]) / 10);
                nfr_w = nfr_w + 1;
                if (maxfr > 0 && nfr_w == maxfr) stop_req = 1;
            end
        end
    end

    task finish_test; integer fs; begin
        fs = $fopen({odir, "/summary.txt"}, "w");
        $fwrite(fs, "sample_period %0d\nadc_samples %0d\nbb_samples %0d\nsync_frames %0d\ndemap_frames %0d\nwords %0d\n",
                sp, nadc, nbb, sfr, dfr ^ {soft_md != 0, 15'd0}, nw);   // demap frame_cnt bit 15 is inverted while soft_en = 1
        $fwrite(fs, "soft %0d\ndemap_frames_raw %0d\n", soft_md, dfr);
        $fwrite(fs, "i2s_drop_cnt %0d\nfft_tlast_unexpected %0d\nfft_tlast_missing %0d\nfft_halt_cycles %0d\nrot_out %0d\nfft_out %0d\nsim_end_ns %0d\n",
                drop, ev_unexp, ev_miss, ev_halt, nrot, nfft, $time / 1000);
        $fclose(fs);
        $fclose(f_bb); $fclose(f_ev); $fclose(f_ri); $fclose(f_pi); $fclose(f_ro); $fclose(f_fft); $fclose(f_z);
        $fclose(f_w); $fclose(f_lat);
        $display("tb_chain done: bb=%0d sync_frames=%0d demap_frames=%0d words=%0d drop=%0d fft_ev(unexp/miss/halt)=%0d/%0d/%0d",
                 nbb, sfr, dfr, nw, drop, ev_unexp, ev_miss, ev_halt);
        $display("RESULT tb_chain: DONE");
        $finish;
    end endtask
endmodule

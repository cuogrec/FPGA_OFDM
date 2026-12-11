// ============================================================================
// tb_sync_rot : ofdm_sync_sc (RTL) + cfo_atan (CORDIC translate) + cfo_rot (CORDIC rotate),
//               REAL Xilinx IP, connected as in tcl/ofdm33_rx_bd.tcl (xsim2 parts B3 and C)
//   8 kHz baseband (output of the bit-exact DDC model) -> ofdm_sync_sc -> cfo_atan -> ofdm_sync_sc
//   -> cart / phase -> cfo_rot -> rot_log (FFT is done in Python for the constellations)
//
//  tb_args.txt: "vec <dir with bb.hex>"  "out <dir>"  "sp <clocks per baseband sample>"
//               "thr <0..255>" "rmin <n>" "nb_off 0|1" "toffs <0..255>" "bb_shift <0..7>"
//               "n0ref <true n0 of frame 1, for the marker>" (optional)
//  Outputs: met_log.txt  <d> <pabs> <R> <qabs> <above> <nb_ok>      (every metric strobe)
//           ev_log.txt   <frame> <d1> <d2> <n0> <cfo_phase> <Pbr> <Pbi> <cfo_x> <cfo_y> <magnitude> <clk>
//           cart_log.txt <re> <im> <tlast>                            (cfo_rot cartesian inputs)
//           ph_log.txt   <phase>                                      (cfo_rot phase inputs, 2^13 = pi)
//           rot_log.txt  <re> <im> <tlast>                            (cfo_rot outputs)
//           summary.txt
// ============================================================================
`timescale 1ns/1ps
module tb_sync_rot;
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;                       // 100 MHz
    reg [63:0] cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    integer sp = 16, nin = 0, fd, r, fa, n0ref = -1, tmp;
    reg [7:0] thr = 8'd180, toffs = 8'd0; reg [31:0] rmin = 32'd4000; reg nb_off = 1'b0; reg [2:0] bb_shift = 3'd2;
    reg [31:0] hv;
    reg [31:0] bb [0:65535];
    reg [8*16-1:0] key; reg [1023:0] val, vdir, odir;
    integer f_met, f_ev, f_cart, f_ph, f_rot, f_sum;
    initial begin
        vdir = "."; odir = ".";
        fa = $fopen("tb_args.txt", "r");
        if (fa != 0) begin
            while (!$feof(fa)) begin
                r = $fscanf(fa, "%s %s\n", key, val);
                if (r == 2) begin
                    if (key == "vec") vdir = val;
                    else if (key == "out") odir = val;
                    else if (key == "sp") r = $sscanf(val, "%d", sp);
                    else if (key == "thr") begin r = $sscanf(val, "%d", tmp); thr = tmp; end
                    else if (key == "rmin") begin r = $sscanf(val, "%d", tmp); rmin = tmp; end
                    else if (key == "nb_off") begin r = $sscanf(val, "%d", tmp); nb_off = tmp; end
                    else if (key == "toffs") begin r = $sscanf(val, "%d", tmp); toffs = tmp; end
                    else if (key == "bb_shift") begin r = $sscanf(val, "%d", tmp); bb_shift = tmp; end
                    else if (key == "n0ref") r = $sscanf(val, "%d", n0ref);
                end
            end
            $fclose(fa);
        end
        fd = $fopen({vdir, "/bb.hex"}, "r");
        if (fd == 0) begin $display("FATAL: cannot open %0s/bb.hex", vdir); $finish; end
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin bb[nin] = hv; nin = nin + 1; end end
        $fclose(fd);
        f_met  = $fopen({odir, "/met_log.txt"}, "w");
        f_ev   = $fopen({odir, "/ev_log.txt"}, "w");
        f_cart = $fopen({odir, "/cart_log.txt"}, "w");
        f_rot  = $fopen({odir, "/rot_log.txt"}, "w");
        f_ph   = $fopen({odir, "/ph_log.txt"}, "w");
        $display("tb_sync_rot: %0d baseband samples, sp %0d, thr %0d, rmin %0d, nb_off %0d", nin, sp, thr, rmin, nb_off);
    end

    // ---------------- DUT ----------------
    reg  [31:0] s_d = 0; reg s_v = 0; wire s_r;
    wire [31:0] cfo_d;  wire cfo_v, cfo_r;
    wire [31:0] phi_d;  wire phi_v, phi_r;
    wire [31:0] cart_d; wire cart_l, cart_v, cart_r;
    wire [15:0] ph_d;   wire ph_v, ph_r;
    wire [31:0] rot_d;  wire rot_l, rot_v;
    wire [15:0] frame_cnt, cfo_phase;
    ofdm_sync_sc u_sync (.aclk(clk), .aresetn(rstn),
        .s_axis_tdata(s_d), .s_axis_tvalid(s_v), .s_axis_tready(s_r),
        .enable(1'b1), .thr(thr), .rmin(rmin), .toffs(toffs), .bb_shift(bb_shift), .nb_off(nb_off), .ltf_rep(4'd0),
        .m_axis_cfo_tdata(cfo_d), .m_axis_cfo_tvalid(cfo_v), .m_axis_cfo_tready(cfo_r),
        .s_axis_phi_tdata(phi_d), .s_axis_phi_tvalid(phi_v), .s_axis_phi_tready(phi_r),
        .m_axis_cart_tdata(cart_d), .m_axis_cart_tlast(cart_l), .m_axis_cart_tvalid(cart_v), .m_axis_cart_tready(cart_r),
        .m_axis_phase_tdata(ph_d), .m_axis_phase_tvalid(ph_v), .m_axis_phase_tready(ph_r),
        .frame_cnt(frame_cnt), .cfo_phase(cfo_phase));
    cfo_atan cfo_atan (.aclk(clk),
        .s_axis_cartesian_tvalid(cfo_v), .s_axis_cartesian_tready(cfo_r), .s_axis_cartesian_tdata(cfo_d),
        .m_axis_dout_tvalid(phi_v), .m_axis_dout_tready(phi_r), .m_axis_dout_tdata(phi_d));
    cfo_rot cfo_rot (.aclk(clk),
        .s_axis_phase_tvalid(ph_v), .s_axis_phase_tready(ph_r), .s_axis_phase_tdata(ph_d),
        .s_axis_cartesian_tvalid(cart_v), .s_axis_cartesian_tready(cart_r), .s_axis_cartesian_tlast(cart_l),
        .s_axis_cartesian_tdata(cart_d),
        .m_axis_dout_tvalid(rot_v), .m_axis_dout_tready(1'b1), .m_axis_dout_tlast(rot_l), .m_axis_dout_tdata(rot_d));

    // FPGA power-up state of the RTL regs that drive IP handshake ports (as tb_chain.v; RTL unchanged)
    initial begin
        u_sync.m_axis_cfo_tvalid   = 1'b0;
        u_sync.s_axis_phi_tready   = 1'b0;
        u_sync.m_axis_cart_tvalid  = 1'b0;
        u_sync.m_axis_cart_tlast   = 1'b0;
        u_sync.m_axis_phase_tvalid = 1'b0;
    end

    // ---------------- views for the waveform (integers, analog-friendly) ----------------
    wire signed [15:0] bb_re = s_d[15:0], bb_im = s_d[31:16];
    reg  signed [15:0] bb_re_h = 0, bb_im_h = 0;
    wire [48:0] pabs = u_sync.pabs, qabs = u_sync.qabs;
    wire signed [47:0] R = u_sync.R;
    reg  [31:0] metric_x256 = 0;          // 2|P|/R * 256 (compare with thr)
    reg  [31:0] qp_x256 = 0;              // |P32|/|P| * 256 (nb test: < 160 = 0.625)
    reg  [47:0] R_h = 0, pabs_h = 0;      // held at the metric strobe
    reg         r_ge_rmin = 0, m_ge_thr = 0, nb_pass = 0, above_h = 0;
    wire        plateau = (u_sync.dst == 4'd2);
    reg         trig = 0;                 // one-clock strobe: plateau ended, n0 computed (end of D_PLAT)
    wire signed [15:0] cart_re = cart_d[15:0], cart_im = cart_d[31:16], rphase = ph_d;
    wire signed [15:0] rot_re = rot_d[15:0], rot_im = rot_d[31:16];
    wire signed [15:0] atan_phase = phi_d[31:16], atan_mag = phi_d[15:0];
    reg  signed [15:0] cart_re_h = 0, cart_im_h = 0, rot_re_h = 0, rot_im_h = 0, rphase_h = 0;
    integer n_in = 0, n_met = 0, n_cart = 0, n_rot = 0, n_ev = 0;
    reg [63:0] t_smp [0:65535];
    // markers (ns) for the .wcfg
    reg [63:0] mk_d1 = 0, mk_d2 = 0, mk_n0 = 0, mk_trig = 0, mk_n0ref = 0, mk_cfo = 0, mk_out = 0;

    // ---------------- stimulus ----------------
    integer si;
    initial begin
        repeat (32) @(posedge clk); rstn = 1;
        repeat (64) @(posedge clk);
        for (si = 0; si < nin; si = si + 1) begin
            @(posedge clk); s_d <= bb[si]; s_v <= 1;
            @(posedge clk); while (!s_r) @(posedge clk);
            s_v <= 0;
            repeat (sp - 2) @(posedge clk);
        end
        repeat (60000) @(posedge clk);           // let the last frame leave the rotator
        f_sum = $fopen({odir, "/summary.txt"}, "w");
        $fwrite(f_sum, "samples %0d frames %0d cart %0d rot %0d thr %0d rmin %0d nb_off %0d\n",
                n_in, n_ev, n_cart, n_rot, thr, rmin, nb_off);
        $fclose(f_sum);
        $display("RESULT tb_sync_rot: %0d samples, %0d frame(s) detected, %0d rotated samples", n_in, n_ev, n_rot);
        $fclose(f_met); $fclose(f_ev); $fclose(f_cart); $fclose(f_rot); $fclose(f_ph);
        $finish;
    end

    // ---------------- monitors ----------------
    reg [3:0] dst_q = 0;
    always @(posedge clk) if (rstn) begin
        dst_q <= u_sync.dst;
        trig  <= (dst_q == 4'd2) && (u_sync.dst == 4'd3);
        if (trig) begin
            mk_trig = $time; mk_d1 = t_smp[u_sync.d1 + 127]; mk_d2 = t_smp[u_sync.d2 + 127];
            if (u_sync.n0 + 0 < n_in) mk_n0 = t_smp[u_sync.n0];
        end
        if (s_v && s_r) begin
            t_smp[n_in] = $time;
            if (n_in == n0ref) mk_n0ref = $time;
            bb_re_h <= bb_re; bb_im_h <= bb_im;
            n_in = n_in + 1;
        end
        if (u_sync.met_valid) begin
            $fwrite(f_met, "%0d %0d %0d %0d %0d %0d\n", u_sync.met_d, pabs, R, qabs, u_sync.above, u_sync.nb_ok);
            R_h <= R; pabs_h <= pabs;
            metric_x256 <= (R > 0) ? (pabs * 512) / R : 0;
            qp_x256     <= (pabs > 0) ? (qabs * 256) / pabs : 0;
            r_ge_rmin   <= (R >= $signed({16'd0, rmin}));
            m_ge_thr    <= ({pabs, 9'd0} >= R * thr);
            nb_pass     <= u_sync.nb_ok;
            above_h     <= u_sync.above;
            n_met = n_met + 1;
        end
        if (phi_v && phi_r) begin
            $fwrite(f_ev, "%0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d\n", n_ev, u_sync.d1, u_sync.d2, u_sync.n0,
                    atan_phase, u_sync.Pbr, u_sync.Pbi, $signed(cfo_d[15:0]), $signed(cfo_d[31:16]), atan_mag, cyc);
            if (n_ev == 0) mk_cfo = $time;
            n_ev = n_ev + 1;
        end
        if (cart_v && cart_r) begin
            $fwrite(f_cart, "%0d %0d %0d\n", cart_re, cart_im, cart_l);
            cart_re_h <= cart_re; cart_im_h <= cart_im;
            if (n_cart == 0) mk_out = $time;
            n_cart = n_cart + 1;
        end
        if (ph_v && ph_r) begin
            $fwrite(f_ph, "%0d\n", rphase);
            rphase_h <= rphase;
        end
        if (rot_v) begin
            $fwrite(f_rot, "%0d %0d %0d\n", rot_re, rot_im, rot_l);
            rot_re_h <= rot_re; rot_im_h <= rot_im;
            n_rot = n_rot + 1;
        end
    end
endmodule

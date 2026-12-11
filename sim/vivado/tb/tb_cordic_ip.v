// ============================================================================
// tb_cordic_ip : the two CORDIC cores of the receiver, REAL Xilinx IP (xsim2 part B)
//   cfo_atan : Translate, Word_Serial, SignedFraction 16 bit (fix16_14 in), Scaled_Radians
//              (fix16_13 phase out, 2^13 = pi), No_Scale_Compensation  -> {phase, magnitude}
//   cfo_rot  : Rotate, Word_Serial, Embedded_Multiplier compensation, phase fix16_13
//   IP configuration: created by run_xsim2.tcl from tcl/ofdm33_rx_bd.tcl (ip_from_bd.tcl).
//
//  tb_args.txt: "vec <dir>", "out <dir>", "mode atan|rot", "gap <idle clocks between inputs>"
//    mode atan : vec/atan_in.hex  = {y[15:0], x[15:0]} per line -> out/atan_log.txt
//                <index> <clk in> <clk out> <x> <y> <magnitude out> <phase out>
//    mode rot  : vec/rot_in.hex   = {im, re} and vec/rot_ph.hex = phase (fix16_13) per line
//                -> out/rot_log.txt  <index> <clk in> <clk out> <re in> <im in> <phase> <re out> <im out>
// ============================================================================
`timescale 1ns/1ps
module tb_cordic_ip;
    reg clk = 0;
    always #5 clk = ~clk;                       // 100 MHz
    reg [63:0] cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    integer nin = 0, fd, fp, r, fa, gap = 4, is_rot = 0;
    reg [31:0] hv, hp;
    reg [31:0] vin [0:65535];
    reg [15:0] pin [0:65535];
    reg [8*16-1:0] key; reg [1023:0] val, vdir, odir;
    integer f_log, f_sum;
    initial begin
        vdir = "."; odir = ".";
        fa = $fopen("tb_args.txt", "r");
        if (fa != 0) begin
            while (!$feof(fa)) begin
                r = $fscanf(fa, "%s %s\n", key, val);
                if (r == 2) begin
                    if (key == "vec") vdir = val;
                    else if (key == "out") odir = val;
                    else if (key == "mode") is_rot = (val == "rot");
                    else if (key == "gap") r = $sscanf(val, "%d", gap);
                end
            end
            $fclose(fa);
        end
        fd = $fopen(is_rot ? {vdir, "/rot_in.hex"} : {vdir, "/atan_in.hex"}, "r");
        if (fd == 0) begin $display("FATAL: cannot open input vectors in %0s", vdir); $finish; end
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin vin[nin] = hv; nin = nin + 1; end end
        $fclose(fd);
        if (is_rot) begin
            fp = $fopen({vdir, "/rot_ph.hex"}, "r"); r = 0;
            while (!$feof(fp)) begin if ($fscanf(fp, "%h\n", hp) == 1) begin pin[r] = hp[15:0]; r = r + 1; end end
            $fclose(fp);
        end
        f_log = $fopen(is_rot ? {odir, "/rot_log.txt"} : {odir, "/atan_log.txt"}, "w");
        $display("tb_cordic_ip: mode %0s, %0d inputs", is_rot ? "rot" : "atan", nin);
    end

    // ---------------- DUT ----------------
    reg  [31:0] at_d = 0; reg at_v = 0; wire at_r; wire [31:0] at_o; wire at_ov;
    cfo_atan cfo_atan (.aclk(clk),
        .s_axis_cartesian_tvalid(at_v), .s_axis_cartesian_tready(at_r), .s_axis_cartesian_tdata(at_d),
        .m_axis_dout_tvalid(at_ov), .m_axis_dout_tready(1'b1), .m_axis_dout_tdata(at_o));
    reg  [31:0] ro_d = 0; reg [15:0] ro_p = 0; reg ro_cv = 0, ro_pv = 0; reg got_c = 0, got_p = 0; wire ro_cr, ro_pr; wire [31:0] ro_o; wire ro_ov, ro_ol;
    cfo_rot cfo_rot (.aclk(clk),
        .s_axis_phase_tvalid(ro_pv), .s_axis_phase_tready(ro_pr), .s_axis_phase_tdata(ro_p),
        .s_axis_cartesian_tvalid(ro_cv), .s_axis_cartesian_tready(ro_cr), .s_axis_cartesian_tlast(1'b0),
        .s_axis_cartesian_tdata(ro_d),
        .m_axis_dout_tvalid(ro_ov), .m_axis_dout_tready(1'b1), .m_axis_dout_tlast(ro_ol), .m_axis_dout_tdata(ro_o));

    // ---------------- signed views (waveform) ----------------
    wire signed [15:0] at_x = at_d[15:0], at_y = at_d[31:16];
    wire signed [15:0] at_mag = at_o[15:0], at_phase = at_o[31:16];
    wire signed [15:0] rot_in_re = ro_d[15:0], rot_in_im = ro_d[31:16], rot_phase = ro_p;
    wire signed [15:0] rot_out_re = ro_o[15:0], rot_out_im = ro_o[31:16];
    reg  signed [15:0] at_phase_h = 0, at_mag_h = 0, rot_out_re_h = 0, rot_out_im_h = 0;
    reg  [15:0] lat = 0;                         // clocks from input handshake to output (last item)
    integer k_in = 0, k_out = 0;
    reg [63:0] t_in [0:65535];
    reg [63:0] mk_first_in = 0, mk_first_out = 0, mk_mid = 0;

    // ---------------- stimulus: one item, wait for its result, gap clocks ----------------
    integer si; reg done = 0;
    initial begin
        repeat (40) @(posedge clk);
        for (si = 0; si < nin; si = si + 1) begin
            @(posedge clk);
            if (is_rot) begin
                ro_d <= vin[si]; ro_p <= pin[si]; ro_cv <= 1; ro_pv <= 1; got_c = 0; got_p = 0;
                @(posedge clk);
                while (!(got_c && got_p)) begin           // each channel drops its TVALID at its own handshake
                    if (ro_cv && ro_cr) begin ro_cv <= 0; got_c = 1; end
                    if (ro_pv && ro_pr) begin ro_pv <= 0; got_p = 1; end
                    if (!(got_c && got_p)) @(posedge clk);
                end
            end else begin
                at_d <= vin[si]; at_v <= 1;
                @(posedge clk);
                while (!at_r) @(posedge clk);
                at_v <= 0;
            end
            while (k_out <= si) @(posedge clk);
            repeat (gap) @(posedge clk);
        end
        repeat (50) @(posedge clk);
        f_sum = $fopen({odir, "/summary.txt"}, "w");
        $fwrite(f_sum, "mode %0s inputs %0d outputs %0d\n", is_rot ? "rot" : "atan", k_in, k_out); $fclose(f_sum);
        $display("RESULT tb_cordic_ip: mode %0s, %0d in, %0d out", is_rot ? "rot" : "atan", k_in, k_out);
        $fclose(f_log);
        $finish;
    end

    always @(posedge clk) begin
        if ((at_v && at_r) || (ro_cv && ro_cr)) begin            // cartesian handshake = item accepted
            t_in[k_in] = cyc;
            if (k_in == 0) mk_first_in = $time;
            if (k_in == nin / 2) mk_mid = $time;
            k_in = k_in + 1;
        end
        if (!is_rot && at_ov) begin
            lat <= cyc - t_in[k_out];
            $fwrite(f_log, "%0d %0d %0d %0d %0d %0d %0d\n", k_out, t_in[k_out], cyc,
                    $signed(vin[k_out][15:0]), $signed(vin[k_out][31:16]), at_mag, at_phase);
            at_phase_h <= at_phase; at_mag_h <= at_mag;
            if (k_out == 0) mk_first_out = $time;
            k_out = k_out + 1;
        end
        if (is_rot && ro_ov) begin
            lat <= cyc - t_in[k_out];
            $fwrite(f_log, "%0d %0d %0d %0d %0d %0d %0d %0d\n", k_out, t_in[k_out], cyc,
                    $signed(vin[k_out][15:0]), $signed(vin[k_out][31:16]), $signed(pin[k_out]), rot_out_re, rot_out_im);
            rot_out_re_h <= rot_out_re; rot_out_im_h <= rot_out_im;
            if (k_out == 0) mk_first_out = $time;
            k_out = k_out + 1;
        end
    end
endmodule

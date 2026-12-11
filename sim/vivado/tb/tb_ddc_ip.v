// ============================================================================
// tb_ddc_ip : DDC of the receiver with the REAL Xilinx IP (xsim2 part A)
//   x16 (i2s_ch_sel output, gain 0 = ADC[23:8]) -> mix (cmpy) x dds_lo (-33 kHz)
//   -> fir_dec (/12, 2 paths I/Q) -> bb_split (M00 -> tb, M01 -> tready 1)
//   IP configuration: created by run_xsim2.tcl from tcl/ofdm33_rx_bd.tcl (ip_from_bd.tcl).
//
//  tb_args.txt (run directory): "vec <dir with x16.hex>", "out <dir>", "sp <clocks per input>",
//                                "lead <index of the first signal sample>" (markers)
//  Outputs (out dir):
//    in_log.txt   : <input index> <clock of acceptance by cmpy port A> <x16>
//    mix_log.txt  : <mix index> <clock> <re> <im>          (cmpy output accepted by the FIR)
//    lo_log.txt   : <lo index> <clock> <cos> <sin>          (DDS words consumed by cmpy)
//    bb_log.txt   : <output index> <clock> <re> <im>        (bb_split M00)
//    summary.txt
// ============================================================================
`timescale 1ns/1ps
module tb_ddc_ip;
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;                       // 100 MHz
    reg [63:0] cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    integer sp = 16, nin = 0, fd, r, fa, lead = 0;
    reg [31:0] hv;
    reg [15:0] xin [0:65535];
    reg [8*16-1:0] key; reg [1023:0] val, vdir, odir;
    integer f_in, f_mix, f_lo, f_bb, f_sum;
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
                    else if (key == "lead") r = $sscanf(val, "%d", lead);
                end
            end
            $fclose(fa);
        end
        fd = $fopen({vdir, "/x16.hex"}, "r");
        if (fd == 0) begin $display("FATAL: cannot open %0s/x16.hex", vdir); $finish; end
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin xin[nin] = hv[15:0]; nin = nin + 1; end end
        $fclose(fd);
        f_in  = $fopen({odir, "/in_log.txt"}, "w");
        f_mix = $fopen({odir, "/mix_log.txt"}, "w");
        f_lo  = $fopen({odir, "/lo_log.txt"}, "w");
        f_bb  = $fopen({odir, "/bb_log.txt"}, "w");
        $display("tb_ddc_ip: %0d input samples, SAMPLE_PERIOD %0d clocks", nin, sp);
    end

    // ---------------- DUT: DDS x cmpy -> FIR /12 -> broadcaster ----------------
    reg  [31:0] a_tdata = 0; reg a_tvalid = 0; wire a_tready;
    wire [31:0] lo_tdata;  wire lo_tvalid, lo_tready;
    wire [31:0] mix_tdata; wire mix_tvalid, mix_tready;
    wire [31:0] fir_tdata; wire fir_tvalid, fir_tready;
    wire [1:0]  spl_tvalid; wire [63:0] spl_tdata;

    dds_lo dds_lo (.aclk(clk), .m_axis_data_tvalid(lo_tvalid), .m_axis_data_tready(lo_tready),
        .m_axis_data_tdata(lo_tdata));
    mix mix (.aclk(clk),
        .s_axis_a_tvalid(a_tvalid), .s_axis_a_tready(a_tready), .s_axis_a_tdata(a_tdata),
        .s_axis_b_tvalid(lo_tvalid), .s_axis_b_tready(lo_tready), .s_axis_b_tdata(lo_tdata),
        .m_axis_dout_tvalid(mix_tvalid), .m_axis_dout_tready(mix_tready), .m_axis_dout_tdata(mix_tdata));
    fir_dec fir_dec (.aresetn(rstn), .aclk(clk),
        .s_axis_data_tvalid(mix_tvalid), .s_axis_data_tready(mix_tready), .s_axis_data_tdata(mix_tdata),
        .m_axis_data_tvalid(fir_tvalid), .m_axis_data_tready(fir_tready), .m_axis_data_tdata(fir_tdata));
    bb_split bb_split (.aclk(clk), .aresetn(rstn),
        .s_axis_tvalid(fir_tvalid), .s_axis_tready(fir_tready), .s_axis_tdata(fir_tdata),
        .m_axis_tvalid(spl_tvalid), .m_axis_tready(2'b11), .m_axis_tdata(spl_tdata));

    // ---------------- signed views for the waveform (analog) ----------------
    reg  signed [15:0] x_in = 0;                                    // last sample sent
    wire signed [15:0] lo_cos = lo_tdata[15:0],  lo_sin = lo_tdata[31:16];
    wire signed [15:0] mix_re = mix_tdata[15:0], mix_im = mix_tdata[31:16];
    wire signed [15:0] fir_re = fir_tdata[15:0], fir_im = fir_tdata[31:16];
    wire signed [15:0] bb_re  = spl_tdata[15:0], bb_im  = spl_tdata[31:16];
    wire               bb_tvalid = spl_tvalid[0];
    reg  signed [15:0] bb_re_h = 0, bb_im_h = 0;                    // held output (sample & hold)
    integer n_in = 0, n_mix = 0, n_lo = 0, n_bb = 0;                // counters (shown in the wave)
    // markers (ns), read by run_xsim2.tcl after the run -> wave markers in the .wcfg
    reg [63:0] mk_lead = 0;       // input sample 'lead' accepted (start of the signal)
    reg [63:0] mk_bb0 = 0;        // first FIR output
    reg [63:0] mk_bb_lead = 0;    // first FIR output whose input 12m+11 >= lead
    reg [63:0] mk_settle = 0;     // first output with the 72-tap window fully inside the signal (12m+11-71 >= lead)

    // ---------------- stimulus ----------------
    integer si;
    reg done = 0;
    initial begin
        repeat (32) @(posedge clk); rstn = 1;
        repeat (64) @(posedge clk);
        for (si = 0; si < nin; si = si + 1) begin
            @(posedge clk); a_tdata <= {16'h0000, xin[si]}; a_tvalid <= 1; x_in <= xin[si];
            @(posedge clk); while (!a_tready) @(posedge clk);        // accepted at this edge
            a_tvalid <= 0;
            repeat (sp - 2) @(posedge clk);
        end
        repeat (400) @(posedge clk);
        done = 1;
        f_sum = $fopen({odir, "/summary.txt"}, "w");
        $fwrite(f_sum, "inputs %0d mix %0d lo %0d bb %0d sp %0d\n", n_in, n_mix, n_lo, n_bb, sp);
        $fclose(f_sum);
        $display("RESULT tb_ddc_ip: inputs %0d, mix %0d, bb outputs %0d", n_in, n_mix, n_bb);
        $fclose(f_in); $fclose(f_mix); $fclose(f_lo); $fclose(f_bb);
        $finish;
    end

    // ---------------- monitors ----------------
    always @(posedge clk) if (rstn) begin
        if (a_tvalid && a_tready) begin
            $fwrite(f_in, "%0d %0d %0d\n", n_in, cyc, $signed(a_tdata[15:0]));
            if (n_in == lead) mk_lead = $time;
            n_in = n_in + 1;
        end
        if (lo_tvalid && lo_tready) begin $fwrite(f_lo, "%0d %0d %0d %0d\n", n_lo, cyc, lo_cos, lo_sin); n_lo = n_lo + 1; end
        if (mix_tvalid && mix_tready) begin $fwrite(f_mix, "%0d %0d %0d %0d\n", n_mix, cyc, mix_re, mix_im); n_mix = n_mix + 1; end
        if (bb_tvalid) begin
            $fwrite(f_bb, "%0d %0d %0d %0d\n", n_bb, cyc, bb_re, bb_im);
            if (n_bb == 0) mk_bb0 = $time;
            if (mk_bb_lead == 0 && 12 * n_bb + 11 >= lead) mk_bb_lead = $time;
            if (mk_settle == 0 && 12 * n_bb + 11 - 71 >= lead) mk_settle = $time;
            bb_re_h <= bb_re; bb_im_h <= bb_im; n_bb = n_bb + 1;
        end
    end
endmodule

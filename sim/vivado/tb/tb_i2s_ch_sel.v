// ============================================================================
// tb_i2s_ch_sel : XSim unit test of rtl/i2s_ch_sel.v
//  Stimulus : two-channel 24-bit sine in I2S Receiver AXIS format
//             (tdata[27:4] = sample, TID = channel, L then R every SAMPLE_PERIOD)
//             L: 1.5 kHz, 0.70 FS  /  R: 2.2 kHz, 0.20 FS   (fs = 96 kHz)
//  Phases   : gain_shift 0..6 with ch_sel = L (saturation from gain 1 on L),
//             ch_sel switched to R (gain 0..6, saturation from gain 3),
//             a TREADY-low window to check drop_cnt.
//  Checks   : every output sample vs a reference  clamp(floor(s * 2^g / 256))
// ============================================================================
`timescale 1ns/1ps
module tb_i2s_ch_sel;
    parameter integer SAMPLE_PERIOD = 40;       // clocks between audio frames (HW: 1042)
    parameter integer NPG = 160;                // audio frames per gain step
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;

    reg  [31:0] s_d = 0; reg [2:0] s_id = 0; reg s_v = 0; wire s_r;
    wire [31:0] m_d; wire m_v; reg m_r = 1;
    reg  [3:0] gain = 0; reg ch = 0; wire [15:0] drop;
    i2s_ch_sel u_dut (.aclk(clk), .aresetn(rstn),
        .s_axis_tdata(s_d), .s_axis_tid(s_id), .s_axis_tvalid(s_v), .s_axis_tready(s_r),
        .m_axis_tdata(m_d), .m_axis_tvalid(m_v), .m_axis_tready(m_r),
        .gain_shift(gain), .ch_sel(ch), .drop_cnt(drop));

    // waveform helpers (analog)
    reg signed [23:0] smp_L = 0, smp_R = 0;
    wire signed [15:0] out_re = m_d[15:0];
    reg signed [15:0] exp_out = 0;
    reg sat_flag = 0;

    function signed [15:0] ref_out(input signed [23:0] s, input [3:0] g);
        reg signed [47:0] t;
        begin
            t = s;  t = t * (48'sd1 <<< g);           // exact product
            t = t >>> 8;                              // floor division by 256
            ref_out = (t > 32767) ? 16'sh7FFF : (t < -32768) ? -16'sh8000 : t[15:0];
        end
    endfunction

    integer n = 0, nerr = 0, nout = 0, nsat = 0, expected_drops = 0;
    real ph;
    reg  [3:0] g_at_send; reg ch_at_send; reg signed [23:0] sel_smp;
    reg  pending = 0, skip_chk = 0;

    task send_frame; begin
        ph = 2.0 * 3.14159265358979 * n / 96000.0;
        smp_L = $rtoi(0.70 * 8388607.0 * $sin(1500.0 * ph));
        smp_R = $rtoi(0.20 * 8388607.0 * $sin(2200.0 * ph + 0.3));
        @(posedge clk); s_d <= {4'hA, smp_L, 4'h5}; s_id <= 3'd0; s_v <= 1;   // junk in [31:28],[3:0]
        @(posedge clk); s_d <= {4'h3, smp_R, 4'hC}; s_id <= 3'd1; s_v <= 1;
        @(posedge clk); s_v <= 0;
        sel_smp = ch ? smp_R : smp_L; g_at_send = gain; ch_at_send = ch;
        exp_out = ref_out(sel_smp, gain);
        sat_flag = (exp_out == 16'sh7FFF) || (exp_out == -16'sh8000);
        pending = 1;
        repeat (SAMPLE_PERIOD - 3) @(posedge clk);
        n = n + 1;
    end endtask

    // checker: exactly one output per frame (the selected channel)
    always @(posedge clk) if (rstn && m_v && m_r) begin
        nout = nout + 1;
        if (skip_chk) ;                                // held sample of the stall window
        else if (!pending) begin nerr = nerr + 1; $display("ERROR unexpected output at t=%0t", $time); end
        else if ($signed(m_d[15:0]) !== exp_out || m_d[31:16] !== 16'h0) begin
            nerr = nerr + 1;
            if (nerr <= 10) $display("ERROR n=%0d ch=%0d g=%0d in=%0d out=%0d exp=%0d", n, ch_at_send, g_at_send,
                                     sel_smp, $signed(m_d[15:0]), exp_out);
        end
        if (sat_flag) nsat = nsat + 1;
        pending = 0;
    end

    integer g, j;
    initial begin
        $dumpfile("tb_i2s_ch_sel_sat.vcd");
        $dumpvars(1, tb_i2s_ch_sel); $dumpvars(1, tb_i2s_ch_sel.u_dut);
        $dumpoff;
        repeat (10) @(posedge clk); rstn <= 1; repeat (5) @(posedge clk);
        // ---- left channel, gain sweep ----
        ch = 0;
        for (g = 0; g <= 6; g = g + 1) begin
            gain = g;
            if (g == 2) $dumpon;                       // VCD: gain 2 (L saturating)
            for (j = 0; j < NPG; j = j + 1) send_frame;
            if (g == 2) $dumpoff;
            $display("t=%0t  ch=L gain=%0d done (outputs %0d, saturated %0d, errors %0d)", $time, g, nout, nsat, nerr);
        end
        // ---- right channel, gain sweep ----
        ch = 1;
        for (g = 0; g <= 6; g = g + 1) begin
            gain = g;
            for (j = 0; j < NPG; j = j + 1) send_frame;
            $display("t=%0t  ch=R gain=%0d done (outputs %0d, saturated %0d, errors %0d)", $time, g, nout, nsat, nerr);
        end
        // ---- back-pressure: TREADY low over 5 frames -> 4 drops ----
        ch = 0; gain = 0;
        for (j = 0; j < 4; j = j + 1) send_frame;
        skip_chk = 1; m_r = 0;
        for (j = 0; j < 5; j = j + 1) send_frame;
        @(posedge clk); m_r = 1; repeat (3) @(posedge clk); skip_chk = 0; pending = 0;
        expected_drops = 4;                            // 1st held in the register, next 4 dropped
        for (j = 0; j < 4; j = j + 1) send_frame;
        repeat (20) @(posedge clk);
        $display("------------------------------------------------------------");
        $display("frames %0d, outputs %0d, saturated outputs %0d, drop_cnt %0d (exp %0d), tready=%b", n, nout, nsat,
                 drop, expected_drops, s_r);
        if (drop != expected_drops) begin nerr = nerr + 1; $display("ERROR drop_cnt"); end
        if (nsat == 0) begin nerr = nerr + 1; $display("ERROR saturation never exercised"); end
        if (s_r !== 1'b1) nerr = nerr + 1;
        if (nerr == 0) $display("RESULT tb_i2s_ch_sel: PASS");
        else           $display("RESULT tb_i2s_ch_sel: FAIL (%0d errors)", nerr);
        $finish;
    end
endmodule

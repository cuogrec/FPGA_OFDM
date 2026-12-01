// ============================================================================
// tb_eq_ctrl : XSim unit test of rtl/ofdm_eq_ctrl.v
//  Stimulus : FFT output vectors (128 bins/symbol, natural order, xk_index in TUSER)
//             from the Python model (sync -> CORDIC rotate -> FFT), 2 frames x 17 symbols
//  Checks   : H[0..63] and shift sh after every LTF; every A (Y>>sh, tuser, tlast)
//             and B (conj(H)>>sh) operand vs py/ref_model.py eq_model (bit-exact)
//  Handshake: random gaps on the input TVALID, independent random TREADY on A / B
// ============================================================================
`timescale 1ns/1ps
module tb_eq_ctrl;
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;

    reg [1023:0] vdir;
    reg [56:0] fin  [0:16383]; integer nin;
    reg [72:0] eab  [0:8191];  integer nab;
    reg [47:0] eH   [0:1023];  integer nH;
    integer esh [0:15]; integer nsh;
    integer fd, r; reg [79:0] hv;
    initial begin
        if (!$value$plusargs("vec=%s", vdir)) vdir = "vec";
        fd = $fopen({vdir, "/fft_in.hex"}, "r"); nin = 0;
        if (fd == 0) begin $display("FATAL: cannot open fft_in.hex"); $finish; end
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin fin[nin] = hv[56:0]; nin = nin + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/eq_ab.hex"}, "r"); nab = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin eab[nab] = hv[72:0]; nab = nab + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/eq_H.hex"}, "r"); nH = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%h\n", hv); if (r == 1) begin eH[nH] = hv[47:0]; nH = nH + 1; end end
        $fclose(fd);
        fd = $fopen({vdir, "/eq_sh.txt"}, "r"); nsh = 0;
        while (!$feof(fd)) begin r = $fscanf(fd, "%d", esh[nsh]); if (r == 1) nsh = nsh + 1; else r = $fgetc(fd); end
        $fclose(fd);
        $display("tb_eq_ctrl: %0d FFT bins (%0d symbols), %0d expected A/B, %0d LTF", nin, nin / 128, nab, nsh);
    end

    // ---------------- DUT ----------------
    reg  [47:0] s_d = 0; reg [7:0] s_u = 0; reg s_l = 0, s_v = 0; wire s_r;
    wire [31:0] a_d, b_d; wire [7:0] a_u; wire a_l, a_v, b_v; reg a_r = 0, b_r = 0; wire [4:0] shv;
    ofdm_eq_ctrl u_eq (.aclk(clk), .aresetn(rstn), .ltf_rep(4'd0),
        .s_axis_tdata(s_d), .s_axis_tuser(s_u), .s_axis_tlast(s_l), .s_axis_tvalid(s_v), .s_axis_tready(s_r),
        .m_axis_a_tdata(a_d), .m_axis_a_tuser(a_u), .m_axis_a_tlast(a_l), .m_axis_a_tvalid(a_v), .m_axis_a_tready(a_r),
        .m_axis_b_tdata(b_d), .m_axis_b_tvalid(b_v), .m_axis_b_tready(b_r), .dbg_shift(shv));

    // waveform helpers
    wire signed [23:0] y_re = s_d[23:0], y_im = s_d[47:24];
    wire signed [15:0] a_re = a_d[15:0], a_im = a_d[31:16], b_re = b_d[15:0], b_im = b_d[31:16];
    integer sym = 0;                          // symbol index being fed
    wire is_ltf_sym = (sym % 17) == 0;

    // ---------------- source ----------------
    integer seed = 11, k = 0;
    initial begin
        repeat (10) @(posedge clk); rstn <= 1;
        repeat (5) @(posedge clk);
        for (k = 0; k < nin; k = k + 1) begin
            while (($random(seed) & 7) == 0) @(posedge clk);        // random idle cycles
            s_d <= fin[k][47:0]; s_u <= fin[k][55:48]; s_l <= fin[k][56]; s_v <= 1;
            @(posedge clk); while (!s_r) @(posedge clk);
            s_v <= 0;
            if (fin[k][56]) begin
                if (is_ltf_sym) check_ltf(sym / 17);
                sym = sym + 1;
            end
        end
        repeat (200) @(posedge clk);
        finish_test;
    end

    // ---------------- sinks ----------------
    always @(posedge clk) begin a_r <= ($random(seed) % 3) != 0; b_r <= ($random(seed) % 3) != 0; end
    integer na = 0, nb = 0, amis = 0, bmis = 0, nerr = 0;
    always @(posedge clk) if (rstn) begin
        if (a_v && a_r) begin
            if (na >= nab || {a_l, a_u, a_d} !== {eab[na][72], eab[na][71:64], eab[na][31:0]}) begin
                amis = amis + 1;
                if (amis <= 10) $display("ERROR A[%0d] = %h u=%h l=%b exp %h u=%h l=%b", na, a_d, a_u, a_l,
                                         eab[na][31:0], eab[na][71:64], eab[na][72]);
            end
            na = na + 1;
        end
        if (b_v && b_r) begin
            if (nb >= nab || b_d !== eab[nb][63:32]) begin
                bmis = bmis + 1;
                if (bmis <= 10) $display("ERROR B[%0d] = %h exp %h", nb, b_d, eab[nb][63:32]);
            end
            nb = nb + 1;
        end
    end

    integer hmis = 0, i;
    task check_ltf(input integer f); begin
        @(posedge clk); #1;                  // H and sh registered on the LTF TLAST
        for (i = 0; i < 64; i = i + 1)
            if (u_eq.H[i] !== eH[f * 64 + i]) begin
                hmis = hmis + 1;
                if (hmis <= 10) $display("ERROR frame %0d H[%0d] = %h exp %h", f, i, u_eq.H[i], eH[f * 64 + i]);
            end
        if (u_eq.sh !== esh[f] || shv !== esh[f]) begin
            nerr = nerr + 1; $display("ERROR frame %0d sh = %0d dbg_shift = %0d exp %0d", f, u_eq.sh, shv, esh[f]);
        end
        $display("t=%0t LTF of frame %0d: H checked (64 bins), sh = %0d (exp %0d), H[0]=(%0d,%0d) H[63]=(%0d,%0d)", $time, f,
                 u_eq.sh, esh[f], $signed(u_eq.H[0][23:0]), $signed(u_eq.H[0][47:24]),
                 $signed(u_eq.H[63][23:0]), $signed(u_eq.H[63][47:24]));
    end endtask

    // VCD: LTF + first data symbol of frame 0
    initial begin
        $dumpfile("tb_eq_ctrl_ltf.vcd");
        $dumpvars(1, tb_eq_ctrl); $dumpvars(1, tb_eq_ctrl.u_eq);
        $dumpoff;
        wait (rstn); $dumpon;
        wait (sym == 2); $dumpoff;
    end

    task finish_test; begin
        $display("------------------------------------------------------------");
        $display("A words %0d (exp %0d) mismatches %0d", na, nab, amis);
        $display("B words %0d (exp %0d) mismatches %0d", nb, nab, bmis);
        $display("H mismatches %0d", hmis);
        if (na != nab || nb != nab) nerr = nerr + 1;
        nerr = nerr + amis + bmis + hmis;
        if (nerr == 0) $display("RESULT tb_eq_ctrl: PASS");
        else           $display("RESULT tb_eq_ctrl: FAIL (%0d errors)", nerr);
        $finish;
    end endtask
endmodule

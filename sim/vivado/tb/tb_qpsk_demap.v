// ============================================================================
// tb_qpsk_demap : XSim unit test of rtl/ofdm_qpsk_demap.v
//  Stimulus : Z = Y*conj(H) (24-bit re/im, tuser = {last_sym,0,i}, tlast at i=63)
//             = Python eq_model + cmpy model (16x16 -> 33 bit, 24 MSB, truncate)
//  Checks   : every output word + TLAST vs py/ref_model.py demap_model (bit-exact)
//             and bit errors vs the transmitted frames (sim/gen_vectors.py bits)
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
    integer fd, r; reg [63:0] hv;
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
    end

    // ---------------- DUT ----------------
    reg  [47:0] s_d = 0; reg [7:0] s_u = 0; reg s_l = 0, s_v = 0; wire s_r;
    wire [31:0] w_d; wire w_l, w_v; reg w_r = 0; wire [15:0] fcnt;
    ofdm_qpsk_demap u_dem (.aclk(clk), .aresetn(rstn),
        .s_axis_tdata(s_d), .s_axis_tuser(s_u), .s_axis_tlast(s_l), .s_axis_tvalid(s_v), .s_axis_tready(s_r),
        .m_axis_tdata(w_d), .m_axis_tlast(w_l), .m_axis_tvalid(w_v), .m_axis_tready(w_r), .frame_cnt(fcnt));

    // waveform helpers
    wire signed [23:0] z_re = s_d[23:0], z_im = s_d[47:24];
    wire signed [15:0] c_re = u_dem.Cr, c_im = u_dem.Ci;
    wire bit_i = u_dem.dre[40], bit_q = u_dem.dim[40];
    integer sym = 0;

    integer seed = 23, k = 0;
    initial begin
        repeat (10) @(posedge clk); rstn <= 1;
        repeat (5) @(posedge clk);
        for (k = 0; k < nin; k = k + 1) begin
            while (($random(seed) & 7) == 0) @(posedge clk);
            s_d <= zin[k][47:0]; s_u <= zin[k][55:48]; s_l <= zin[k][56]; s_v <= 1;
            @(posedge clk); while (!s_r) @(posedge clk);
            s_v <= 0;
            if (zin[k][56]) sym = sym + 1;
        end
        repeat (2000) @(posedge clk);
        finish_test;
    end

    always @(posedge clk) w_r <= ($random(seed) & 3) != 0;
    integer nw = 0, wmis = 0, nerr = 0, txerr = 0, txerr_fr = 0, b;
    reg [31:0] x;
    always @(posedge clk) if (rstn && w_v && w_r) begin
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
        if (nw != new_) nerr = nerr + 1;
        nerr = nerr + wmis;
        if (nerr == 0) $display("RESULT tb_qpsk_demap: PASS");
        else           $display("RESULT tb_qpsk_demap: FAIL (%0d errors)", nerr);
        $finish;
    end endtask
endmodule

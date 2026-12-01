// ============================================================================
// tb_axis_tap_pkt : XSim unit test of rtl/axis_tap_pkt.v (PKT_LEN = 4096, as in HW)
//  Stimulus : incrementing 32-bit counter, random TVALID gaps (input never stalled)
//  Phases   : 1) enable = 0 -> nothing forwarded
//             2) enable = 1 for 2.5 packets -> enable dropped in the middle of packet 3:
//                packet 3 must still complete (TLAST at 4096), then no new packet
//             3) enable = 1 again with random m_axis_tready: drop_cnt must count the
//                samples that could not be forwarded, TLAST still every 4096 outputs
//  Checks   : TLAST exactly on every 4096th output word, packets start only with
//             enable, data continuity inside a packet (when no drop), drop_cnt
// ============================================================================
`timescale 1ns/1ps
module tb_axis_tap_pkt;
    localparam integer PKT = 4096;
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;

    reg  [31:0] s_d = 0; reg s_v = 0; wire s_r;
    wire [31:0] m_d; wire m_l, m_v; reg m_r = 1; reg en = 0; wire [15:0] drop;
    axis_tap_pkt #(.PKT_LEN(PKT)) u_tap (.aclk(clk), .aresetn(rstn),
        .s_axis_tdata(s_d), .s_axis_tvalid(s_v), .s_axis_tready(s_r),
        .m_axis_tdata(m_d), .m_axis_tlast(m_l), .m_axis_tvalid(m_v), .m_axis_tready(m_r),
        .enable(en), .drop_cnt(drop));

    integer seed = 5, nin = 0, nout = 0, npkt = 0, inpkt_cnt = 0, nerr = 0, phase = 0, nout_ph1 = 0;
    reg [31:0] last_d = 0; reg have_last = 0; reg rnd_ready = 0;
    reg [15:0] pkt_word;                                  // waveform: position inside the packet
    reg [31:0] cnt = 32'h1000_0000;
    always @(posedge clk) begin                           // source: random gaps, never stalled
        if (rstn && ($random(seed) & 1)) begin s_d <= cnt; cnt <= cnt + 1; s_v <= 1; nin <= nin + 1; end
        else s_v <= 0;
        m_r <= rnd_ready ? (($random(seed) & 3) != 0) : 1'b1;
    end
    always @(posedge clk) if (rstn && m_v && m_r) begin
        nout = nout + 1;
        pkt_word = inpkt_cnt;
        if (phase == 0) begin nerr = nerr + 1; if (nerr < 10) $display("ERROR output while enable never set"); end
        if (!rnd_ready && have_last && inpkt_cnt != 0 && m_d != last_d + 1) begin
            nerr = nerr + 1; if (nerr < 10) $display("ERROR discontinuity %h -> %h", last_d, m_d);
        end
        if (m_l !== (inpkt_cnt == PKT - 1)) begin
            nerr = nerr + 1; if (nerr < 10) $display("ERROR tlast=%b at word %0d of packet %0d", m_l, inpkt_cnt, npkt);
        end
        last_d = m_d; have_last = 1;
        if (inpkt_cnt == PKT - 1) begin
            inpkt_cnt = 0; npkt = npkt + 1;
            $display("t=%0t packet %0d complete (TLAST), drop_cnt=%0d", $time, npkt, drop);
        end else inpkt_cnt = inpkt_cnt + 1;
    end

    initial begin
        $dumpfile("tb_axis_tap_pkt_tlast.vcd");
        $dumpvars(1, tb_axis_tap_pkt); $dumpvars(1, tb_axis_tap_pkt.u_tap);
        $dumpoff;
        repeat (10) @(posedge clk); rstn <= 1;
        // phase 0: enable low
        repeat (3000) @(posedge clk);
        // phase 1: 2.5 packets
        phase = 1; @(posedge clk); en <= 1;
        wait (npkt == 0 && inpkt_cnt == PKT - 40); $dumpon;        // VCD around the first TLAST
        wait (npkt == 1 && inpkt_cnt == 40); $dumpoff;
        wait (npkt == 2 && inpkt_cnt == PKT / 2); en <= 0;
        wait (npkt == 3);
        repeat (20000) @(posedge clk);
        if (inpkt_cnt != 0) begin nerr = nerr + 1; $display("ERROR new packet started with enable = 0"); end
        nout_ph1 = nout;
        if (nout_ph1 != 3 * PKT) begin nerr = nerr + 1; $display("ERROR phase 1: %0d words, exp %0d", nout_ph1, 3 * PKT); end
        if (drop != 0) begin nerr = nerr + 1; $display("ERROR drops with tready = 1"); end
        // phase 2: random back-pressure, 2 packets
        phase = 2; rnd_ready = 1; @(posedge clk); en <= 1;
        wait (npkt == 5); en <= 0;
        repeat (100) @(posedge clk);
        $display("------------------------------------------------------------");
        $display("input %0d, output %0d words, %0d packets, drop_cnt %0d", nin, nout, npkt, drop);
        if (drop == 0) begin nerr = nerr + 1; $display("ERROR drop_cnt not incremented under back-pressure"); end
        if (nerr == 0) $display("RESULT tb_axis_tap_pkt: PASS");
        else           $display("RESULT tb_axis_tap_pkt: FAIL (%0d errors)", nerr);
        $finish;
    end
endmodule

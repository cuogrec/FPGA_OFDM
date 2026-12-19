// ============================================================================
// chain_top : simulation top of the OFDM receiver DSP chain with the REAL Xilinx IP
//             (no PS / DMA / GPIO / I2S Receiver).  Connections follow
//             tcl/ofdm33_rx_bd.tcl one to one; IP configuration is created by
//             run_chain.tcl from the same file (ip_from_bd.tcl).
//
//  I2S Rx AXIS -> i2s_ch_sel -> mix (cmpy) x dds_lo (-33 kHz) -> fir_dec (/12, I/Q)
//   -> bb_split -> (M00) ofdm_sync_sc <-> cfo_atan (CORDIC translate)
//               -> (M01) axis_tap_pkt (enable 0, tready 1 = FIFO always ready)
//   ofdm_sync_sc -> cfo_rot (CORDIC rotate) -> fft128 -> ofdm_eq_ctrl
//   -> eq_mult (cmpy Y*conj(H)) -> ofdm_qpsk_demap -> m_axis (words)
//
//  The GPIO configuration bits are constants here (gpio_cfg in hardware).
// ============================================================================
`timescale 1ns/1ps
module chain_top #(
    parameter [3:0]  GAIN_SHIFT = 4'd0,     // gen_vectors.py models gain 0 (-6 dBFS ADC)
    parameter        CH_SEL     = 1'b0,     // left
    parameter        SYNC_EN    = 1'b1,
    parameter        TAP_EN     = 1'b0,
    parameter [7:0]  THR        = 8'd180,   // sw default
    parameter [7:0]  TOFFS      = 8'd0,
    parameter [2:0]  BB_SHIFT   = 3'd2,     // sw default
    parameter        NB_OFF     = 1'b0,
    parameter [3:0]  LTF_REP    = 4'd0,
    parameter [31:0] RMIN       = 32'd4000  // sw default
)(
    input  wire        aclk,
    input  wire        aresetn,
    input  wire        soft_en,       // gpio_cfg ch1 bit 7 (rev 5): 0 hard bits, 1 soft 8-bit lambda
    // from the I2S Receiver (m_axis_aud)
    input  wire [31:0] s_axis_aud_tdata,
    input  wire [2:0]  s_axis_aud_tid,
    input  wire        s_axis_aud_tvalid,
    output wire        s_axis_aud_tready,
    // demapped bit words (to fifo_bits / dma_bits)
    output wire [31:0] m_axis_bits_tdata,
    output wire        m_axis_bits_tlast,
    output wire        m_axis_bits_tvalid,
    input  wire        m_axis_bits_tready,
    // status (gpio_stat)
    output wire [15:0] sync_frames,
    output wire [15:0] cfo_phase,
    output wire [15:0] demap_frames,
    output wire [15:0] i2s_drop_cnt,
    output wire [5:0]  fft_events     // {data_out_halt, data_in_halt, status_halt, tlast_missing, tlast_unexpected, frame_started}
);
    // ---------------- i2s_ch_sel ----------------
    wire [31:0] chsel_tdata; wire chsel_tvalid, chsel_tready;
    i2s_ch_sel u_chsel (.aclk(aclk), .aresetn(aresetn),
        .s_axis_tdata(s_axis_aud_tdata), .s_axis_tid(s_axis_aud_tid), .s_axis_tvalid(s_axis_aud_tvalid),
        .s_axis_tready(s_axis_aud_tready),
        .m_axis_tdata(chsel_tdata), .m_axis_tvalid(chsel_tvalid), .m_axis_tready(chsel_tready),
        .gain_shift(GAIN_SHIFT), .ch_sel(CH_SEL), .drop_cnt(i2s_drop_cnt));

    // ---------------- DDC: DDS x cmpy ----------------
    wire [31:0] lo_tdata; wire lo_tvalid, lo_tready;
    dds_lo dds_lo (.aclk(aclk), .m_axis_data_tvalid(lo_tvalid), .m_axis_data_tready(lo_tready),
        .m_axis_data_tdata(lo_tdata));
    wire [31:0] mix_tdata; wire mix_tvalid, mix_tready;
    mix mix (.aclk(aclk),
        .s_axis_a_tvalid(chsel_tvalid), .s_axis_a_tready(chsel_tready), .s_axis_a_tdata(chsel_tdata),
        .s_axis_b_tvalid(lo_tvalid), .s_axis_b_tready(lo_tready), .s_axis_b_tdata(lo_tdata),
        .m_axis_dout_tvalid(mix_tvalid), .m_axis_dout_tready(mix_tready), .m_axis_dout_tdata(mix_tdata));

    // ---------------- FIR decimator /12, 2 paths ----------------
    wire [31:0] bb_tdata; wire bb_tvalid, bb_tready;
    fir_dec fir_dec (.aresetn(aresetn), .aclk(aclk),
        .s_axis_data_tvalid(mix_tvalid), .s_axis_data_tready(mix_tready), .s_axis_data_tdata(mix_tdata),
        .m_axis_data_tvalid(bb_tvalid), .m_axis_data_tready(bb_tready), .m_axis_data_tdata(bb_tdata));

    // ---------------- AXIS broadcaster ----------------
    wire [1:0] spl_tvalid, spl_tready; wire [63:0] spl_tdata;
    bb_split bb_split (.aclk(aclk), .aresetn(aresetn),
        .s_axis_tvalid(bb_tvalid), .s_axis_tready(bb_tready), .s_axis_tdata(bb_tdata),
        .m_axis_tvalid(spl_tvalid), .m_axis_tready(spl_tready), .m_axis_tdata(spl_tdata));

    // debug tap (as in the BD; enable = 0, downstream FIFO always ready)
    wire tap_ready;
    axis_tap_pkt u_tap (.aclk(aclk), .aresetn(aresetn),
        .s_axis_tdata(spl_tdata[63:32]), .s_axis_tvalid(spl_tvalid[1]), .s_axis_tready(spl_tready[1]),
        .m_axis_tdata(), .m_axis_tlast(), .m_axis_tvalid(), .m_axis_tready(1'b1),
        .enable(TAP_EN), .drop_cnt());

    // ---------------- sync + CORDIC translate ----------------
    wire [31:0] cfo_tdata;  wire cfo_tvalid, cfo_tready;
    wire [31:0] phi_tdata;  wire phi_tvalid, phi_tready;
    wire [31:0] cart_tdata; wire cart_tlast, cart_tvalid, cart_tready;
    wire [15:0] ph_tdata;   wire ph_tvalid, ph_tready;
    ofdm_sync_sc u_sync (.aclk(aclk), .aresetn(aresetn),
        .s_axis_tdata(spl_tdata[31:0]), .s_axis_tvalid(spl_tvalid[0]), .s_axis_tready(spl_tready[0]),
        .enable(SYNC_EN), .thr(THR), .rmin(RMIN), .toffs(TOFFS), .bb_shift(BB_SHIFT), .nb_off(NB_OFF), .ltf_rep(LTF_REP),
        .m_axis_cfo_tdata(cfo_tdata), .m_axis_cfo_tvalid(cfo_tvalid), .m_axis_cfo_tready(cfo_tready),
        .s_axis_phi_tdata(phi_tdata), .s_axis_phi_tvalid(phi_tvalid), .s_axis_phi_tready(phi_tready),
        .m_axis_cart_tdata(cart_tdata), .m_axis_cart_tlast(cart_tlast), .m_axis_cart_tvalid(cart_tvalid),
        .m_axis_cart_tready(cart_tready),
        .m_axis_phase_tdata(ph_tdata), .m_axis_phase_tvalid(ph_tvalid), .m_axis_phase_tready(ph_tready),
        .frame_cnt(sync_frames), .cfo_phase(cfo_phase));

    cfo_atan cfo_atan (.aclk(aclk),
        .s_axis_cartesian_tvalid(cfo_tvalid), .s_axis_cartesian_tready(cfo_tready), .s_axis_cartesian_tdata(cfo_tdata),
        .m_axis_dout_tvalid(phi_tvalid), .m_axis_dout_tready(phi_tready), .m_axis_dout_tdata(phi_tdata));

    // ---------------- CORDIC rotate ----------------
    wire [31:0] rot_tdata; wire rot_tlast, rot_tvalid, rot_tready;
    cfo_rot cfo_rot (.aclk(aclk),
        .s_axis_phase_tvalid(ph_tvalid), .s_axis_phase_tready(ph_tready), .s_axis_phase_tdata(ph_tdata),
        .s_axis_cartesian_tvalid(cart_tvalid), .s_axis_cartesian_tready(cart_tready),
        .s_axis_cartesian_tlast(cart_tlast), .s_axis_cartesian_tdata(cart_tdata),
        .m_axis_dout_tvalid(rot_tvalid), .m_axis_dout_tready(rot_tready), .m_axis_dout_tlast(rot_tlast),
        .m_axis_dout_tdata(rot_tdata));

    // ---------------- FFT 128 ----------------
    wire [47:0] fft_tdata; wire [7:0] fft_tuser; wire fft_tlast, fft_tvalid, fft_tready;
    fft128 fft128 (.aclk(aclk), .aresetn(aresetn),
        .s_axis_config_tdata(8'd1), .s_axis_config_tvalid(1'b1), .s_axis_config_tready(),
        .s_axis_data_tdata(rot_tdata), .s_axis_data_tvalid(rot_tvalid), .s_axis_data_tready(rot_tready),
        .s_axis_data_tlast(rot_tlast),
        .m_axis_data_tdata(fft_tdata), .m_axis_data_tuser(fft_tuser), .m_axis_data_tvalid(fft_tvalid),
        .m_axis_data_tready(fft_tready), .m_axis_data_tlast(fft_tlast),
        .event_frame_started(fft_events[0]), .event_tlast_unexpected(fft_events[1]),
        .event_tlast_missing(fft_events[2]), .event_status_channel_halt(fft_events[3]),
        .event_data_in_channel_halt(fft_events[4]), .event_data_out_channel_halt(fft_events[5]));

    // ---------------- equaliser ----------------
    wire [31:0] a_tdata, b_tdata; wire [7:0] a_tuser; wire a_tlast, a_tvalid, a_tready, b_tvalid, b_tready;
    wire [4:0] eq_shift;
    ofdm_eq_ctrl u_eq (.aclk(aclk), .aresetn(aresetn), .ltf_rep(LTF_REP),
        .s_axis_tdata(fft_tdata), .s_axis_tuser(fft_tuser), .s_axis_tlast(fft_tlast), .s_axis_tvalid(fft_tvalid),
        .s_axis_tready(fft_tready),
        .m_axis_a_tdata(a_tdata), .m_axis_a_tuser(a_tuser), .m_axis_a_tlast(a_tlast), .m_axis_a_tvalid(a_tvalid),
        .m_axis_a_tready(a_tready),
        .m_axis_b_tdata(b_tdata), .m_axis_b_tvalid(b_tvalid), .m_axis_b_tready(b_tready), .dbg_shift(eq_shift));

    wire [47:0] z_tdata; wire [7:0] z_tuser; wire z_tlast, z_tvalid, z_tready;
    eq_mult eq_mult (.aclk(aclk),
        .s_axis_a_tvalid(a_tvalid), .s_axis_a_tready(a_tready), .s_axis_a_tuser(a_tuser), .s_axis_a_tlast(a_tlast),
        .s_axis_a_tdata(a_tdata),
        .s_axis_b_tvalid(b_tvalid), .s_axis_b_tready(b_tready), .s_axis_b_tdata(b_tdata),
        .m_axis_dout_tvalid(z_tvalid), .m_axis_dout_tready(z_tready), .m_axis_dout_tuser(z_tuser),
        .m_axis_dout_tlast(z_tlast), .m_axis_dout_tdata(z_tdata));

    // ---------------- demap ----------------
    ofdm_qpsk_demap u_demap (.aclk(aclk), .aresetn(aresetn), .soft_en(soft_en),
        .s_axis_tdata(z_tdata), .s_axis_tuser(z_tuser), .s_axis_tlast(z_tlast), .s_axis_tvalid(z_tvalid),
        .s_axis_tready(z_tready),
        .m_axis_tdata(m_axis_bits_tdata), .m_axis_tlast(m_axis_bits_tlast), .m_axis_tvalid(m_axis_bits_tvalid),
        .m_axis_tready(m_axis_bits_tready), .frame_cnt(demap_frames));
endmodule

// ============================================================================
// ofdm_qpsk_demap : pilot-aided phase tracking + QPSK hard decision
//                   + LSB-first bit packing into 32-bit words for AXI DMA
//                   + (rev 5) optional 8-bit soft output (soft_en = 1)
//
//  Input  : Z = Y*conj(H) from Complex Multiplier (24-bit re/im)
//           tuser = {last_symbol_of_frame, 0, i[5:0]}, tlast at i = 63
//           i = 0..31 -> f = +1..+32 ; i = 32..63 -> f = -32..-1
//  Pilots : f = -28,-20,-12,-4,4,12,20,28 (value +1), spacing 8
//  Phase  : per data subcarrier f, reference C(f) is the linear interpolation
//           of the two neighbouring pilots (nearest pilot at the band edges)
//              C = (8-a)*Z[fA] + a*Z[fB],  a = clamp(f - fA, 0, 8)
//           -> corrects common phase (CFO residual) AND the phase slope caused
//              by sampling-clock offset / timing drift.  Decision on Z*conj(C).
//  Order  : data subcarriers by increasing frequency f = -32 .. +32
//  QPSK   : b0 = (I < 0), b1 = (Q < 0)  (Gray, matches TX)
//  Output : soft_en = 0 (rev 4 behaviour, bit-exact):
//             56 data x 2 bit = 112 bit/symbol, 16 symbols -> 56 words, TLAST on last
//           soft_en = 1 (docs/ben_soft_design.md 1.2-1.3, nrmf scaling):
//             lam = sat8(d >>> sh), d = dre (I) / dim (Q), saturated to [-127, +127],
//             sign of lam = hard bit (lam < 0 <=> bit 1)
//             sh  = clamp(2*m_f - psh + SOFT_SH - 24, 0, 47)
//                   m_f = msb(max pilot |Z|) latched at the first data symbol of the
//                   frame, psh = per-symbol pilot shift (C is computed exactly as in
//                   the hard mode, so the hard decisions never change)
//             word = {lamQ(f2), lamI(f2), lamQ(f1), lamI(f1)}  (f1 < f2, consecutive
//             data subcarriers) -> byte n = lam of channel bit n = 112 s + 2 i + q,
//             28 words/symbol, 448 words/frame, TLAST on the last
//             The mode is latched at the first data symbol of each frame, so changing
//             soft_en in the middle of a frame takes effect with the next frame.
//  Status : frame_cnt = demapped frames; bit 15 is inverted while soft_en = 1
//           (PL-version probe for the app: toggling soft_en flips bit 15 of
//           gpio_stat ch2 only on a bitstream that has the soft output).
//  Model  : sim/mc/soft_model.py demap_soft(z, SOFT_SH, 'nrmf')
// ============================================================================
`timescale 1ns/1ps
module ofdm_qpsk_demap #(
    parameter integer SOFT_SH = 16      // lambda scale (phase A: 16, see ben_results/soft)
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axis:m_axis, ASSOCIATED_RESET aresetn" *)
    input  wire        aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        aresetn,
    input  wire        soft_en,         // gpio_cfg ch1 bit 7
    input  wire [47:0] s_axis_tdata,
    input  wire [7:0]  s_axis_tuser,
    input  wire        s_axis_tlast,
    input  wire        s_axis_tvalid,
    output reg         s_axis_tready,
    output reg  [31:0] m_axis_tdata,
    output reg         m_axis_tlast,
    output reg         m_axis_tvalid,
    input  wire        m_axis_tready,
    output wire [15:0] frame_cnt
);
    reg [47:0] Z [0:63];
    reg        last_sym;
    reg [15:0] fcnt;
    assign frame_cnt = fcnt ^ {soft_en, 15'd0};

    // ---- helpers -----------------------------------------------------------
    function [5:0] f2i(input signed [6:0] f);           // frequency -> storage index
        f2i = (f > 0) ? (f - 1) : (f + 64);
    endfunction
    function is_pilot_f(input signed [6:0] f);
        is_pilot_f = (f == -28) || (f == -20) || (f == -12) || (f == -4) ||
                     (f ==   4) || (f ==  12) || (f ==  20) || (f ==  28);
    endfunction
    function signed [6:0] pil_a(input signed [6:0] f);  // lower pilot of the interpolation pair
        pil_a = (f < -20) ? -7'sd28 : (f < -12) ? -7'sd20 : (f < -4) ? -7'sd12 :
                (f <   4) ? -7'sd4  : (f <  12) ?  7'sd4  : (f < 20) ?  7'sd12 : 7'sd20;
    endfunction
    function [23:0] absv(input signed [23:0] v); absv = v[23] ? -v : v; endfunction
    function [4:0] msb(input [23:0] v);
        integer b; begin msb = 0; for (b = 0; b < 24; b = b + 1) if (v[b]) msb = b; end
    endfunction
    function [7:0] sat8(input signed [40:0] v);          // [-127, +127]
        sat8 = (v > 41'sd127) ? 8'h7F : (v < -41'sd127) ? 8'h81 : v[7:0];
    endfunction

    localparam [2:0] S_IN = 0, S_PMAX = 1, S_C = 2, S_D = 3, S_PUSH = 4, S_FLUSH = 5, S_NEXT = 6,
                     S_S = 7;
    reg [2:0]  st;
    reg signed [6:0] f;                 // current frequency -32..32
    reg [3:0]  pc;                      // pilot counter for max scan
    reg [23:0] pmax;
    reg [4:0]  psh;
    reg signed [15:0] Cr, Ci;
    reg [31:0] word;
    reg [5:0]  bcnt;
    // soft output
    reg        soft_fr;                   // mode of the current frame
    reg        first_sym;               // next symbol is the first data symbol of a frame
    reg [4:0]  m_f;                     // msb(pmax) of the first data symbol
    reg [5:0]  sh;                      // lambda shift of the current symbol
    reg signed [40:0] dre_r, dim_r;

    // pilot scan
    wire signed [6:0] fp = (pc < 4) ? (-7'sd28 + $signed({1'b0, pc, 3'b000})) :
                                      ( 7'sd4  + $signed({1'b0, pc - 4'd4, 3'b000}));
    wire signed [23:0] pr_s = Z[f2i(fp)][23:0];
    wire signed [23:0] pi_s = Z[f2i(fp)][47:24];
    wire [23:0] pabs = (absv(pr_s) > absv(pi_s)) ? absv(pr_s) : absv(pi_s);

    // per-symbol scaling (S_NEXT)
    wire [4:0] m_n   = msb(pmax);
    wire [4:0] psh_n = (m_n > 12) ? m_n - 5'd12 : 5'd0;           // |pilot| < 2^13
    wire [4:0] mf_n  = first_sym ? m_n : m_f;
    wire signed [9:0] sh_t = $signed({4'b0, mf_n, 1'b0}) - $signed({5'b0, psh_n}) + (SOFT_SH - 24);
    wire [5:0] sh_n  = (sh_t < 0) ? 6'd0 : (sh_t > 47) ? 6'd47 : sh_t[5:0];

    // interpolation (stage 1)
    wire signed [6:0]  fa = pil_a(f);
    wire signed [6:0]  fb = fa + 7'sd8;
    wire signed [6:0]  wraw = f - fa;                 // -4 .. 12
    // band edges (|f| > 28): nearest pilot, no extrapolation (|Z_p| ~ |H|^2 differs
    // strongly between pilots -> extrapolated reference could flip sign)
    wire signed [6:0]  wb = (wraw < 0) ? 7'sd0 : (wraw > 8) ? 7'sd8 : wraw;
    wire signed [6:0]  wa = 7'sd8 - wb;
    wire signed [23:0] zar = $signed(Z[f2i(fa)][23:0])  >>> psh;
    wire signed [23:0] zai = $signed(Z[f2i(fa)][47:24]) >>> psh;
    wire signed [23:0] zbr = $signed(Z[f2i(fb)][23:0])  >>> psh;
    wire signed [23:0] zbi = $signed(Z[f2i(fb)][47:24]) >>> psh;
    wire signed [31:0] ccr = (zar * wa + zbr * wb) >>> 3;
    wire signed [31:0] cci = (zai * wa + zbi * wb) >>> 3;

    // decision (stage 2)
    wire signed [23:0] zr = Z[f2i(f)][23:0];
    wire signed [23:0] zi = Z[f2i(f)][47:24];
    wire signed [40:0] dre = zr * Cr + zi * Ci;       // Re(Z conj C)
    wire signed [40:0] dim = zi * Cr - zr * Ci;       // Im(Z conj C)
    wire last_data = (f == 7'sd32);

    // soft value (stage 3, soft mode only: registered d -> shift -> saturate)
    wire [7:0] lam_i = sat8(dre_r >>> sh);
    wire [7:0] lam_q = sat8(dim_r >>> sh);

    always @(posedge aclk) begin
        if (!aresetn) begin
            st <= S_IN; s_axis_tready <= 1'b1; m_axis_tvalid <= 1'b0; m_axis_tlast <= 1'b0;
            word <= 0; bcnt <= 0; fcnt <= 0; last_sym <= 0;
            soft_fr <= 1'b0; first_sym <= 1'b1; m_f <= 0; sh <= 0;
        end else case (st)
            S_IN: if (s_axis_tvalid) begin
                    Z[s_axis_tuser[5:0]] <= s_axis_tdata;
                    if (s_axis_tlast) begin
                        last_sym <= s_axis_tuser[7];
                        s_axis_tready <= 1'b0;
                        pc <= 0; pmax <= 0;
                        st <= S_PMAX;
                    end
                end
            S_PMAX: begin                                     // common pilot scaling
                    if (pabs > pmax) pmax <= pabs;
                    if (pc == 4'd7) st <= S_NEXT; else pc <= pc + 1;
                    f <= -7'sd32;
                end
            S_NEXT: begin
                    psh <= psh_n;
                    sh  <= sh_n;
                    if (first_sym) begin                      // frame start: latch mode + scale
                        m_f <= m_n; soft_fr <= soft_en; first_sym <= 1'b0;
                    end
                    st  <= S_C;
                end
            S_C: begin
                    if (f == 0 || is_pilot_f(f)) f <= f + 1;
                    else begin Cr <= ccr[15:0]; Ci <= cci[15:0]; st <= S_D; end
                    if (f == 7'sd33) begin                       // symbol done
                        if (last_sym) first_sym <= 1'b1;
                        if (last_sym && bcnt != 0) st <= S_FLUSH;
                        else begin
                            if (last_sym) fcnt <= fcnt + 1;
                            s_axis_tready <= 1'b1; st <= S_IN;
                        end
                    end
                end
            S_D: if (!soft_fr) begin                             // hard bits (rev 4)
                    word[bcnt]     <= dre[40];
                    word[bcnt + 1] <= dim[40];
                    f <= f + 1;
                    if (bcnt == 6'd30) begin
                        m_axis_tdata  <= {dim[40], dre[40], word[29:0]};
                        m_axis_tlast  <= last_sym && last_data;
                        m_axis_tvalid <= 1'b1;
                        bcnt <= 0;
                        st <= S_PUSH;
                    end else begin bcnt <= bcnt + 2; st <= S_C; end
                end else begin                                // soft: register d
                    dre_r <= dre; dim_r <= dim;
                    st <= S_S;
                end
            S_S: begin                                        // soft: 2 bytes per subcarrier
                    f <= f + 1;
                    if (bcnt[4]) begin
                        m_axis_tdata  <= {lam_q, lam_i, word[15:0]};
                        m_axis_tlast  <= last_sym && last_data;
                        m_axis_tvalid <= 1'b1;
                        bcnt <= 0;
                        st <= S_PUSH;
                    end else begin
                        word[15:0] <= {lam_q, lam_i};
                        bcnt <= 6'd16; st <= S_C;
                    end
                end
            S_PUSH: if (m_axis_tready) begin m_axis_tvalid <= 1'b0; st <= S_C; end
            S_FLUSH: begin                                    // pad partial word (unused for 16 sym)
                    if (!m_axis_tvalid) begin
                        m_axis_tdata <= word; m_axis_tlast <= 1'b1; m_axis_tvalid <= 1'b1;
                    end else if (m_axis_tready) begin
                        m_axis_tvalid <= 1'b0; bcnt <= 0; word <= 0;
                        fcnt <= fcnt + 1; s_axis_tready <= 1'b1; st <= S_IN;
                    end
                end
            default: st <= S_IN;
        endcase
    end
endmodule

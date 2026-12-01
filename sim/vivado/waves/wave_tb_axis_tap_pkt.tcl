# tb_axis_tap_pkt -- packetiser, TLAST every 4096 words
set T /tb_axis_tap_pkt
set U $T/u_tap
set WAVE [list \
  [list "1. Clock / reset" [list [list $T/clk - - ""] [list $T/rstn - - ""] ]] \
  [list "2. Input" [list [list $T/s_v - - "s_axis_tvalid"] [list $T/s_d hex - "s_axis_tdata"] [list $T/en - - "enable"] ]] \
  [list "3. Packetiser state" [list [list $U/inpkt - - "inpkt"] [list $U/cnt unsigned analog "cnt (0..4095)"] ]] \
  [list "4. Output (to DMA)" [list \
     [list $T/m_v - - "m_axis_tvalid"] [list $T/m_r - - "m_axis_tready"] [list $T/m_l - - "m_axis_tlast"] [list $T/m_d hex - "m_axis_tdata"] \
     [list $T/drop unsigned - "drop_cnt"] ]] \
  [list "5. Check" [list [list $T/npkt unsigned - "packets"] [list $T/inpkt_cnt unsigned - "word in packet"] [list $T/phase unsigned - "test phase"] [list $T/nerr unsigned - "errors"] ]] \
]

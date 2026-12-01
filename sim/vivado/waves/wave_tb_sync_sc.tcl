# tb_sync_sc -- Schmidl & Cox sync. Screenshots: zoom on the first preamble (~0.65-1.5 ms)
set T /tb_sync_sc
set U $T/u_sync
set WAVE [list \
  [list "1. Clock / reset" [list \
     [list $T/clk - - ""] [list $T/rstn - - ""] ]] \
  [list "2. Baseband input (8 kHz IQ)" [list \
     [list $T/bb_v - - "s_axis_tvalid"] [list $T/bb_re dec analog "bb_re"] [list $T/bb_im dec analog "bb_im"] \
     [list $T/si unsigned - "sample index"] [list $U/ncnt unsigned - "ncnt"] ]] \
  [list "3. Metric (P, R, Q)" [list \
     [list $T/P_abs - analog "|P| (approx max+min/2)"] [list $T/R_r - analog "R (energy 2L)"] \
     [list $T/Q_abs - analog "|Q| (lag L/2)"] [list $T/metric - analog "2|P|/R"] [list $T/thr_line - - "thr/256"] \
     [list $U/Pr dec - "Pr"] [list $U/Pi dec - "Pi"] [list $U/R dec - "R"] [list $U/Qr dec - "Qr"] [list $U/Qi dec - "Qi"] \
     [list $U/met_valid - - "met_valid"] [list $U/met_d unsigned - "met_d"] ]] \
  [list "4. Detection FSM" [list \
     [list $U/above - - "above"] [list $U/nb_ok - - "nb_ok (|Q|<0.625|P|)"] [list $U/dst unsigned - "dst (0 WAITLOW 1 ARM 2 PLAT 3 NORM 4 CFO 5 PHI 6 OUT)"] \
     [list $U/below_cnt unsigned - "below_cnt"] [list $U/d1 unsigned - "d1"] [list $U/d2 unsigned - "d2"] \
     [list $U/n0 unsigned - "n0"] [list $U/pbest unsigned - "pbest"] [list $U/Pbr dec - "Pbr"] [list $U/Pbi dec - "Pbi"] ]] \
  [list "5. CFO (CORDIC translate)" [list \
     [list $T/cfo_v - - "m_axis_cfo_tvalid"] [list $T/cfo_r - - "m_axis_cfo_tready"] [list $T/cfo_d hex - "m_axis_cfo_tdata {Y,X}"] \
     [list $T/phi_v - - "s_axis_phi_tvalid"] [list $T/phi_r - - "s_axis_phi_tready"] \
     [list $U/cfo_phase dec - "cfo_phase (2^13 = pi)"] [list $U/inc dec - "inc"] [list $U/out_go - - "out_go"] ]] \
  [list "6. Output to CORDIC rotate" [list \
     [list $U/ost unsigned - "ost"] [list $U/osym unsigned - "osym"] [list $U/oidx unsigned - "oidx"] \
     [list $T/cart_v - - "cart_tvalid"] [list $T/cart_r - - "cart_tready"] [list $T/cart_l - - "cart_tlast"] \
     [list $T/cart_re dec analog "cart_re"] [list $T/cart_im dec - "cart_im"] \
     [list $T/ph_v - - "phase_tvalid"] [list $T/ph_r - - "phase_tready"] [list $T/phase_s dec analog "phase"] ]] \
  [list "7. Status / check" [list \
     [list $T/fcnt unsigned - "frame_cnt"] [list $T/nfr unsigned - "frames checked"] \
     [list $T/cmis unsigned - "cart mismatches"] [list $T/pmis unsigned - "phase mismatches"] [list $T/nerr unsigned - "errors"] ]] \
]

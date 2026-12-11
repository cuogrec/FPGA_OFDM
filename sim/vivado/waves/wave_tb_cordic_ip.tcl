# tb_cordic_ip (xsim2 B1/B2) -- cfo_atan (translate) and cfo_rot (rotate), real IP
# B1: zoom on the first vectors (marker "vao dau" -> "ra dau" = latency); B2: Zoom Fit (phase sawtooth, output still)
set T /tb_cordic_ip
set WAVE [list \
  [list "1. Clock" [list [list $T/clk - - ""] ]] \
  [list "2. cfo_atan input (x, y fix16_14)" [list \
     [list $T/at_v - - "s_axis_cartesian_tvalid"] [list $T/at_r - - "s_axis_cartesian_tready"] \
     [list $T/at_x dec analog "x"] [list $T/at_y dec analog "y"] [list $T/k_in dec - "input index"] ]] \
  [list "3. cfo_atan output" [list \
     [list $T/at_ov - - "m_axis_dout_tvalid"] [list $T/at_phase_h dec analog "phase (2^13 = pi)"] \
     [list $T/at_mag_h dec analog "magnitude (x1.647)"] [list $T/at_phase dec - "phase (tdata)"] \
     [list $T/lat unsigned - "latency (clk)"] [list $T/k_out dec - "output index"] ]] \
  [list "4. cfo_rot input" [list \
     [list $T/ro_cv - - "cartesian_tvalid"] [list $T/ro_cr - - "cartesian_tready"] \
     [list $T/ro_pv - - "phase_tvalid"] [list $T/ro_pr - - "phase_tready"] \
     [list $T/rot_in_re dec analog "I in (CFO)"] [list $T/rot_in_im dec analog "Q in"] \
     [list $T/rot_phase dec analog "phase in (2^13 = pi)"] ]] \
  [list "5. cfo_rot output" [list \
     [list $T/ro_ov - - "m_axis_dout_tvalid"] [list $T/rot_out_re_h dec analog "I out"] \
     [list $T/rot_out_im_h dec analog "Q out"] ]] \
]
set VCD  [list $T/at_v $T/at_r $T/at_x $T/at_y $T/at_ov $T/at_phase $T/at_mag $T/at_phase_h $T/at_mag_h $T/lat \
               $T/k_in $T/k_out $T/ro_cv $T/ro_cr $T/ro_pv $T/ro_pr $T/rot_in_re $T/rot_in_im $T/rot_phase \
               $T/ro_ov $T/rot_out_re $T/rot_out_im $T/rot_out_re_h $T/rot_out_im_h]
set LOGW [list $T/* ]
set MARK [list [list $T/mk_first_in "vao dau"] [list $T/mk_first_out "ra dau"] [list $T/mk_mid "giua chuoi"]]
set ZOOM [list $T/mk_first_in -100 2500]

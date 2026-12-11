# tb_sync_rot (xsim2 B3, C) -- ofdm_sync_sc (RTL) + cfo_atan + cfo_rot (real IP)
# Screenshot: zoom from ~150 samples before marker "n0 that" to ~400 after (preset), metric group analog.
set T /tb_sync_rot
set U $T/u_sync
set WAVE [list \
  [list "1. Clock / reset" [list [list $T/clk - - ""] [list $T/rstn - - ""] ]] \
  [list "2. Baseband 8 kHz in" [list \
     [list $T/s_v - - "s_axis_tvalid"] [list $T/bb_re_h dec analog "bb I"] [list $T/bb_im_h dec analog "bb Q"] \
     [list $T/n_in dec - "sample index"] ]] \
  [list "3. Metric: |P|, R, M = 2|P|/R" [list \
     [list $T/pabs_h unsigned analog "|P|"] [list $T/R_h unsigned analog "R (energy 2L)"] \
     [list $T/metric_x256 unsigned analog "M x256 (thr)"] [list $T/qp_x256 unsigned analog "|P32|/|P| x256 (nb < 160)"] \
     [list $T/thr unsigned - "thr"] [list $T/rmin unsigned - "rmin"] [list $T/nb_off - - "nb_off"] ]] \
  [list "4. Decision" [list \
     [list $T/m_ge_thr - - "M >= thr"] [list $T/r_ge_rmin - - "R >= rmin"] [list $T/nb_pass - - "nb ok (|P32| < 0.625|P|)"] \
     [list $T/above_h - - "above (all three)"] [list $T/plateau - - "plateau (dst = PLAT)"] [list $T/trig - - "trigger (n0 computed)"] \
     [list $U/dst unsigned - "dst (0 WAITLOW 1 ARM 2 PLAT 3 NORM 4 CFO 5 PHI 6 OUT)"] [list $U/below_cnt unsigned - "below_cnt"] \
     [list $U/d1 unsigned - "d1"] [list $U/d2 unsigned - "d2"] [list $U/n0 unsigned - "n0"] ]] \
  [list "5. CFO: cfo_atan" [list \
     [list $T/cfo_v - - "cfo tvalid"] [list $T/cfo_r - - "cfo tready"] [list $T/cfo_d hex - "{Pbi, Pbr} scaled"] \
     [list $T/phi_v - - "phi tvalid"] [list $T/atan_phase dec - "atan phase"] [list $U/cfo_phase dec - "cfo_phase (2^13 = pi)"] \
     [list $U/inc dec - "inc (2^21 = pi / sample)"] ]] \
  [list "6. Output -> cfo_rot" [list \
     [list $T/cart_v - - "cart tvalid"] [list $T/cart_l - - "cart tlast"] [list $T/cart_re_h dec analog "cart I"] \
     [list $T/cart_im_h dec analog "cart Q"] [list $T/rphase_h dec analog "phase (2^13 = pi)"] \
     [list $T/rot_v - - "rot tvalid"] [list $T/rot_re_h dec analog "rot I"] [list $T/rot_im_h dec analog "rot Q"] \
     [list $T/frame_cnt unsigned - "frame_cnt"] ]] \
]
set VCD  [list $T/s_v $T/bb_re_h $T/bb_im_h $T/n_in $T/pabs_h $T/R_h $T/metric_x256 $T/qp_x256 $T/m_ge_thr $T/r_ge_rmin \
               $T/nb_pass $T/above_h $T/plateau $T/trig $U/dst $U/d1 $U/d2 $U/n0 $U/cfo_phase $T/cfo_v $T/phi_v \
               $T/atan_phase $T/cart_v $T/cart_l $T/cart_re_h $T/cart_im_h $T/rphase_h $T/rot_v $T/rot_re_h $T/rot_im_h \
               $T/frame_cnt]
set LOGW [list $T/* $U/* ]
set MARK [list [list $T/mk_n0ref "n0 that"] [list $T/mk_d1 "d1 (vuot nguong)"] [list $T/mk_d2 "d2"] \
               [list $T/mk_trig "kich hoat"] [list $T/mk_n0 "n0 uoc luong"] [list $T/mk_cfo "CFO"] [list $T/mk_out "xuat LTF"]]
set ZOOM [list $T/mk_n0ref -40000 70000]

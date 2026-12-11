# tb_ddc_ip (xsim2 A) -- DDC with the real IP: x16 -> mix x dds_lo -> fir_dec /12 -> bb_split
# Screenshot: zoom on the start of the signal (marker "tin hieu vao") to the "on dinh" marker.
set T /tb_ddc_ip
set WAVE [list \
  [list "1. Clock / reset" [list [list $T/clk - - ""] [list $T/rstn - - ""] ]] \
  [list "2. Input 96 kHz (i2s_ch_sel output)" [list \
     [list $T/a_tvalid - - "s_axis_a_tvalid"] [list $T/a_tready - - "s_axis_a_tready"] \
     [list $T/x_in dec analog "x_in (ADC, 16 bit)"] [list $T/n_in unsigned - "input index"] ]] \
  [list "3. DDS -33 kHz (dds_lo)" [list \
     [list $T/lo_tvalid - - "lo_tvalid"] [list $T/lo_tready - - "lo_tready"] \
     [list $T/lo_cos dec analog "LO cos"] [list $T/lo_sin dec analog "LO sin"] ]] \
  [list "4. Mixer output (cmpy, 96 kHz)" [list \
     [list $T/mix_tvalid - - "mix_tvalid"] [list $T/mix_tready - - "mix_tready (FIR)"] \
     [list $T/mix_re dec analog "mix I"] [list $T/mix_im dec analog "mix Q"] [list $T/n_mix unsigned - "mix index"] ]] \
  [list "5. FIR /12 output (8 kHz)" [list \
     [list $T/bb_tvalid - - "bb_tvalid (1 per 12 inputs)"] \
     [list $T/bb_re_h dec analog "bb I (held)"] [list $T/bb_im_h dec analog "bb Q (held)"] \
     [list $T/bb_re dec - "bb I (tdata)"] [list $T/bb_im dec - "bb Q (tdata)"] [list $T/n_bb unsigned - "output index"] ]] \
]
set VCD  [list $T/a_tvalid $T/a_tready $T/x_in $T/n_in $T/lo_tvalid $T/lo_tready $T/lo_cos $T/lo_sin \
               $T/mix_tvalid $T/mix_tready $T/mix_re $T/mix_im $T/n_mix $T/bb_tvalid $T/bb_re $T/bb_im \
               $T/bb_re_h $T/bb_im_h $T/n_bb]
set LOGW [list $T/* ]
set MARK [list [list $T/mk_lead "tin hieu vao"] [list $T/mk_bb0 "mau ra dau"] \
               [list $T/mk_bb_lead "mau ra dau co tin hieu"] [list $T/mk_settle "on dinh (72 he so)"]]
set ZOOM [list $T/mk_lead -3000 16000]

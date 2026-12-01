# tb_i2s_ch_sel -- channel select, gain shift, saturation
set T /tb_i2s_ch_sel
set U $T/u_dut
set WAVE [list \
  [list "1. Clock / reset" [list [list $T/clk - - ""] [list $T/rstn - - ""] ]] \
  [list "2. I2S Receiver AXIS (input)" [list \
     [list $T/s_v - - "s_axis_tvalid"] [list $T/s_id unsigned - "s_axis_tid (0 L, 1 R)"] [list $T/s_d hex - "s_axis_tdata"] \
     [list $T/smp_L dec analog "left 24 bit"] [list $T/smp_R dec analog "right 24 bit"] ]] \
  [list "3. Control" [list [list $T/ch - - "ch_sel"] [list $T/gain unsigned - "gain_shift"] [list $U/take - - "take"] [list $U/s32 dec - "s32 (before sat)"] ]] \
  [list "4. Output (cmpy A port)" [list \
     [list $T/m_v - - "m_axis_tvalid"] [list $T/m_r - - "m_axis_tready"] [list $T/out_re dec analog "out re (16 bit)"] \
     [list $T/exp_out dec analog "expected"] [list $T/sat_flag - - "saturated"] [list $T/drop unsigned - "drop_cnt"] ]] \
  [list "5. Check" [list [list $T/nout unsigned - "outputs"] [list $T/nsat unsigned - "saturated"] [list $T/nerr unsigned - "errors"] ]] \
]

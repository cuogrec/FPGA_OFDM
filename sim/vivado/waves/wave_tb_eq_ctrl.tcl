# tb_eq_ctrl -- LTF channel estimate + operand feeder
set T /tb_eq_ctrl
set U $T/u_eq
set WAVE [list \
  [list "1. Clock / reset" [list [list $T/clk - - ""] [list $T/rstn - - ""] ]] \
  [list "2. FFT output (input)" [list \
     [list $T/s_v - - "s_axis_tvalid"] [list $T/s_r - - "s_axis_tready"] [list $T/s_l - - "s_axis_tlast"] \
     [list $T/s_u unsigned - "tuser = xk_index"] [list $T/y_re dec analog "Y re"] [list $T/y_im dec analog "Y im"] \
     [list $T/sym unsigned - "symbol"] [list $T/is_ltf_sym - - "LTF symbol"] ]] \
  [list "3. Channel estimate" [list \
     [list $U/is_ltf - - "is_ltf"] [list $U/act - - "active bin"] [list $U/ai unsigned - "active index i"] \
     [list $U/neg - - "LTF bit = -1"] [list $U/maxabs unsigned - "max|H|"] [list $U/sh unsigned - "sh"] \
     [list $U/dbg_shift unsigned - "dbg_shift"] [list $U/dcnt unsigned - "data symbol"] [list $U/st unsigned - "st (0 IN, 1 OUT)"] ]] \
  [list "4. Operands to cmpy" [list \
     [list $T/a_v - - "A tvalid"] [list $T/a_r - - "A tready"] [list $T/a_l - - "A tlast"] [list $T/a_u hex - "A tuser"] \
     [list $T/a_re dec analog "A re (Y>>sh)"] [list $T/a_im dec - "A im"] \
     [list $T/b_v - - "B tvalid"] [list $T/b_r - - "B tready"] [list $T/b_re dec analog "B re (conj H)"] [list $T/b_im dec - "B im"] ]] \
  [list "5. Check" [list [list $T/na unsigned - "A words"] [list $T/amis unsigned - "A mismatches"] \
     [list $T/bmis unsigned - "B mismatches"] [list $T/hmis unsigned - "H mismatches"] ]] \
]

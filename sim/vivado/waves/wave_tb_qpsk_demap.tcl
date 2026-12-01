# tb_qpsk_demap -- pilot phase tracking + QPSK decision + word packing
set T /tb_qpsk_demap
set U $T/u_dem
set WAVE [list \
  [list "1. Clock / reset" [list [list $T/clk - - ""] [list $T/rstn - - ""] ]] \
  [list "2. Equalised input Z = Y conj(H)" [list \
     [list $T/s_v - - "s_axis_tvalid"] [list $T/s_r - - "s_axis_tready"] [list $T/s_l - - "s_axis_tlast"] \
     [list $T/s_u hex - "tuser {last,0,i}"] [list $T/z_re dec analog "Z re"] [list $T/z_im dec analog "Z im"] [list $T/sym unsigned - "symbol"] ]] \
  [list "3. Pilot reference" [list \
     [list $U/st unsigned - "st (0 IN 1 PMAX 2 C 3 D 4 PUSH 5 FLUSH 6 NEXT)"] [list $U/pc unsigned - "pilot cnt"] \
     [list $U/pmax unsigned - "pilot max"] [list $U/psh unsigned - "psh"] [list $U/f dec - "f (subcarrier)"] \
     [list $U/fa dec - "pilot A"] [list $U/wb dec - "weight b"] [list $T/c_re dec analog "C re"] [list $T/c_im dec analog "C im"] ]] \
  [list "4. Decision / packing" [list \
     [list $T/bit_i - - "b0 = Re(Z C*) < 0"] [list $T/bit_q - - "b1 = Im(Z C*) < 0"] [list $U/bcnt unsigned - "bcnt"] \
     [list $U/word hex - "word (partial)"] ]] \
  [list "5. Output words" [list \
     [list $T/w_v - - "m_axis_tvalid"] [list $T/w_r - - "m_axis_tready"] [list $T/w_l - - "m_axis_tlast"] [list $T/w_d hex - "m_axis_tdata"] \
     [list $T/fcnt unsigned - "frame_cnt"] [list $T/nw unsigned - "words"] [list $T/wmis unsigned - "mismatches"] [list $T/txerr unsigned - "bit errors vs TX"] ]] \
]

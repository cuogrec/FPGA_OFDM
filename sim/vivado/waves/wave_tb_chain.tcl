# tb_chain -- integrated chain with the real Xilinx IP
set T /tb_chain
set D $T/dut
set WAVE [list \
  [list "1. Clock / reset" [list [list $T/clk - - ""] [list $T/rstn - - ""] ]] \
  [list "2. ADC input (I2S Receiver AXIS -> i2s_ch_sel)" [list \
     [list $T/aud_v - - "s_axis_aud_tvalid"] [list $T/aud_id unsigned - "tid (0 L, 1 R)"] [list $T/aud_d hex - "tdata ([27:4] sample)"] \
     [list $T/adc_L dec analog "ADC left 24 bit"] [list $T/si unsigned - "ADC sample index"] \
     [list $D/chsel_tvalid - - "ch_sel -> cmpy A valid"] [list $D/i2s_drop_cnt unsigned - "i2s drop_cnt"] ]] \
  [list "3. DDC: DDS -33 kHz x cmpy" [list \
     [list $D/lo_tvalid - - "DDS tvalid"] [list $D/lo_tready - - "DDS tready"] [list $D/lo_tdata hex - "DDS {sin,cos}"] \
     [list $D/mix_tvalid - - "mix tvalid"] [list $T/mix_re dec analog "mix re"] [list $T/mix_im dec - "mix im"] ]] \
  [list "4. Baseband after FIR /12 (8 kHz)" [list \
     [list $D/bb_tvalid - - "FIR m_axis tvalid"] [list $D/bb_tready - - "FIR m_axis tready"] \
     [list $T/bb_re dec analog "bb re"] [list $T/bb_im dec analog "bb im"] [list $T/nbb unsigned - "bb sample index"] ]] \
  [list "5. Sync (Schmidl & Cox) + CORDIC translate" [list \
     [list $T/P_abs - analog "|P|"] [list $T/R_r - analog "R"] [list $T/metric - analog "2|P|/R (thr 180/256 = 0.70)"] \
     [list $D/u_sync/above - - "above"] [list $D/u_sync/dst unsigned - "dst"] [list $D/u_sync/d1 unsigned - "d1"] \
     [list $D/u_sync/d2 unsigned - "d2"] [list $D/u_sync/n0 unsigned - "n0"] \
     [list $D/cfo_tvalid - - "CORDIC transl. in valid"] [list $D/cfo_tdata hex - "CORDIC in {Y,X}"] \
     [list $D/phi_tvalid - - "CORDIC transl. out valid"] [list $T/atan_phase dec - "atan phase (2^13 = pi)"] \
     [list $D/cfo_phase dec - "cfo_phase"] [list $D/sync_frames unsigned - "sync frames"] ]] \
  [list "6. CORDIC rotate (CFO correction)" [list \
     [list $D/cart_tvalid - - "cart tvalid"] [list $D/cart_tready - - "cart tready"] [list $D/cart_tlast - - "cart tlast"] \
     [list $T/cart_re dec analog "cart re"] [list $T/rphase dec analog "phase"] \
     [list $D/rot_tvalid - - "rot tvalid"] [list $D/rot_tready - - "rot tready (FFT)"] [list $D/rot_tlast - - "rot tlast"] \
     [list $T/rot_re dec analog "rot re"] [list $T/rot_im dec - "rot im"] ]] \
  [list "7. FFT 128 (unscaled, natural order)" [list \
     [list $D/fft_tvalid - - "fft tvalid"] [list $D/fft_tready - - "fft tready"] [list $D/fft_tlast - - "fft tlast"] \
     [list $D/fft_tuser unsigned - "xk_index"] [list $T/fft_re dec analog "Y re"] [list $T/fft_im dec analog "Y im"] \
     [list $D/fft_events bin - "events {..,tlast_missing,tlast_unexp,frame_started}"] ]] \
  [list "8. Equaliser (H from LTF, Y*conj(H))" [list \
     [list $D/u_eq/is_ltf - - "is_ltf"] [list $D/eq_shift unsigned - "sh"] [list $D/u_eq/dcnt unsigned - "data symbol"] \
     [list $D/a_tvalid - - "A valid"] [list $T/eqa_re dec - "A re (Y>>sh)"] [list $T/eqb_re dec - "B re (conj H)"] \
     [list $D/z_tvalid - - "Z valid"] [list $D/z_tuser hex - "Z tuser"] [list $T/z_re dec analog "Z re"] [list $T/z_im dec analog "Z im"] ]] \
  [list "9. Bits out (ofdm_qpsk_demap)" [list \
     [list $D/u_demap/st unsigned - "demap st"] [list $D/u_demap/psh unsigned - "psh"] \
     [list $T/w_v - - "m_axis tvalid"] [list $T/w_l - - "m_axis tlast"] [list $T/w_d hex - "m_axis tdata (32 bit)"] \
     [list $D/demap_frames unsigned - "demap frames"] [list $T/nw unsigned - "words"] ]] \
]

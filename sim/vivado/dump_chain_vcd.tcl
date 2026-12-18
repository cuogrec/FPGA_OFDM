# =============================================================================
#  dump_chain_vcd.tcl -- VCD of one frame of the integrated chain (real Xilinx IP)
#     vivado -mode batch -source sim/vivado/dump_chain_vcd.tcl
#  Re-runs case c1_60dB_m500ppm (60 dB, -500 ppm), first frame only (maxfr 1),
#  SAMPLE_PERIOD 6, on the debug snapshot tb_chain_behav built by run_chain.tcl
#  (run that first; the vectors in build/chain/vec are reused).
#  Output: build/chain/tb_chain_frame0.vcd (only the signals below)
#          results/chain_vcd_signals.txt (signal paths, widths, meaning, VCD size)
# =============================================================================
source [file join [file dirname [info script]] common.tcl]
set t0 [clock seconds]
set CASE c1_60dB_m500ppm
set SP 6
set BDIR [file join $::SV_HERE build chain]
set XDIR [file join $BDIR proj sim_chain.sim sim_1 behav xsim]
set VD   [file join $BDIR vec $CASE]
set OD   [file join $BDIR out vcd_frame0]
set VCD  [file join $BDIR tb_chain_frame0.vcd]
set SNAP tb_chain_behav
foreach f [list [file join $XDIR xsim.dir $SNAP] [file join $VD adc.hex]] {
    if {![file exists $f]} { error "missing $f -- run sim/vivado/run_chain.tcl first" }
}

#        path                                   meaning
set SIGS {
    /tb_chain/adc_L                       "ADC left sample into the I2S AXIS (24 bit signed)"
    /tb_chain/dut/u_chsel/m_axis_tdata    "i2s_ch_sel output (re = [15:0] signed 16 bit, im = [31:16] = 0)"
    /tb_chain/dut/u_chsel/m_axis_tvalid   "i2s_ch_sel output valid"
    /tb_chain/mix_re                      "mix (cmpy x DDS) output, real part (16 bit signed)"
    /tb_chain/bb_re                       "fir_dec output re (16 bit signed, 8 kHz baseband)"
    /tb_chain/bb_im                       "fir_dec output im (16 bit signed)"
    /tb_chain/dut/bb_tvalid               "fir_dec m_axis_data_tvalid"
    /tb_chain/dut/u_sync/pabs             "ofdm_sync_sc |P| ~ max+min/2 (49 bit unsigned)"
    /tb_chain/dut/u_sync/qabs             "ofdm_sync_sc |Q| (lag L/2, 49 bit unsigned)"
    /tb_chain/dut/u_sync/R                "ofdm_sync_sc energy R over 2L (48 bit signed)"
    /tb_chain/dut/u_sync/above            "ofdm_sync_sc metric above threshold"
    /tb_chain/dut/u_sync/d1               "plateau start (sample index)"
    /tb_chain/dut/u_sync/d2               "plateau end (sample index)"
    /tb_chain/dut/u_sync/n0               "SC FFT window start (sample index)"
    /tb_chain/dut/u_sync/cfo_phase        "CFO phase from CORDIC translate (16 bit signed, 2^13 = pi)"
    /tb_chain/cart_re                     "ofdm_sync_sc m_axis_cart re (16 bit signed)"
    /tb_chain/cart_im                     "ofdm_sync_sc m_axis_cart im (16 bit signed)"
    /tb_chain/dut/cart_tvalid             "m_axis_cart tvalid"
    /tb_chain/dut/cart_tlast              "m_axis_cart tlast (every 128 samples)"
    /tb_chain/rot_re                      "cfo_rot output re (16 bit signed)"
    /tb_chain/rot_im                      "cfo_rot output im (16 bit signed)"
    /tb_chain/dut/rot_tvalid              "cfo_rot m_axis_dout tvalid"
    /tb_chain/dut/rot_tlast               "cfo_rot m_axis_dout tlast"
    /tb_chain/fft_re                      "fft128 output re (24 bit signed)"
    /tb_chain/fft_im                      "fft128 output im (24 bit signed)"
    /tb_chain/dut/fft_tvalid              "fft128 m_axis_data tvalid"
    /tb_chain/dut/fft_tlast               "fft128 m_axis_data tlast"
    /tb_chain/dut/fft_tuser               "fft128 xk_index (tuser, 8 bit)"
    /tb_chain/z_re                        "eq_mult output re = Re(Y conj H) (24 bit signed)"
    /tb_chain/z_im                        "eq_mult output im (24 bit signed)"
    /tb_chain/dut/z_tvalid                "eq_mult m_axis_dout tvalid"
    /tb_chain/dut/m_axis_bits_tdata       "ofdm_qpsk_demap output word (32 bit, LSB-first bits)"
    /tb_chain/dut/m_axis_bits_tvalid      "ofdm_qpsk_demap m_axis tvalid"
    /tb_chain/dut/m_axis_bits_tlast       "ofdm_qpsk_demap m_axis tlast (end of frame)"
}

# ---- run directory with a private copy of the snapshot ----
file delete -force $OD
file mkdir [file join $OD xsim.dir]
file copy -force [file join $XDIR xsim.dir $SNAP] [file join $OD xsim.dir]
foreach f [glob -nocomplain -directory $XDIR *.mif *.coe] { file copy -force $f $OD }
set fh [open [file join $OD tb_chain_args.txt] w]
puts $fh "vec $VD\nout $OD\nsp $SP\nmaxfr 1"; close $fh
set paths {}
foreach {p m} $SIGS { lappend paths $p }
set fh [open [file join $OD run.tcl] w]
puts $fh "open_vcd [list $VCD]"
puts $fh "set n 0"
puts $fh "foreach p [list $paths] {"
puts $fh "  if {\[catch {log_vcd \[get_objects \$p\]} e\]} { puts \"VCD_MISSING: \$p (\$e)\" } else { incr n }"
puts $fh "}"
puts $fh "puts \"VCD_SIGNALS: \$n\""
puts $fh "run all"
puts $fh "close_vcd"
puts $fh "quit"
close $fh
file delete -force $VCD
puts "running xsim ($CASE, 1 frame, SAMPLE_PERIOD $SP) ..."
lassign [sv_exec $OD [concat [sv_tool xsim] $SNAP -tclbatch run.tcl -log xsim.log]] rc out
set missing [sv_grep {^VCD_MISSING} $out]
foreach l [sv_grep {^(VCD_|t=|tb_chain|Failure|ERROR)} $out] { puts "  $l" }
if {![file exists $VCD]} { error "no VCD written (rc=$rc), see [file join $OD xsim.log]" }

# ---- signal list ----
set size [file size $VCD]
set fh [open [file join $VCD] r]; set hdr ""
while {[gets $fh ln] >= 0} { append hdr $ln "\n"; if {[string match {*$enddefinitions*} $ln]} break }
close $fh
set rh [open [file join $::SV_HERE results chain_vcd_signals.txt] w]
puts $rh "VCD of the integrated chain (real Xilinx IP): build/chain/tb_chain_frame0.vcd"
puts $rh "case $CASE (60 dB, -500 ppm), first frame (maxfr 1), SAMPLE_PERIOD $SP (100 MHz clock, timescale in the VCD header)"
puts $rh "generated by sim/vivado/dump_chain_vcd.tcl, [clock format [clock seconds] -format {%Y-%m-%d %H:%M}]"
puts $rh [format "VCD size: %d bytes (%.1f MB)" $size [expr {$size / 1048576.0}]]
puts $rh ""
puts $rh [format "%-40s %s" "signal path" "meaning"]
foreach {p m} $SIGS { puts $rh [format "%-40s %s" $p $m] }
if {[llength $missing]} { puts $rh "\nNOT IN VCD:"; foreach l $missing { puts $rh "  $l" } }
puts $rh "\nVCD header (\$var declarations):"
foreach ln [split $hdr "\n"] { if {[regexp {\$(var|scope|upscope|timescale)} $ln]} { puts $rh "  [string trim $ln]" } }
close $rh
puts [format "VCD: %s  %.1f MB, %d signals requested, %d missing, %s" $VCD [expr {$size / 1048576.0}] \
      [expr {[llength $SIGS] / 2}] [llength $missing] [sv_mmss [expr {[clock seconds] - $t0}]]]

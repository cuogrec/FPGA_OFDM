# =============================================================================
#  run_unit.tcl -- XSim unit testbenches of the custom RTL blocks
#     vivado -mode batch -source sim/vivado/run_unit.tcl
#  Optional: -tclargs <tb> [<tb> ...]   run only these testbenches
#
#  Steps: 1) python: vectors + bit-exact expected results (py/gen_unit_vectors.py)
#         2) xvlog (rtl/*.v + tb/*.v)  3) xelab -debug typical, one snapshot per tb
#         4) xsim -tclbatch: log all signals to <tb>.wdb, run, build <tb>.wcfg
#  Output: build/unit/<tb>.wdb, build/unit/*.vcd, wcfg/<tb>.wcfg,
#          results/unit_results.txt
# =============================================================================
source [file join [file dirname [info script]] common.tcl]
set t_start [clock seconds]

set ALL_TB {tb_i2s_ch_sel tb_sync_sc tb_eq_ctrl tb_qpsk_demap tb_axis_tap_pkt}
set TBS $ALL_TB
if {[info exists argv] && [llength $argv] > 0} { set TBS $argv }

set BDIR [file join $::SV_HERE build unit]
set WDIR [file join $::SV_HERE wcfg]
set RDIR [file join $::SV_HERE results]
file mkdir $BDIR $WDIR $RDIR
set rep [open [file join $RDIR unit_results.txt] w]
sv_log $rep "XSim unit testbenches  ([clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}], Vivado [version -short])"
sv_log $rep "python: [sv_python]"

# ---- 1. vectors -------------------------------------------------------------
lassign [sv_py $BDIR gen_unit_vectors.py [list vec 1 30 40 2] [file join $BDIR gen_unit_vectors.log]] rc out
sv_log $rep "\n== vectors: seed 1, SNR 30 dB, 40 ppm, 2 frames (sim/gen_vectors.py) =="
foreach l [sv_grep {frame|sync:|eq:} $out] { sv_log $rep "   $l" }
if {$rc} { sv_log $rep "ERROR: vector generation failed:\n$out"; close $rep; error "vector generation failed" }

# ---- 2. compile -------------------------------------------------------------
set rtl {}
foreach f {i2s_ch_sel axis_tap_pkt ofdm_sync_sc ofdm_eq_ctrl ofdm_qpsk_demap} { lappend rtl [file join $::SV_ROOT rtl $f.v] }
set tbs {}
foreach t $TBS { lappend tbs [file join $::SV_HERE tb $t.v] }
lassign [sv_exec $BDIR [concat [sv_tool xvlog] -sv $rtl $tbs]] rc out
if {$rc || [llength [sv_grep {^ERROR} $out]]} { sv_log $rep "ERROR: xvlog failed:\n$out"; close $rep; error "xvlog failed" }
foreach l [sv_grep {^WARNING} $out] { sv_log $rep "   xvlog: $l" }

# ---- 3/4. elaborate + simulate ------------------------------------------------
set summary {}
foreach t $TBS {
    sv_log $rep "\n== $t =="
    set t0 [clock seconds]
    lassign [sv_exec $BDIR [concat [sv_tool xelab] -debug typical -relax $t -s $t] [file join $BDIR ${t}_elab.log]] rc out
    if {$rc || [llength [sv_grep {^ERROR} $out]]} {
        sv_log $rep "ERROR: xelab failed:\n$out"; lappend summary [list $t FAIL "elaboration"]; continue
    }
    set wcfg [file join $WDIR $t.wcfg]
    set fh [open [file join $BDIR ${t}_run.tcl] w]
    puts $fh "log_wave -recursive *"
    puts $fh "run all"
    puts $fh "if {\[catch {"
    puts $fh "  source [list [file join $::SV_HERE waves wave_lib.tcl]]"
    puts $fh "  source [list [file join $::SV_HERE waves wave_$t.tcl]]"
    puts $fh "  wv_make cfg_$t [list $wcfg] \$WAVE"
    puts $fh "} e\]} { puts \"WAVE_ERR: \$e\" }"
    puts $fh "quit"
    close $fh
    lassign [sv_exec $BDIR [concat [sv_tool xsim] $t -tclbatch ${t}_run.tcl -wdb $t.wdb -log ${t}_sim.log]] rc out
    set res [sv_grep "RESULT $t:" $out]
    foreach l [sv_grep {^(t=|frame|frames|cart|phase|A words|B words|H mis|words|bit errors|input|LTF|ERROR|VCD|WAVE|soft|.*packet .* complete|.*gain=)} $out] {
        sv_log $rep "   $l"
    }
    if {[llength $res] == 0} {
        sv_log $rep "ERROR: no RESULT line (rc=$rc). Log tail:\n[join [lrange [split $out \n] end-30 end] \n]"
        lappend summary [list $t FAIL "no result"]
    } else {
        sv_log $rep "   [lindex $res 0]"
        lappend summary [list $t [expr {[string match "*PASS*" [lindex $res 0]] ? "PASS" : "FAIL"}] ""]
    }
    sv_log $rep "   wdb : [file join $BDIR $t.wdb]"
    sv_log $rep "   wcfg: $wcfg"
    foreach v [glob -nocomplain -directory $BDIR ${t}_*.vcd] { sv_log $rep "   vcd : $v  ([expr {[file size $v] / 1024}] kB)" }
    sv_log $rep "   time: [sv_mmss [expr {[clock seconds] - $t0}]]"
}

sv_log $rep "\n== SUMMARY =="
set nfail 0
foreach s $summary {
    lassign $s t r why
    sv_log $rep [format "   %-18s %s %s" $t $r $why]
    if {$r ne "PASS"} { incr nfail }
}
sv_log $rep "   total time [sv_mmss [expr {[clock seconds] - $t_start}]]"
sv_log $rep "\nOpen a waveform (from [file nativename $BDIR]):"
sv_log $rep "   xsim <tb> -gui -view ../../wcfg/<tb>.wcfg     (re-simulates the snapshot)"
sv_log $rep "   xsim -gui <tb>.wdb -view ../../wcfg/<tb>.wcfg  (opens the saved database)"
close $rep
if {$nfail} { puts "UNIT TESTS: $nfail FAILED" } else { puts "UNIT TESTS: ALL PASS" }

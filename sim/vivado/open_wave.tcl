# =============================================================================
#  open_wave.tcl -- open the waveform database + wave configuration of an xsim2 case in the Vivado GUI
#     vivado -mode gui -source sim/vivado/open_wave.tcl -tclargs <case>
#     (or sim\vivado\open_wave.bat <case>)
#  <case>: A1_tone A2_ofdm (part A), B*, C* (parts B / C; see README "xsim2"). Without a case: list them.
#  Needs build/xsim2/out/<case>/<case>.wdb (vivado -mode batch -source sim/vivado/run_xsim2.tcl -tclargs part <P>).
#  (The stand-alone "xsim -gui" crashes on this machine -- see README; the Vivado GUI works.)
# =============================================================================
set here [file normalize [file dirname [info script]]]
set out  [file join $here build xsim2 out]
set case [expr {[info exists argv] && [llength $argv] ? [lindex $argv 0] : ""}]
if {$case eq ""} {
    puts "open_wave.tcl: available cases:"
    foreach d [lsort [glob -nocomplain -type d -directory $out *]] {
        set c [file tail $d]
        if {[file exists [file join $d $c.wdb]]} { puts "  $c" }
    }
    return
}
set wdb [file join $out $case $case.wdb]
set wcfg [file join $here wcfg xsim2_$case.wcfg]
if {![file exists $wdb]} { error "missing $wdb -- run run_xsim2.tcl for this part first" }
open_wave_database $wdb
if {[file exists $wcfg]} { open_wave_config $wcfg } else { puts "WARNING: no $wcfg" }
if {[file exists [file join $out $case markers.txt]]} {
    puts "markers / zoom of $case (ns):"
    set fh [open [file join $out $case markers.txt] r]; puts [read $fh]; close $fh
}
puts "Zoom: the .wcfg sets the start time; drag (top-left -> bottom-right) over the window listed in the README,"
puts "then File > Export > Export Waveform... or a screenshot -> Images/xsim_gui_$case.png"

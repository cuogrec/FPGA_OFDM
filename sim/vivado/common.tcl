# =============================================================================
#  common.tcl -- helpers shared by run_unit.tcl and run_chain.tcl
#  (sourced inside "vivado -mode batch"; XILINX_VIVADO is set by vivado itself)
# =============================================================================
set ::SV_HERE [file normalize [file dirname [info script]]]
set ::SV_ROOT [file normalize $::SV_HERE/../..]
set ::SV_WIN  [expr {$::tcl_platform(platform) eq "windows"}]

proc sv_log {fh msg} { puts $msg; if {$fh ne ""} { puts $fh $msg; flush $fh } }

# full path of an XSim tool (xvlog / xvhdl / xelab / xsim)
proc sv_tool {name} {
    set bin [file join $::env(XILINX_VIVADO) bin]
    if {$::SV_WIN} { return [list cmd /c [file nativename [file join $bin $name.bat]]] }
    return [list [file join $bin $name]]
}

# python 3 with numpy/scipy: $OFDM_PY, else the interpreter shipped with Vivado
proc sv_python {} {
    if {[info exists ::env(OFDM_PY)]} { return $::env(OFDM_PY) }
    foreach p [list \
        [file join $::env(XILINX_VIVADO) tps win64 python-3.8.3 python.exe] \
        [file join $::env(XILINX_VIVADO) tps lnx64 python-3.8.3 bin python3]] {
        if {[file exists $p]} { return $p }
    }
    return python3
}

# run an external command in directory <dir>; stdin empty (a Tcl error inside
# xsim -tclbatch must not leave it waiting on the console); returns {rc output}
proc sv_exec {dir cmd {logfile ""}} {
    set old [pwd]; cd $dir
    foreach v {PYTHONHOME PYTHONPATH} { if {[info exists ::env($v)]} { unset ::env($v) } }
    set rc [catch {exec -ignorestderr {*}$cmd << "" 2>@1} out]
    cd $old
    if {$logfile ne ""} { set fh [open $logfile w]; puts $fh $out; close $fh }
    return [list $rc $out]
}

proc sv_py {dir script args {logfile ""}} {
    return [sv_exec $dir [concat [list [sv_python] [file join $::SV_HERE py $script]] $args] $logfile]
}

# grep helper
proc sv_grep {pattern text} {
    set r {}
    foreach ln [split $text "\n"] { if {[regexp -- $pattern $ln]} { lappend r $ln } }
    return $r
}

proc sv_mmss {sec} { return [format "%d min %02d s" [expr {$sec / 60}] [expr {$sec % 60}]] }

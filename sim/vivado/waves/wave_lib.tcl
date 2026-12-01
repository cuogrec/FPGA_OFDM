# =============================================================================
#  wave_lib.tcl -- sourced INSIDE xsim (batch) after the run: builds a wave
#  configuration from a compact spec, saves it as .wcfg and patches the XML so
#  that the selected signals are drawn as analog waveforms.
#
#  spec = list of groups: { "label" { {path radix style display_name} ... } }
#     radix : bin | hex | dec (signed) | unsigned | - (default)
#     style : analog | -        display_name : "" = keep the HDL name
# =============================================================================
proc wv_make {cfgname outfile spec} {
    set c [create_wave_config $cfgname]
    set analog {}
    set nok 0; set nbad 0
    foreach grp $spec {
        lassign $grp label sigs
        set g [add_wave_group -into $c $label]
        foreach s $sigs {
            lassign $s path radix style name
            set cmd [list add_wave -into $g]
            if {$radix ne "" && $radix ne "-"} { lappend cmd -radix $radix }
            lappend cmd $path
            if {[catch {set w [{*}$cmd]} e]} { puts "WAVE_WARN: $path : $e"; incr nbad; continue }
            incr nok
            if {$name ne "" && $name ne "-"} { catch {set_property display_name $name $w} }
            if {$style eq "analog"} { lappend analog $path }
        }
    }
    save_wave_config -object $c $outfile
    close_wave_config -force $c
    # ---- XML patch: analog style ----
    set fh [open $outfile r]; set x [read $fh]; close $fh
    foreach p $analog {
        set key "fp_name=\"$p\""
        set pos 0
        while {[set i [string first $key $x $pos]] >= 0} {
            set j [string first ">" $x $i]
            set ins "\n         <obj_property name=\"WaveformStyle\">STYLE_ANALOG</obj_property>\n         <obj_property name=\"CellHeight\">110</obj_property>"
            set x "[string range $x 0 $j]$ins[string range $x [expr {$j + 1}] end]"
            set pos [expr {$j + [string length $ins]}]
        }
    }
    set fh [open $outfile w]; puts -nonewline $fh $x; close $fh
    puts "WAVE_CFG: $outfile ($nok signals, $nbad missing, [llength $analog] analog)"
}

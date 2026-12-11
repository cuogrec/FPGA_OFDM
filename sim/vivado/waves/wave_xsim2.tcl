# =============================================================================
#  wave_xsim2.tcl -- sourced INSIDE xsim (batch) after the run (run_xsim2.tcl):
#  like wave_lib.tcl/wv_make, plus wave markers and a preset zoom window.
#
#  wv_make2 <cfgname> <outfile> <spec> <markers> <zoom>
#     spec    : { "group label" { {path radix style name} ... } } ...
#               radix bin|hex|dec (signed)|unsigned|-   style analog|-
#     markers : { {time_ns "label"} ... }   (wave markers, also listed in the README)
#     zoom    : {t0_ns t1_ns}  -> ZoomStartTime / ZoomEndTime / Cursor1Time in the .wcfg
#               (Vivado honours the start; README: drag-zoom to t1 if the end is ignored)
# =============================================================================
proc wv_make2 {cfgname outfile spec markers zoom} {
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
    set nm 0
    foreach m $markers {
        lassign $m t lbl
        if {[catch {add_wave_marker -into $c -name $lbl $t ns} e]} {
            if {[catch {add_wave_marker -into $c $t ns} e2]} { puts "WAVE_WARN: marker $t ns: $e2" } else { incr nm }
        } else { incr nm }
    }
    save_wave_config -object $c $outfile
    close_wave_config -force $c
    # ---- XML patch: analog style (+ auto Y range), zoom window ----
    set fh [open $outfile r]; set x [read $fh]; close $fh
    foreach p $analog {
        set key "fp_name=\"$p\""
        set pos 0
        while {[set i [string first $key $x $pos]] >= 0} {
            set j [string first ">" $x $i]
            set ins "\n         <obj_property name=\"WaveformStyle\">STYLE_ANALOG</obj_property>\n         <obj_property name=\"CellHeight\">90</obj_property>"
            set x "[string range $x 0 $j]$ins[string range $x [expr {$j + 1}] end]"
            set pos [expr {$j + [string length $ins]}]
        }
    }
    if {[llength $zoom] == 2} {
        lassign $zoom z0 z1
        set us0 [format "%.6f us" [expr {$z0 / 1000.0}]]
        set us1 [format "%.6f us" [expr {$z1 / 1000.0}]]
        regsub {<ZoomStartTime time="[^"]*">} $x "<ZoomStartTime time=\"$us0\">" x
        regsub {<ZoomEndTime time="[^"]*">}   $x "<ZoomEndTime time=\"$us1\">" x
        regsub {<Cursor1Time time="[^"]*">}   $x "<Cursor1Time time=\"$us0\">" x
    }
    set fh [open $outfile w]; puts -nonewline $fh $x; close $fh
    puts "WAVE_CFG: $outfile ($nok signals, $nbad missing, [llength $analog] analog, $nm markers, zoom $zoom)"
}

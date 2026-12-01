# =============================================================================
#  ip_from_bd.tcl -- create stand-alone IP cores whose configuration is read
#  directly from tcl/ofdm33_rx_bd.tcl (single source of truth, nothing copied by
#  hand).  The block-design script is NOT sourced and NOT modified: it is parsed
#  as text, every "mkip <ip> <inst>" and "cfg <inst> { k v ... }" is extracted.
#
#  bd_parse <file>                  -> dict inst -> {ip <name> cfg <kv-list>}
#  bd_create_ip <bd> <inst> <dir>   -> create_ip + apply CONFIG strictly.
#       Returns a list of problems (unknown CONFIG names, values rejected by the
#       IP, values that read back different).  The caller stops on any problem.
# =============================================================================

proc bd_parse {file} {
    set fh [open $file r]; set lines [split [read $fh] "\n"]; close $fh
    set res [dict create]
    set acc ""; set inblk 0
    foreach ln $lines {
        if {$inblk} {
            append acc "\n" $ln
            if {[info complete $acc]} {
                set inblk 0
                # acc = "cfg <inst> { ... }"
                set inst [lindex $acc 1]; set body [lindex $acc 2]
                if {![dict exists $res $inst]} { dict set res $inst [dict create ip "" cfg {}] }
                set old [dict get $res $inst cfg]
                dict set res $inst cfg [concat $old $body]
            }
            continue
        }
        if {[regexp {^\s*mkip\s+(\S+)\s+(\S+)\s*$} $ln -> ip inst]} {
            if {![dict exists $res $inst]} { dict set res $inst [dict create ip $ip cfg {}] } \
            else { dict set res $inst ip $ip }
        } elseif {[regexp {^\s*set\s+\S+\s+\[mkip\s+(\S+)\s+(\S+)\]} $ln -> ip inst]} {
            if {![dict exists $res $inst]} { dict set res $inst [dict create ip $ip cfg {}] } \
            else { dict set res $inst ip $ip }
        } elseif {[regexp {^\s*cfg\s+(\S+)\s+\{} $ln]} {
            set acc $ln; set inblk 1
            if {[info complete $acc]} {
                set inblk 0
                set inst [lindex $acc 1]; set body [lindex $acc 2]
                if {![dict exists $res $inst]} { dict set res $inst [dict create ip "" cfg {}] }
                dict set res $inst cfg [concat [dict get $res $inst cfg] $body]
            }
        }
    }
    return $res
}

# values compare: numbers numerically, strings case-insensitively, coefficient
# vectors element-wise numerically
proc _bd_same {a b} {
    set a [string trim $a]; set b [string trim $b]
    if {[string equal -nocase $a $b]} { return 1 }
    if {[string is double -strict $a] && [string is double -strict $b]} {
        return [expr {abs($a - $b) <= 1e-9 * (abs($a) + abs($b) + 1e-12)}]
    }
    set la [split $a ","]; set lb [split $b ","]
    if {[llength $la] > 1 && [llength $la] == [llength $lb]} {
        foreach x $la y $lb { if {![_bd_same $x $y]} { return 0 } }
        return 1
    }
    return 0
}

proc bd_create_ip {bd inst dir} {
    set problems {}
    set ip  [dict get $bd $inst ip]
    set kv  [dict get $bd $inst cfg]
    set defs [lsort -dictionary [get_ipdefs -all -quiet xilinx.com:ip:${ip}:*]]
    if {[llength $defs] == 0} { return [list "$inst: IP xilinx.com:ip:$ip not in catalog"] }
    set vlnv [lindex $defs end]
    set ver  [lindex [split $vlnv :] 3]
    create_ip -vlnv $vlnv -module_name $inst -dir $dir
    set obj  [get_ips $inst]
    set have [list_property $obj]
    set d {}
    foreach {k v} $kv {
        if {[lsearch -exact $have CONFIG.$k] < 0} {
            lappend problems "$inst ($vlnv): CONFIG.$k does not exist (block design 'cfg' skips it silently with INFO)"
        } else { lappend d CONFIG.$k $v }
    }
    if {[catch {set_property -dict $d $obj} err]} {
        lappend problems "$inst ($vlnv): set_property -dict failed: $err"
        foreach {k v} $d {
            if {[catch {set_property $k $v $obj} e2]} { lappend problems "$inst: $k = $v rejected: $e2" }
        }
    }
    # read back
    foreach {k v} $d {
        set rb [get_property $k $obj]
        if {![_bd_same $rb $v]} { lappend problems "$inst: $k requested '$v' but IP holds '$rb'" }
    }
    puts "INFO: IP $inst = $vlnv  ([expr {[llength $d]/2}] CONFIG values from ofdm33_rx_bd.tcl)"
    return $problems
}

# dump the full effective configuration of an IP (for the report)
proc bd_dump_ip {inst fh} {
    set obj [get_ips $inst]
    puts $fh "### $inst  [get_property IPDEF $obj]"
    foreach p [lsort [list_property $obj CONFIG.*]] {
        set v [get_property $p $obj]
        if {[string length $v] > 120} { set v "[string range $v 0 116]..." }
        puts $fh [format "  %-40s %s" $p $v]
    }
}

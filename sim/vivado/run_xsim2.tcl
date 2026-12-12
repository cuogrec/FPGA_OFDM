# =============================================================================
#  run_xsim2.tcl -- additional XSim cases for the thesis (docs/CLAUDE_TASK_XSIM2.md)
#     vivado -mode batch -source sim/vivado/run_xsim2.tcl -tclargs part A
#  -tclargs (key value or key=value):
#     part  A|B|C|all    A: DDC (tb_ddc_ip)  B: CORDIC (tb_cordic_ip)  C: Schmidl-Cox low SNR (tb_sync_lowsnr)
#     cases <a,b>        only these cases of the part (default all)
#     reuse 1            keep the project / IP / snapshots of the previous run (only rerun xsim)
#     fig 0|1            run py/fig_xsim2.py at the end (needs python with matplotlib: $OFDM_PYPLOT
#                        or "python" in PATH; default 1)
#
#  Steps per part: 1) vectors (py/xsim2_vec.py, Vivado python)
#                  2) project build/xsim2/proj: IP dds_lo mix fir_dec bb_split cfo_atan cfo_rot created with
#                     the CONFIG values parsed from tcl/ofdm33_rx_bd.tcl (ip_from_bd.tcl, STOPS on problems),
#                     rtl/ofdm_sync_sc.v, tb/<tb>.v; compile + elaborate (debug typical) -> <tb>_behav
#                  3) one xsim per case in build/xsim2/out/<case>: tb_args.txt, logs written by the tb,
#                     <case>.vcd (selected signals), <case>.wdb (all tb + DUT signals),
#                     wcfg/xsim2_<case>.wcfg (groups, radix, analog, markers, zoom)
#                  4) py/fig_xsim2.py <part> -> fig_thesis/*.png + results/xsim2_<part>.json/.txt
# =============================================================================
source [file join [file dirname [info script]] common.tcl]
source [file join $::SV_HERE ip_from_bd.tcl]
set t_start [clock seconds]

array set OPT {part A cases all reuse 0 fig 1}
if {[info exists argv]} {
    set av [string map {= " "} [join $argv " "]]
    foreach {k v} $av { if {[info exists OPT($k)]} { set OPT($k) $v } else { puts "WARNING: unknown option $k" } }
}
set BDIR [file join $::SV_HERE build xsim2]
set RDIR [file join $::SV_HERE results]
set WDIR [file join $::SV_HERE wcfg]
file mkdir $BDIR $RDIR $WDIR
set log [open [file join $BDIR run_xsim2_$OPT(part).log] w]
sv_log $log "run_xsim2: Vivado [version -short], part $OPT(part), cases $OPT(cases), reuse $OPT(reuse)"

# ---- case table -----------------------------------------------------------------------
#  name           part tb               vector-case   tb_args (key value ...)
set CASES {
    {A1_tone      A  tb_ddc_ip       A1_tone      {sp 16 lead 120}}
    {A2_ofdm      A  tb_ddc_ip       A2_ofdm      {sp 16 lead 1440}}
    {B1_atan      B  tb_cordic_ip    B1_atan      {mode atan gap 4}}
    {B2_p20       B  tb_cordic_ip    B2_p20       {mode rot gap 0}}
    {B2_m50       B  tb_cordic_ip    B2_m50       {mode rot gap 0}}
    {B3_p20       B  tb_sync_rot     B3_p20       {sp 16 thr 180 rmin 4000 nb_off 0}}
    {B3_m50       B  tb_sync_rot     B3_m50       {sp 16 thr 180 rmin 4000 nb_off 0}}
    {B3_m30       B  tb_sync_rot     B3_m30       {sp 16 thr 180 rmin 4000 nb_off 0}}
    {C1_25        C  tb_sync_rot     C1_25        {sp 16 thr 180 rmin 4000 nb_off 0}}
    {C1_15        C  tb_sync_rot     C1_15        {sp 16 thr 180 rmin 4000 nb_off 0}}
    {C1_10        C  tb_sync_rot     C1_10        {sp 16 thr 180 rmin 4000 nb_off 0}}
    {C1_05        C  tb_sync_rot     C1_05        {sp 16 thr 180 rmin 4000 nb_off 0}}
    {C2_noise     C  tb_sync_rot     C2_noise     {sp 16 thr 180 rmin 4000 nb_off 0}}
    {C3_rmin2000  C  tb_sync_rot     C3_15        {sp 16 thr 180 rmin 2000 nb_off 0}}
    {C3_rmin500   C  tb_sync_rot     C3_15        {sp 16 thr 180 rmin 500 nb_off 0}}
    {C4_nb_on     C  tb_sync_rot     C4_tone      {sp 16 thr 180 rmin 4000 nb_off 0}}
    {C4_nb_off    C  tb_sync_rot     C4_tone      {sp 16 thr 180 rmin 4000 nb_off 1}}
    {C5_thr180    C  tb_sync_rot     C5_06        {sp 16 thr 180 rmin 4000 nb_off 0}}
    {C5_thr150    C  tb_sync_rot     C5_06        {sp 16 thr 150 rmin 4000 nb_off 0}}
    {C5_thr128    C  tb_sync_rot     C5_06        {sp 16 thr 128 rmin 4000 nb_off 0}}
}
set sel {}
foreach c $CASES {
    lassign $c name part
    if {$OPT(part) ne "all" && $part ne $OPT(part)} { continue }
    if {$OPT(cases) ne "all" && [lsearch -exact [split $OPT(cases) ,] $name] < 0} { continue }
    lappend sel $c
}
if {![llength $sel]} { sv_log $log "no case selected"; close $log; error "no case" }
set TBS {}
foreach c $sel { set tb [lindex $c 2]; if {[lsearch -exact $TBS $tb] < 0} { lappend TBS $tb } }

# ---- 1. vectors ---------------------------------------------------------------------------
foreach c $sel {
    lassign $c name part tb vcase
    set vd [file join $BDIR vec $name]
    lassign [sv_py $BDIR xsim2_vec.py [list $vcase $vd]] rc out
    if {$rc} { sv_log $log "ERROR: vectors $name:\n$out"; close $log; error "vector generation failed" }
    foreach l [sv_grep {^case} $out] { sv_log $log "  $l" }
}

# ---- 2. project, IP, compile/elaborate -------------------------------------------------------
set PDIR [file join $BDIR proj]
set XDIR [file join $PDIR xsim2.sim sim_1 behav xsim]
set IP_INST {dds_lo mix fir_dec bb_split cfo_atan cfo_rot}
set ext [expr {$::SV_WIN ? ".bat" : ".sh"}]
set SNAP [file join $BDIR snap]                ;# snapshots are copied here (launch_simulation wipes $XDIR)
proc have_snap {tb} { global SNAP; return [file exists [file join $SNAP ${tb}_behav]] }
set need 0
foreach tb $TBS { if {!$OPT(reuse) || ![have_snap $tb]} { set need 1 } }
if {$need} {
    set t0 [clock seconds]
    if {![file exists [file join $PDIR xsim2.xpr]]} {
        create_project xsim2 $PDIR -part xczu7ev-ffvc1156-2-e -force
        set_property target_language Verilog [current_project]
        file mkdir [file join $PDIR ip]
        set bd [bd_parse [file join $::SV_ROOT tcl ofdm33_rx_bd.tcl]]
        set problems {}
        foreach i $IP_INST {
            if {![dict exists $bd $i]} { lappend problems "$i: not found in ofdm33_rx_bd.tcl"; continue }
            set problems [concat $problems [bd_create_ip $bd $i [file join $PDIR ip]]]
        }
        if {[llength $problems]} {
            foreach p $problems { sv_log $log "IP PROBLEM: $p" }
            close $log; error "IP configuration problems -- STOPPED"
        }
        sv_log $log "IP: all CONFIG names of $IP_INST valid and read back identical"
        set fh [open [file join $BDIR xsim2_ip_config.txt] w]
        foreach i $IP_INST { bd_dump_ip $i $fh; puts $fh "" }
        close $fh
        generate_target {simulation} [get_ips]
        add_files -norecurse [file join $::SV_ROOT rtl ofdm_sync_sc.v]
        set_property -name {xsim.elaborate.debug_level} -value {typical} -objects [get_filesets sim_1]
    } else {
        open_project [file join $PDIR xsim2.xpr]
    }
    foreach tb $TBS {
        if {$OPT(reuse) && [have_snap $tb]} { continue }
        set f [file join $::SV_HERE tb $tb.v]
        if {![llength [get_files -quiet -of_objects [get_filesets sim_1] $f]]} { add_files -fileset sim_1 -norecurse $f }
        set_property top $tb [get_filesets sim_1]
        set_property top_lib xil_defaultlib [get_filesets sim_1]
        update_compile_order -fileset sim_1
        if {[catch {launch_simulation -simset sim_1 -mode behavioral -scripts_only} e]} {
            sv_log $log "WARNING: launch_simulation failed ($e) -- retrying"; after 5000
            launch_simulation -simset sim_1 -mode behavioral -scripts_only
        }
        foreach step {compile elaborate} {
            set cmd [expr {$::SV_WIN ? [list cmd /c [file nativename [file join $XDIR $step$ext]]] : [list bash ./$step$ext]}]
            lassign [sv_exec $XDIR $cmd [file join $BDIR ${tb}_$step.log]] rc out
            if {$rc || [llength [sv_grep {^ERROR} $out]]} {
                sv_log $log "ERROR in $step ($tb):\n[join [sv_grep {ERROR} $out] \n]"; close $log; error "$step failed"
            }
        }
        file mkdir $SNAP
        file delete -force [file join $SNAP ${tb}_behav]
        file copy -force [file join $XDIR xsim.dir ${tb}_behav] $SNAP
        foreach f [glob -nocomplain -directory $XDIR *.mif *.coe] { file copy -force $f $SNAP }
        sv_log $log "compile + elaborate OK: snapshot ${tb}_behav"
    }
    close_project
    sv_log $log "project / IP / compile: [sv_mmss [expr {[clock seconds] - $t0}]]"
} else { sv_log $log "reuse: snapshots in $SNAP" }

# ---- 3. simulate -------------------------------------------------------------------------------
proc run_case {name tb targs} {
    global SNAP BDIR WDIR log
    set od [file join $BDIR out $name]
    file delete -force $od; file mkdir $od
    foreach f [glob -nocomplain -directory $SNAP *.mif *.coe] { file copy -force $f $od }
    set fh [open [file join $od tb_args.txt] w]
    puts $fh "vec [file join $BDIR vec $name]"; puts $fh "out $od"
    foreach {k v} $targs { puts $fh "$k $v" }
    # true n0 of the vector (marker "n0 that"), from meta.json written by xsim2_vec.py
    set mf [file join $BDIR vec $name meta.json]
    if {[file exists $mf]} {
        set mh [open $mf r]; set mj [read $mh]; close $mh
        if {[regexp {"n0_true":\s*(\d+)} $mj -> n0t]} { puts $fh "n0ref $n0t" }
    }
    close $fh
    set fh [open [file join $od run.tcl] w]
    puts $fh "source [list [file join $::SV_HERE waves wave_xsim2.tcl]]"
    puts $fh "source [list [file join $::SV_HERE waves wave_$tb.tcl]]"
    puts $fh "foreach s \$LOGW { catch {log_wave \[get_objects \$s\]} }"
    puts $fh "open_vcd [list $name.vcd]"
    puts $fh "foreach s \$VCD { if {\[catch {log_vcd \[get_objects \$s\]} e\]} { puts \"VCD_WARN: \$s \$e\" } }"
    puts $fh "set t0 \[clock seconds\]"
    puts $fh "run all"
    puts $fh "close_vcd"
    puts $fh "set MK {}"
    puts $fh "foreach m \$MARK { lassign \$m sig lbl; if {!\[catch {get_value -radix unsigned \$sig} v\] && \$v > 0} { lappend MK \[list \$v \$lbl\] } }"
    puts $fh "set ZM {}"
    puts $fh "if {\[llength \$ZOOM\] == 3} { lassign \$ZOOM zs d0 d1; if {!\[catch {get_value -radix unsigned \$zs} v\]} { set ZM \[list \[expr {max(0, \$v + \$d0)}\] \[expr {\$v + \$d1}\]\] } }"
    puts $fh "if {\[catch {wv_make2 cfg_$name [list [file join $WDIR xsim2_$name.wcfg]] \$WAVE \$MK \$ZM} e\]} { puts \"WAVE_ERR: \$e\" }"
    puts $fh "set f \[open markers.txt w\]; foreach m \$MK { puts \$f \$m }; puts \$f \"zoom \$ZM\"; close \$f"
    puts $fh "set f \[open done.txt w\]; puts \$f \[expr {\[clock seconds\] - \$t0}\]; close \$f"
    puts $fh "quit"
    close $fh
    file mkdir [file join $od xsim.dir]
    file copy -force [file join $SNAP ${tb}_behav] [file join $od xsim.dir]
    set t0 [clock seconds]
    lassign [sv_exec $od [concat [sv_tool xsim] ${tb}_behav -tclbatch run.tcl -wdb $name.wdb -log xsim.log]] rc out
    set el [expr {[clock seconds] - $t0}]
    set fh [open [file join $od runtime.txt] w]; puts $fh $el; close $fh
    foreach l [sv_grep {^(RESULT|WAVE|VCD_WARN|Failure|FATAL|ERROR)} $out] { sv_log $log "    $l" }
    file delete -force [file join $od xsim.dir]
    sv_log $log "  $name: xsim [sv_mmss $el] [expr {[file exists [file join $od done.txt]] ? "" : "-- NOT FINISHED (see $od/xsim.log)"}]"
}
set t_sim [clock seconds]
foreach c $sel {
    lassign $c name part tb vcase targs
    run_case $name $tb $targs
}
sv_log $log "simulation: [sv_mmss [expr {[clock seconds] - $t_sim}]]"

# ---- 4. figures + checks ------------------------------------------------------------------------
if {$OPT(fig)} {
    set py [expr {[info exists ::env(OFDM_PYPLOT)] ? $::env(OFDM_PYPLOT) : "python"}]
    set names {}
    foreach c $sel { lappend names [lindex $c 0] }
    lassign [sv_exec $::SV_HERE [list $py [file join $::SV_HERE py fig_xsim2.py] $OPT(part) [join $names ,]] \
             [file join $BDIR fig_$OPT(part).log]] rc out
    sv_log $log $out
    if {$rc} { sv_log $log "WARNING: fig_xsim2.py failed (python with matplotlib needed: set OFDM_PYPLOT) -- rerun:\n  python sim/vivado/py/fig_xsim2.py $OPT(part)" }
}
sv_log $log "total time [sv_mmss [expr {[clock seconds] - $t_start}]]"
close $log

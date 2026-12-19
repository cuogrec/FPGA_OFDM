# =============================================================================
#  run_chain.tcl -- integrated XSim simulation with the REAL Xilinx IP
#     vivado -mode batch -source sim/vivado/run_chain.tcl
#  Optional -tclargs (key=value or key value):
#     sp <n>        SAMPLE_PERIOD = 100 MHz clocks between two ADC samples (default 6,
#                   real time 1041.7). XSim runs this chain at ~1.7k clocks/s, so
#                   sp=100 costs ~75 min per case (see README). The DSP chain is purely
#                   data-driven: results do not depend on sp, and everything after the
#                   last sample of a frame is clock-bound (latency in clocks is the same).
#     frames <n>    frames per case (default 2)
#     cases <a,b>   run only these cases (default all)
#     wave 0|1      case 1 runs on the debug snapshot and saves build/chain/tb_chain_wave.wdb
#                   + wcfg/tb_chain.wcfg (default 1)
#     jobs <n>      max parallel xsim processes (default 6)
#     reuse 1       reuse the compiled snapshots of the previous run (skip IP/compile)
#     soft 0|1|both soft_en of ofdm_qpsk_demap (rev 5). both (default): every case runs twice,
#                   hard in build/chain/out/<case>, soft in build/chain/out/<case>_soft;
#                   py/check_soft_chain.py -> results/chain_soft_results.txt
#
#  Steps: 1) python: ADC vectors per case (sim/gen_vectors.py, unchanged)
#         2) project build/chain/proj: IP cores created with the CONFIG values parsed
#            from tcl/ofdm33_rx_bd.tcl (ip_from_bd.tcl) -- STOPS on any invalid name
#         3) rtl/*.v + tb/chain_top.v + tb/tb_chain.v; launch_simulation -scripts_only;
#            compile; elaborate tb_chain_behav (debug typical) + tb_chain_fast (no debug)
#         4) one xsim per case, in parallel, each in build/chain/out/<case>
#         5) py/check_vivado.py -> results/chain_results.txt
# =============================================================================
source [file join [file dirname [info script]] common.tcl]
source [file join $::SV_HERE ip_from_bd.tcl]
set t_start [clock seconds]

# ---- options ----------------------------------------------------------------
array set OPT {sp 6 frames 2 cases all wave 1 jobs 6 reuse 0 soft both}
if {[info exists argv]} {          # cmd.exe drops the "=" of -tclargs -> accept both forms
    set av [string map {= " "} [join $argv " "]]
    foreach {k v} $av { if {[info exists OPT($k)]} { set OPT($k) $v } else { puts "WARNING: unknown option $k" } }
}
#           name               seed  SNR    ppm
set CASES {
    {c1_60dB_m500ppm   1   60   -500}
    {c2_30dB_p300ppm   1   30    300}
    {c3_25dB_p40ppm    1   25     40}
    {c4_20dB_p100ppm   1   20    100}
    {c5_15dB_p40ppm    1   15     40}
}
if {$OPT(cases) ne "all"} {
    set sel [split $OPT(cases) ,]; set c2 {}
    foreach c $CASES { if {[lsearch -exact $sel [lindex $c 0]] >= 0} { lappend c2 $c } }
    set CASES $c2
}
set IP_INST {dds_lo mix fir_dec bb_split cfo_atan cfo_rot fft128 eq_mult}

set BDIR [file join $::SV_HERE build chain]
set RDIR [file join $::SV_HERE results]
set WDIR [file join $::SV_HERE wcfg]
file mkdir $BDIR $RDIR $WDIR
set log [open [file join $BDIR run_chain.log] w]
sv_log $log "run_chain: Vivado [version -short], SAMPLE_PERIOD=$OPT(sp), frames=$OPT(frames), cases=[llength $CASES], wave=$OPT(wave)"

# ---- 1. vectors ---------------------------------------------------------------
foreach c $CASES {
    lassign $c name seed snr ppm
    set vd [file join $BDIR vec $name]
    lassign [sv_py $BDIR gen_chain_vectors.py [list $vd $seed $snr $ppm $OPT(frames)]] rc out
    if {$rc} { sv_log $log "ERROR: vectors $name:\n$out"; close $log; error "vector generation failed" }
    foreach l [sv_grep {^case} $out] { sv_log $log "  $l" }
}

# ---- 2/3. project, IP, compile -------------------------------------------------
set PDIR [file join $BDIR proj]
set XDIR [file join $PDIR sim_chain.sim sim_1 behav xsim]
if {!$OPT(reuse) || ![file exists [file join $XDIR xsim.dir tb_chain_fast]]} {
    set t0 [clock seconds]
    if {[catch {file delete -force $PDIR} e]} { sv_log $log "WARNING: cannot delete old project ($e)" }
    create_project sim_chain $PDIR -part xczu7ev-ffvc1156-2-e -force
    set_property target_language Verilog [current_project]
    file mkdir [file join $PDIR ip]
    set bd [bd_parse [file join $::SV_ROOT tcl ofdm33_rx_bd.tcl]]
    set problems {}
    foreach i $IP_INST {
        if {![dict exists $bd $i]} { lappend problems "$i: not found in ofdm33_rx_bd.tcl"; continue }
        set problems [concat $problems [bd_create_ip $bd $i [file join $PDIR ip]]]
    }
    set fh [open [file join $RDIR chain_ip_config.txt] w]
    puts $fh "Effective IP configuration (CONFIG values parsed from tcl/ofdm33_rx_bd.tcl), Vivado [version -short]\n"
    foreach i $IP_INST { if {[llength [get_ips -quiet $i]]} { bd_dump_ip $i $fh; puts $fh "" } }
    close $fh
    if {[llength $problems]} {
        set fh [open [file join $RDIR chain_STOPPED_ip_problems.txt] w]
        foreach p $problems { puts $fh $p; sv_log $log "IP PROBLEM: $p" }
        close $fh; close $log
        error "IP configuration problems -- STOPPED (see results/chain_STOPPED_ip_problems.txt)"
    }
    sv_log $log "IP: all CONFIG names of $IP_INST valid and read back identical"
    generate_target {simulation} [get_ips]
    set rtl {}
    foreach f {i2s_ch_sel axis_tap_pkt ofdm_sync_sc ofdm_eq_ctrl ofdm_qpsk_demap} { lappend rtl [file join $::SV_ROOT rtl $f.v] }
    add_files -norecurse [concat $rtl [list [file join $::SV_HERE tb chain_top.v]]]
    add_files -fileset sim_1 -norecurse [file join $::SV_HERE tb tb_chain.v]
    set_property file_type SystemVerilog [get_files tb_chain.v]
    set_property top chain_top [get_filesets sources_1]
    set_property top tb_chain [get_filesets sim_1]
    set_property top_lib xil_defaultlib [get_filesets sim_1]
    set_property -name {xsim.elaborate.debug_level} -value {typical} -objects [get_filesets sim_1]
    update_compile_order -fileset sources_1
    update_compile_order -fileset sim_1
    # (retry once: on Windows the freshly re-created run directory is sometimes not readable yet)
    if {[catch {launch_simulation -simset sim_1 -mode behavioral -scripts_only} e]} {
        sv_log $log "WARNING: launch_simulation failed ($e) -- retrying"
        after 5000
        launch_simulation -simset sim_1 -mode behavioral -scripts_only
    }
    set ext [expr {$::SV_WIN ? ".bat" : ".sh"}]
    foreach step {compile elaborate} {
        set cmd [expr {$::SV_WIN ? [list cmd /c [file nativename [file join $XDIR $step$ext]]] : [list bash ./$step$ext]}]
        lassign [sv_exec $XDIR $cmd [file join $BDIR $step.log]] rc out
        if {$rc || [llength [sv_grep {^ERROR} $out]]} {
            sv_log $log "ERROR in $step:\n[join [sv_grep {ERROR} $out] \n]"; close $log; error "$step failed"
        }
        sv_log $log "$step OK (snapshot tb_chain_behav, debug typical)"
    }
    # second snapshot without debug information for the result runs
    set fh [open [file join $XDIR elaborate$ext] r]; set eb [read $fh]; close $fh
    set libs {}
    foreach {- l} [regexp -all -inline -- {-L\s+(\S+)} $eb] { if {[lsearch -exact $libs $l] < 0} { lappend libs $l } }
    set xa [list --incr --relax --debug off --mt 2]
    foreach l $libs { lappend xa -L $l }
    lappend xa --snapshot tb_chain_fast xil_defaultlib.tb_chain xil_defaultlib.glbl
    lassign [sv_exec $XDIR [concat [sv_tool xelab] $xa] [file join $BDIR elaborate_fast.log]] rc out
    if {$rc || [llength [sv_grep {^ERROR} $out]]} { sv_log $log "ERROR in fast elaborate:\n$out"; close $log; error "elaborate failed" }
    sv_log $log "elaborate OK (snapshot tb_chain_fast, debug off)"
    close_project
    sv_log $log "project + IP + compile: [sv_mmss [expr {[clock seconds] - $t0}]]"
} else { sv_log $log "reuse: compiled snapshots in $XDIR" }

# ---- 4. simulate: one xsim process per case, in parallel --------------------------------
proc launch_run {name snap vd od sp maxfr wdb wcfg {soft 0}} {
    global XDIR
    file mkdir $od
    foreach f [glob -nocomplain -directory $XDIR *.mif *.coe] { file copy -force $f $od }
    foreach f {done.txt summary.txt words_out.txt} { file delete -force [file join $od $f] }
    set fh [open [file join $od tb_chain_args.txt] w]
    puts $fh "vec $vd\nout $od\nsp $sp\nmaxfr $maxfr\nsoft $soft"; close $fh
    set fh [open [file join $od run.tcl] w]
    if {$wdb ne ""} {
        foreach s {/tb_chain/* /tb_chain/dut/* /tb_chain/dut/u_sync/* /tb_chain/dut/u_eq/* /tb_chain/dut/u_demap/* /tb_chain/dut/u_chsel/*} {
            puts $fh "catch {log_wave \[get_objects $s\]}"
        }
    }
    puts $fh "set t0 \[clock seconds\]"
    puts $fh "run all"
    if {$wcfg ne ""} {
        puts $fh "if {\[catch {"
        puts $fh "  source [list [file join $::SV_HERE waves wave_lib.tcl]]"
        puts $fh "  source [list [file join $::SV_HERE waves wave_tb_chain.tcl]]"
        puts $fh "  wv_make cfg_chain [list $wcfg] \$WAVE"
        puts $fh "} e\]} { puts \"WAVE_ERR: \$e\" }"
    }
    puts $fh "set f \[open done.txt w\]; puts \$f \[expr {\[clock seconds\] - \$t0}\]; close \$f"
    puts $fh "quit"
    close $fh
    # private copy of the snapshot (30 MB): xsim cannot load the .dbg of a snapshot
    # outside its run directory (-xsimdir fails), and parallel runs need separate dirs
    file delete -force [file join $od xsim.dir]
    file mkdir [file join $od xsim.dir]
    file copy -force [file join $XDIR xsim.dir $snap] [file join $od xsim.dir]
    set cmd [concat [sv_tool xsim] $snap -tclbatch run.tcl -log xsim.log]
    if {$wdb ne ""} { lappend cmd -wdb $wdb }
    set old [pwd]; cd $od
    set pid [exec -ignorestderr {*}$cmd << "" > [file join $od stdout.txt] 2>@1 &]
    cd $old
    return $pid
}
proc pid_alive {pid} {
    if {$::SV_WIN} {
        catch {exec tasklist /FI "PID eq $pid" /NH} r
        return [regexp "\\m$pid\\M" $r]
    }
    return [expr {![catch {exec kill -0 $pid}]}]
}

set runs {}
set first 1
set do_hard [expr {$OPT(soft) ne "1"}]
set do_soft [expr {$OPT(soft) ne "0"}]
foreach c $CASES {
    set name [lindex $c 0]
    if {$do_hard} {
        if {$OPT(wave) && $first} {
            lappend runs [list $name tb_chain_behav [file join $BDIR vec $name] [file join $BDIR out $name] 0                           [file join $BDIR tb_chain_wave.wdb] [file join $WDIR tb_chain.wcfg] 0]
        } else {
            lappend runs [list $name tb_chain_fast [file join $BDIR vec $name] [file join $BDIR out $name] 0 "" "" 0]
        }
        set first 0
    }
    if {$do_soft} {
        lappend runs [list ${name}_soft tb_chain_fast [file join $BDIR vec $name] [file join $BDIR out ${name}_soft] 0 "" "" 1]
    }
}
set t_sim [clock seconds]
set pending $runs; set active {}; set finished {}
while {[llength $pending] || [llength $active]} {
    while {[llength $pending] && [llength $active] < $OPT(jobs)} {
        lassign [lindex $pending 0] name snap vd od maxfr wdb wcfg soft
        set pending [lrange $pending 1 end]
        set pid [launch_run $name $snap $vd $od $OPT(sp) $maxfr $wdb $wcfg $soft]
        lappend active [list $name $pid $od [clock seconds]]
        sv_log $log "  started $name ($snap, pid $pid)"
    }
    after 5000
    set still {}
    foreach a $active {
        lassign $a name pid od ts
        if {[pid_alive $pid]} {
            if {[clock seconds] - $ts > 3600} { sv_log $log "  TIMEOUT $name"; catch {exec taskkill /F /T /PID $pid} } \
            else { lappend still $a; continue }
        }
        set el [expr {[clock seconds] - $ts}]
        set ok [file exists [file join $od summary.txt]]
        sv_log $log "  finished $name in [sv_mmss $el] [expr {$ok ? "" : "-- NO summary.txt (see $od/xsim.log)"}]"
        set fh [open [file join $od runtime.txt] w]; puts $fh $el; close $fh
        if {[file exists [file join $od xsim.log]]} {
            set fh [open [file join $od xsim.log] r]; set xl [read $fh]; close $fh
            foreach l [sv_grep {^(t=|tb_chain|RESULT|WAVE|Failure|FATAL|ERROR)} $xl] { sv_log $log "    $l" }
        }
        lappend finished $name
    }
    set active $still
}
sv_log $log "simulation (parallel, jobs=$OPT(jobs)): [sv_mmss [expr {[clock seconds] - $t_sim}]]"

# ---- 5. check -------------------------------------------------------------------------
set names {}
foreach c $CASES { lappend names [lindex $c 0] }
if {$do_hard} {
    lassign [sv_py $BDIR check_vivado.py [concat [list $BDIR [file join $RDIR chain_results.txt] [file join $PDIR ip fir_dec fir_dec.mif]] $names]] rc out
    sv_log $log $out
    if {$rc} { sv_log $log "ERROR: check_vivado.py failed" }
}
if {$do_soft} {
    lassign [sv_py $BDIR check_soft_chain.py [concat [list $BDIR [file join $RDIR chain_soft_results.txt] $do_hard] $names]] rc out
    sv_log $log $out
    if {$rc} { sv_log $log "ERROR: check_soft_chain.py failed" }
}

# GUI helper: args file in the xsim directory (case 1, first frame) for "xsim tb_chain_behav -gui"
set fh [open [file join $XDIR tb_chain_args.txt] w]
puts $fh "vec [file join $BDIR vec [lindex [lindex $CASES 0] 0]]\nout [file join $BDIR out gui]\nsp $OPT(sp)\nmaxfr 1"; close $fh
file mkdir [file join $BDIR out gui]
sv_log $log "total time [sv_mmss [expr {[clock seconds] - $t_start}]]"
sv_log $log "results: [file join $RDIR chain_results.txt]"
sv_log $log "wcfg   : [file join $WDIR tb_chain.wcfg]"
sv_log $log "wdb    : [file join $BDIR tb_chain_wave.wdb]"
sv_log $log "GUI    : cd [file nativename $XDIR] ; xsim -gui [file nativename [file join $BDIR tb_chain_wave.wdb]] -view [file nativename [file join $WDIR tb_chain.wcfg]]"
close $log

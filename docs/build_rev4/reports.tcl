# reports.tcl -- bao cao cho bitstream rev 4 + so do khoi (phan A4, B)
set root C:/Users/npcuo/Documents/ofdm33
set out  $root/docs/build_rev4
open_project $root/vivado/ofdm33_rx/ofdm33_rx.xpr
open_run impl_1
report_utilization -file $out/utilization.txt
report_utilization -hierarchical -hierarchical_depth 3 -file $out/utilization_hier.txt
report_timing_summary -max_paths 10 -file $out/timing_summary.txt
report_power -file $out/power.txt
report_clock_utilization -file $out/clock_utilization.txt
close_design
open_bd_design [get_files ofdm33_rx_bd.bd]
foreach c {sl_nboff sl_ltf} { puts "BDCELL $c [llength [get_bd_cells -quiet $c]]" }
foreach p {u_sync/nb_off u_sync/ltf_rep u_eq/ltf_rep} {
    set pin [get_bd_pins -quiet $p]
    set net [get_bd_nets -quiet -of_objects $pin]
    set drv [get_bd_pins -quiet -of_objects $net -filter {DIR == O}]
    puts "BDPIN $p net=$net driver=$drv"
}
set pdf C:/Users/npcuo/OneDrive/Desktop/DATN_LATEX/Images/block_design_vivado_new.pdf
if {[file exists $pdf]} { puts "PDF_EXISTS $pdf -- not overwritten"; } else {
    write_bd_layout -format pdf -orientation landscape $pdf
    puts "PDF_WRITTEN $pdf"
}

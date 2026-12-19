# reports.tcl -- bao cao cho bitstream rev 5 (soft_en, nhanh soft, pha B)
#   vivado -mode batch -source docs/build_rev5/reports.tcl
set root C:/Users/npcuo/Documents/ofdm33
set out  $root/docs/build_rev5
open_project $root/vivado/ofdm33_rx_rev5/ofdm33_rx_rev5.xpr
open_run impl_1
report_utilization -file $out/utilization.txt
report_utilization -hierarchical -hierarchical_depth 3 -file $out/utilization_hier.txt
report_timing_summary -max_paths 10 -file $out/timing_summary.txt
report_timing -to [get_cells -hier -filter {NAME =~ "*u_demap/*" && IS_SEQUENTIAL}] -max_paths 5 -file $out/timing_demap.txt
report_power -file $out/power.txt
report_clock_utilization -file $out/clock_utilization.txt
close_design
open_bd_design [get_files ofdm33_rx_bd.bd]
foreach c {sl_soft sl_nboff sl_ltf} { puts "BDCELL $c [llength [get_bd_cells -quiet $c]] [get_property -quiet CONFIG.DIN_FROM [get_bd_cells -quiet $c]]:[get_property -quiet CONFIG.DIN_TO [get_bd_cells -quiet $c]]" }
foreach p {u_demap/soft_en u_sync/rmin u_sync/nb_off u_sync/ltf_rep u_eq/ltf_rep} {
    set pin [get_bd_pins -quiet $p]
    set net [get_bd_nets -quiet -of_objects $pin]
    set drv [get_bd_pins -quiet -of_objects $net -filter {DIR == O}]
    puts "BDPIN $p net=$net driver=$drv"
}
puts "DEMAP_PARAM SOFT_SH=[get_property -quiet CONFIG.SOFT_SH [get_bd_cells u_demap]]"

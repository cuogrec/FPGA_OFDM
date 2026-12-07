# run_on_board.tcl: nap bitstream + FSBL + app len ZCU104 qua JTAG, khong can Vitis IDE.
# Lap lai dung chuoi lenh ma Vitis IDE 2024.2 da chay cho echo_test (lay tu ide_verbose.log).
#
#   C:\Xilinx2\Vitis\2024.2\bin\xsdb.bat run_on_board.tcl [ten_app]
# ten_app mac dinh: ofdm33_eth  (hoac echo_test)

set APP [expr {[llength $argv] > 0 ? [lindex $argv 0] : "ofdm33_eth"}]
set WS   C:/Users/npcuo/Documents/ofdm33_eth_ws
set EXP  $WS/zcu104_eth_plat/export/zcu104_eth_plat
set BIT  $EXP/hw/sdt/ofdm33_rx_bd_wrapper.bit
set XSA  $EXP/hw/ofdm33_rx_bd_wrapper.xsa
set FSBL $EXP/sw/boot/fsbl.elf
set ELF  $WS/$APP/build/$APP.elf

foreach f [list $BIT $XSA $FSBL $ELF] {
    if {![file exists $f]} { puts "LOI: khong thay $f"; exit 1 }
}
puts "app: $ELF"

# hw_server cua Vitis IDE neu dang chay, khong thi tu khoi dong
if {[catch {connect -url tcp:127.0.0.1:3121}]} { connect }
source C:/Xilinx2/Vitis/2024.2/scripts/vitis/util/zynqmp_utils.tcl

targets -set -nocase -filter {name =~ "APU*"}
rst -system
after 3000

# FPGA (PL) tren JTAG: dung bo loc Vitis IDE da dung cho bo nay, khong duoc thi chon "PS TAP"
if {[catch {targets -set -filter {jtag_cable_name =~ "Xilinx HW-Z1-ZCU104 FT4232H 57549A" && level==0 && jtag_device_ctx=="jsn-HW-Z1-ZCU104 FT4232H-57549A-14730093-0"}}]} {
    targets -set -nocase -filter {name =~ "PS TAP"}
}
fpga -file $BIT
puts "bitstream OK"

targets -set -nocase -filter {name =~ "PSU*"}
catch {disable_pmu_gate}
targets -set -nocase -filter {name =~ "APU*"}
loadhw -hw $XSA -mem-ranges [list {0x80000000 0xbfffffff} {0x400000000 0x5ffffffff} {0x1000000000 0x7fffffffff}]
configparams force-mem-access 1

targets -set -nocase -filter {name =~ "*A53*#0"}
rst -processor
dow $FSBL
set bp [bpadd -addr &XFsbl_Exit]
con -block -timeout 60
bpremove $bp
puts "FSBL OK"

targets -set -nocase -filter {name =~ "*A53*#0"}
rst -processor
dow $ELF
configparams force-mem-access 0
con
puts "RUN_OK $APP"
disconnect
exit

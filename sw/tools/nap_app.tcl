# nap_app.tcl: nap bitstream rev 5 + FSBL + app len ZCU104 qua JTAG, khong can mo Vitis.
#   sw\tools\nap_app.bat               nap build_soft\ofdm33_app_rev44.elf
#   sw\tools\nap_app.bat <file.elf>    nap ELF khac
# Can: SW6 o JTAG, cap J164, bo da bat nguon. Mo Tera Term TRUOC khi nap de thay dong chao cua app.
# Chuoi lenh lay tu eth/vitis/run_on_board.tcl (nhanh eth-lwip), da chay tren bo nay ngay 04/12/2026.

set ROOT [file normalize [file join [file dirname [file normalize [info script]]] .. ..]]
set ELF  [expr {[llength $argv] > 0 ? [file normalize [lindex $argv 0]] : "$ROOT/build_soft/ofdm33_app_rev44.elf"}]
set BIT  $ROOT/build_soft/ofdm33_rx_rev5.bit
set XSA  $ROOT/build_soft/ofdm33_rx_rev5.xsa
set FSBL C:/vitis_ws5/ofdm33_plat_r5/export/ofdm33_plat_r5/sw/boot/fsbl.elf
set UTIL C:/Xilinx2/Vitis/2024.2/scripts/vitis/util/zynqmp_utils.tcl

foreach f [list $BIT $XSA $FSBL $ELF $UTIL] {
    if {![file exists $f]} { puts "LOI: khong thay $f"; exit 1 }
}
puts "app      : $ELF"
puts "bitstream: $BIT"

# hw_server cua Vitis neu dang chay, khong thi tu khoi dong
if {[catch {connect -url tcp:127.0.0.1:3121}]} { connect }
source $UTIL

# cho JTAG liet ke xong, toi da khoang 15 s (dem theo dong ho: khi khong co bo, moi lan targets -set tu cho 3 s)
set thay 0
set het [expr {[clock seconds] + 15}]
while {!$thay && [clock seconds] < $het} {
    if {[catch {targets -set -nocase -filter {name =~ "APU*"}}]} { after 500 } else { set thay 1 }
}
if {!$thay} { puts "LOI: khong thay bo. Kiem nguon, SW6 o JTAG, cap J164, driver cap."; exit 2 }
rst -system
after 3000

# PL tren JTAG: bo loc cua dung bo nay; bo khac thi dung "PS TAP"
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
puts "NAP_OK [file tail $ELF]"
disconnect
exit 0

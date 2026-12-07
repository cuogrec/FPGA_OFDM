# get_raw.tcl -- doc bang goc tho tu DDR qua JTAG trong khi app van chay (lenh 'D' cua app rev 3.8)
#
#   xsct get_raw.tcl <addr> <nwords> <out.bin> [hw_server_url]
#     addr    : dia chi trong dong "RAWMEM 0x... N" cua app (vd 0x0001f440)
#     nwords  : so tu 32 bit (= so mau; moi tu = int16 I (16 bit thap) + int16 Q (16 bit cao))
#     out.bin : file ra, little-endian -> read_dump_samples.m / read_uart_dump.m doc truc tiep
#     url     : mac dinh tcp:127.0.0.1:3121 (hw_server tu khoi dong neu chua chay)
#
# In ra mot dong cho MATLAB (xsct_get_raw.m) doc:
#     GET_RAW_OK bytes=<n> ms=<thoi gian doc> target=<target> method=<cach doc>
#     GET_RAW_ERR <ly do>          (exit code khac 0)
#
# Cach doc, thu lan luot:
#   1. target "APU" roi "PSU": doc qua cong AXI-AP cua DAP, KHONG dung CPU (app tiep tuc chay,
#      UART khong bi anh huong). DMA da ghi thang vao DDR va app chi invalidate cache, nen doc
#      DDR qua AXI la dung du lieu.
#   2. du phong: target Cortex-A53 #0: stop -> mrd -> con (app dung vai giay o dau nhac menu,
#      FIFO UART RX 64 byte giu phim neu co). Chi dung khi 1 hong.
# Da kiem chung (05/12/2026, KHONG co board): cu phap tcl, ket noi hw_server, bao loi khi khong co
# target. CHUA kiem chung tren board: cach doc nao chay duoc va toc do -> xem dong GET_RAW_OK.

proc fail {msg {code 1}} {
    puts "GET_RAW_ERR $msg"
    catch {disconnect}
    exit $code
}

if {[llength $argv] < 3} {
    puts "Usage: xsct get_raw.tcl <addr> <nwords> <out.bin> \[hw_server_url\]"
    exit 2
}
set addr   [lindex $argv 0]
set nwords [lindex $argv 1]
set out    [file normalize [lindex $argv 2]]
set url    "tcp:127.0.0.1:3121"
if {[llength $argv] >= 4} { set url [lindex $argv 3] }
if {![string is integer -strict $nwords] || $nwords <= 0} { fail "nwords khong hop le: $nwords" 2 }
if {[catch {expr {$addr + 0}}]} { fail "addr khong hop le: $addr" 2 }

if {[catch {connect -url $url} err]} { fail "connect $url: $err" 3 }
set tl ""
catch {set tl [targets]}
puts "targets:\n$tl"

set expected [expr {4 * $nwords}]
set done 0
set used ""
set method ""
set errs {}
foreach filt [list {name =~ "APU*"} {name =~ "PSU*"}] {
    if {[catch {targets -set -nocase -filter $filt} err]} { lappend errs "$filt: $err"; continue }
    file delete -force $out
    set t0 [clock milliseconds]
    if {[catch {mrd -force -bin -file $out $addr $nwords} err]} { lappend errs "$filt mrd: $err"; continue }
    set ms [expr {[clock milliseconds] - $t0}]
    if {[file exists $out] && [file size $out] == $expected} {
        set done 1; set used $filt; set method "axi-ap"; break
    }
    lappend errs "$filt: file [expr {[file exists $out] ? [file size $out] : 0}] byte, can $expected"
}
if {!$done} {
    set filt {name =~ "*A53*#0*"}
    if {[catch {targets -set -nocase -filter $filt} err]} {
        lappend errs "$filt: $err"
    } else {
        set wasrun 1
        catch { if {[string match -nocase "*Stopped*" [state]]} { set wasrun 0 } }
        catch {stop}
        file delete -force $out
        set t0 [clock milliseconds]
        set rc [catch {mrd -force -bin -file $out $addr $nwords} err]
        set ms [expr {[clock milliseconds] - $t0}]
        if {$wasrun} { catch {con} }
        if {$rc} {
            lappend errs "$filt mrd: $err"
        } elseif {[file exists $out] && [file size $out] == $expected} {
            set done 1; set used $filt; set method "stop-mrd-con"
        } else {
            lappend errs "$filt: file sai kich thuoc"
        }
    }
}
if {!$done} { fail [join $errs " | "] 4 }
# target: chi ten (vd APU*), bo "name =~" va dau nhay kep cua bo loc (dau nhay long nhau lam MATLAB khong doc duoc dong nay)
set tname [string map [list "name =~ " "" "\"" ""] $used]
puts "GET_RAW_OK bytes=$expected ms=$ms target=\"$tname\" method=$method file=$out"
catch {disconnect}
exit 0

open_project C:/Users/npcuo/Documents/ofdm33/vivado/ofdm33_rx/ofdm33_rx.xpr
open_bd_design [get_files ofdm33_rx_bd.bd]
set pdf C:/Users/npcuo/OneDrive/Desktop/DATN_LATEX/Images/block_design_vivado_new.pdf
if {[file exists $pdf]} { puts "PDF_EXISTS" } else {
  if {[catch {write_bd_layout -format pdf -orientation landscape $pdf} e]} { puts "PDF_FAIL $e" }
  puts "PDF_DONE [file exists $pdf]"
}
exit

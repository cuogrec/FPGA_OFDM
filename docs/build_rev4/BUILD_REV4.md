# Bitstream rev 4 – build lại có nb_off + ltf_rep (16/12/2026)

## Vì sao build lại

Bitstream nạp trên board từ 12/11/2026 (`.bit` trong platform Vitis `C:\vitis_ws2\ofdm33_plat`) có hwh ngày 29/10/2026. Kết quả tổng hợp OOC của `u_sync` và `u_eq` cũng có từ ngày 29/10 và không chạy lại lần nào. Hệ quả là block design không có `sl_nboff`, `sl_ltf`, và PL không có chống nhiễu băng hẹp cũng như lặp LTF.

Rev 4 được build lại từ đầu bằng `tcl/build.tcl` từ commit `113afc4`. Block design lấy từ `tcl/ofdm33_rx_bd.tcl`, RTL không sửa. Mọi IP và OOC đều được tổng hợp lại.

```
vivado -mode batch -source tcl/build.tcl -tclargs impl     # 16/12/2026 17:27 -> 17:48 (21 phút), 0 ERROR, 0 CRITICAL WARNING
```

Lần chạy đầu tiên hỏng ở `create_bd_design`, Vivado báo `couldn't read file "utils_dbg.tcl"` và lần thứ hai báo `Failed to load feature 'ipintegrator'`. Chưa rõ nguyên nhân: file có tồn tại và đọc được, và một phép thử `create_bd_design` riêng lẻ giữa hai lần hỏng vẫn chạy bình thường. Lần chạy thứ ba thành công mà không sửa gì.

## Đường dẫn

| Mục | Đường dẫn |
|---|---|
| Project cũ (sao lưu, giữ nguyên) | `vivado/ofdm33_rx_bak_29oct/` |
| `.bit`/`.xsa` cũ (sao lưu) | `C:\vitis_ws2\bak_bit_29oct\` gồm `vitis_plat_export\` (bit đang nạp, md5 `b536205d…`), `vitis_plat_hw\` (xsa của platform), `vivado_proj\` (bit/xsa trong project, md5 `6bc7305f…`) |
| Project rev 4 | `vivado/ofdm33_rx/` (gitignore) |
| `.bit`/`.xsa` rev 4 | `C:\vitis_ws2\hw_rev4\ofdm33_rx_rev4.bit` (md5 `deb816a2…`), `ofdm33_rx_rev4.xsa` (md5 `7fca40c5…`); bản gốc: `vivado/ofdm33_rx.xsa` |
| Báo cáo | thư mục này: `utilization.txt`, `utilization_hier.txt`, `timing_summary.txt`, `power.txt`, `clock_utilization.txt`; bản cũ: `old_12nov_*.txt` |

## Kiểm tra bản mới

| Kiểm tra | Kết quả |
|---|---|
| hwh trong XSA mới | TIMESTAMP 16/12/2026 17:29; có `sl_nboff`, `sl_ltf` |
| Cổng `u_sync` | `nb_off` ← `sl_nboff/Dout` (gpio_cfg bit 27), `ltf_rep` ← `sl_ltf/Dout` (bit 31:28) |
| Cổng `u_eq` | `ltf_rep` ← `sl_ltf/Dout` |
| Log OOC `u_sync` / `u_eq` | 16/12/2026 17:36 / 17:35, đọc `rtl/ofdm_sync_sc.v`, `rtl/ofdm_eq_ctrl.v` hiện tại |
| Timing | Đạt toàn bộ: WNS 2,752 ns, TNS 0, WHS 0,010 ns, THS 0 |
| Sơ đồ khối | `DATN_LATEX/Images/block_design_vivado_new.pdf`: 1 trang 279 × 216 mm (Letter ngang); có `sl_nboff`, `sl_ltf`, `nb_off`, `ltf_rep` |

Đường trễ xấu nhất nằm trong `u_sync`, từ `Pi_reg` tới `Pbi_reg` (clk_pl_0, 100 MHz). Đường này dài 24 mức logic, trong đó 13 CARRY8; data path 6,90 ns, slack 2,75 ns. Ở bản cũ đường xấu nhất có slack 3,78 ns.

## Tài nguyên (toàn bộ thiết kế, sau place & route)

Bảng cùng định dạng với Bảng `b:c6_util`. Cột "Bản cũ" là số đang có trong quyển, lấy từ build ngày 12/11/2026 có PL như ngày 29/10.

| Tài nguyên | Rev 4 | Có sẵn | Tỉ lệ | Bản cũ | Chênh |
|---|---|---|---|---|---|
| Bảng tra (CLB LUT) | 11 889 | 230 400 | 5,16 % | 11 293 (4,90 %) | +596 |
| dùng làm logic | 9 178 | 230 400 | 3,98 % | 8 582 | +596 |
| dùng làm bộ nhớ | 2 711 | 101 760 | 2,66 % | 2 711 | 0 |
| Flip-flop (CLB Register) | 12 537 | 460 800 | 2,72 % | 12 423 | +114 |
| Block RAM (khối 36 Kb) | 22 | 312 | 7,05 % | 22 | 0 |
| Khối DSP | 49 | 1 728 | 2,84 % | 40 (2,31 %) | +9 |
| MMCM | 1 | 8 | 12,5 % | 1 | 0 |
| Chân vào/ra | 4 | 360 | 1,11 % | 4 | 0 |

Theo khối RTL tự viết (`utilization_hier.txt` so với `old_12nov_utilization_hier.txt`; các IP còn lại không đổi):

| Khối | LUT rev 4 (cũ) | FF rev 4 (cũ) | DSP rev 4 (cũ) | BRAM |
|---|---|---|---|---|
| `ofdm_sync_sc` | 3 511 (2 913) | 861 (756) | 27 (18) | 2 (2) |
| `ofdm_eq_ctrl` | 607 (600) | 121 (112) | 0 | 0 |
| `ofdm_qpsk_demap` | 657 (657) | 130 (130) | 8 (8) | 0 |
| `i2s_ch_sel` | 87 | 33 | 0 | 0 |
| `axis_tap_pkt` | 14 | 47 | 0 | 0 |

Phần tăng thêm gần như nằm hết trong `ofdm_sync_sc`: tương quan ở độ trễ 32 (Q) và phép so sánh |Q| < 0,625|P| cần thêm 9 DSP và khoảng 600 LUT. Bộ đếm LTF của `ofdm_eq_ctrl` chỉ tốn thêm vài LUT/FF.

## Thời gian và công suất

Bảng cùng định dạng với Bảng `b:c6_timing`:

| Đại lượng | Rev 4 | Bản cũ |
|---|---|---|
| Xung nhịp hệ thống | 100 MHz (chu kỳ 10 ns) | như cũ |
| Xung nhịp âm thanh | 24,576 MHz | như cũ |
| Độ dự trữ thời gian thiết lập nhỏ nhất (WNS) | 2,752 ns | 3,783 ns |
| Độ dự trữ thời gian giữ nhỏ nhất (WHS) | 0,010 ns | 0,010 ns |
| Số điểm cuối vi phạm | 0 | 0 |
| Công suất toàn vi mạch (ước lượng) | 3,504 W | 3,491 W |
| trong đó hệ xử lý (PS) | 2,639 W | 2,639 W |
| công suất tĩnh | 0,715 W | 0,715 W |
| logic, tín hiệu, xung nhịp, BRAM, DSP, I/O của PL | 0,150 W | 0,137 W |

Công suất PL được tính bằng công suất động trừ PS8: 2,789 − 2,639 với rev 4, 2,776 − 2,639 với bản cũ.

## Phiên bản

- **Bitstream rev 4:** RTL `ofdm_sync_sc` có `nb_off` + `ltf_rep`, `ofdm_eq_ctrl` có `ltf_rep`, block design có `sl_nboff`/`sl_ltf`.
- **App:** không đổi (rev 3.9).
- **Bản cũ:** gọi là "bitstream 12/11 (PL 29/10)".

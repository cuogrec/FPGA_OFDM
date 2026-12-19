# Bitstream rev 5 – đường mềm `soft_en` (nhánh `soft`, pha B, 19/12/2026)

Rev 5 = rev 4 + đầu ra mềm 8 bit của `ofdm_qpsk_demap` (`docs/ben_soft_design.md` mục 1.2–1.4, quyết định sau pha A trong `docs/CLAUDE_TASK_SOFT.md`). Không ghi đè bản rev 4: project `vivado/ofdm33_rx` và `vivado/ofdm33_rx.xsa` (md5 `7fca40c5…`, 16/12) giữ nguyên; `C:\vitis_ws2`, `C:\vitis_ws3` không bị động vào.

## Thay đổi so với rev 4

| Khối | Thay đổi |
|---|---|
| `rtl/ofdm_qpsk_demap.v` | cổng `soft_en`; `parameter SOFT_SH = 16`; `soft_en = 1` → λI/λQ 8 bit, `sh = clamp(2·m_f − psh + SOFT_SH − 24, 0, 47)` ('nrmf'), 448 word/khung; chế độ chốt ở symbol dữ liệu đầu khung; trạng thái mới `S_S` (dịch + bão hòa sau một tầng thanh ghi `dre_r`/`dim_r`); `frame_cnt` bit 15 đảo khi `soft_en = 1` |
| `tcl/ofdm33_rx_bd.tcl` | `slice sl_soft 7 7` (gpio_cfg kênh 1 bit 7) → `u_demap/soft_en`. `rmin` (kênh 2, 32 bit) → `u_sync/rmin` **không đổi** |
| `tcl/build.tcl` | thêm tùy chọn `proj <tên>` và `out <thư mục>`; lệnh không tùy chọn vẫn như cũ (project `vivado/ofdm33_rx`) |

`soft_en = 0`: đầu ra và thời điểm từng chu kỳ giống hệt rev 4 (testbench bên dưới). Bản đồ địa chỉ trong XSA giống hệt rev 4 (gpio_cfg `0xA0020000`, gpio_stat `0xA0030000`, …), nên app rev 3.9 chạy trên rev 5 mà không cần biên dịch lại cho địa chỉ.

**Báo phiên bản cho app:** gpio_stat kênh 2 = `{I2S drops, demap frames}`; trên rev 5 bit 15 của số khung demap bị **đảo khi `soft_en = 1`**. App 4.0 ghi bit 7 = 0 rồi = 1, đọc `GPIO_STAT + 8` sau mỗi lần ghi: nếu hai giá trị chỉ khác bit 15 → PL có đường mềm (rev 4: không khác). Khi soft bật, số khung demap = `(ch2 ^ 0x8000) & 0xFFFF`. Với `soft_en = 0` (app 3.9) thanh ghi y như rev 4.

## Lệnh build

```
cd build_soft
vivado -mode batch -source ../tcl/build.tcl -tclargs impl proj ofdm33_rx_rev5 out build_soft
vivado -mode batch -source ../docs/build_rev5/reports.tcl
```

- 19/12/2026 12:26 → 12:52 (26 phút, chạy song song với 10 tiến trình XSim), 0 ERROR, 0 CRITICAL WARNING.
- Ba lần đầu chạy từ Git Bash hỏng ở `create_bd_design` / `source ofdm33_rx_bd.tcl`, mỗi lần một file khác của Vivado không đọc được (`Failed to load feature 'ipintegrator'`, `couldn't read file …ipi_common_ip_procs.tcl: invalid argument`, `…xguifrmwork/init.tcl: No error`) – giống lỗi lúc build rev 4. Chạy từ **PowerShell** thì qua ngay. Log các lần hỏng: `build_soft/try1..3/` (không commit).

## Đường dẫn

| Mục | Đường dẫn | md5 |
|---|---|---|
| Project rev 5 | `vivado/ofdm33_rx_rev5/` (gitignore) | |
| `.bit` | `build_soft/ofdm33_rx_rev5.bit` (gitignore) | `a256cc5bebe7627e1ccc04e8c2ec7543` |
| `.xsa` (có bit) | `build_soft/ofdm33_rx_rev5.xsa` (gitignore); bản gốc `vivado/ofdm33_rx_rev5/ofdm33_rx_rev5.xsa` | `815abdfe5bc8c90a7bd0babf4bd85798` |
| Báo cáo | thư mục này: `utilization.txt`, `utilization_hier.txt`, `timing_summary.txt`, `timing_demap.txt`, `power.txt`, `clock_utilization.txt` | |

Kiểm block design (`reports.tcl`): `BDCELL sl_soft 7:7`; `u_demap/soft_en ← sl_soft/Dout`; `u_sync/rmin ← gpio_cfg/gpio2_io_o` (đủ 32 bit); `u_sync/nb_off ← sl_nboff`, `ltf_rep ← sl_ltf` như rev 4; `u_demap` `SOFT_SH = 16`.

## Tài nguyên (toàn thiết kế, sau place & route)

| Tài nguyên | Rev 5 | Rev 4 | Chênh | Có sẵn | Tỉ lệ rev 5 |
|---|---|---|---|---|---|
| CLB LUT | 12 246 | 11 889 | +357 | 230 400 | 5,32 % |
| – dùng làm logic | 9 535 | 9 178 | +357 | | |
| – dùng làm bộ nhớ | 2 711 | 2 711 | 0 | | |
| Flip-flop | 12 636 | 12 537 | +99 | 460 800 | 2,74 % |
| Block RAM (36 Kb) | 22 | 22 | 0 | 312 | 7,05 % |
| DSP | 49 | 49 | 0 | 1 728 | 2,84 % |

`ofdm_qpsk_demap`: LUT 1 012 (rev 4: 657, +355), FF 229 (130, +99), DSP 8 (8), LUTRAM 224 (224). Khớp ước tính của thiết kế (< 400 LUT, ~100 FF, không thêm DSP/BRAM). Các khối khác không đổi (`u_sync` 3 511 LUT / 861 FF / 27 DSP, `u_eq` 608 / 121).

## Thời gian và công suất

| Đại lượng | Rev 5 | Rev 4 |
|---|---|---|
| WNS (setup) | **2,802 ns** | 2,752 ns |
| TNS / số điểm vi phạm | 0 / 0 | 0 / 0 |
| WHS (hold) | 0,010 ns | 0,010 ns |
| Đường xấu nhất | `u_sync` `Pi_reg → Pbr_reg` (như rev 4) | `u_sync` `Pi_reg → Pbi_reg` |
| Đường xấu nhất trong `u_demap` | slack 3,876 ns (`f_reg → DSP của dre`, đường cũ) | |
| Công suất toàn chip | 3,505 W (PS 2,639 W) | 3,504 W |

Đường mềm mới (`dre_r >>> sh` → bão hòa → `m_axis_tdata`) không nằm trong 5 đường xấu nhất của `u_demap`.

## Kiểm thử (XSim, `sim/vivado`)

| Testbench | Kết quả |
|---|---|
| `run_unit.tcl` (5 testbench) | ALL PASS. `tb_qpsk_demap`: phần cứng 112/112 word như rev 4; phần mềm 33 khung (|bb| 6–338 LSB, gồm 6 khung 45 LSB và 6 khung 15 LSB) – 59 136 byte λ, **0 lệch** so với `sim/mc/results/soft_vectors.mat`, dấu λ ≠ bit cứng: 0, TLAST đúng, `soft_en` đảo giữa khung không ảnh hưởng; đổi chế độ theo khung (8 khung) 0 lệch; probe `frame_cnt` bit 15 đúng |
| `run_chain.tcl` (IP thật, 5 trường hợp × 2 chế độ) | cứng: `chain_results.txt` trùng bản rev 4 từng dòng (chỉ khác thời gian chạy; độ trễ 1301 chu kỳ). Mềm (`chain_soft_results.txt`): 10 khung, 0 byte lệch so với `soft_model.py` trên Z bắt được, dấu λ trùng 100 % bit cứng của lượt cứng, Z hai lượt giống hệt → PASS |
| `run_xsim2.tcl` A/B/C (`fig 0`, rồi `py/fig_xsim2.py A/B/C`) | DDC, CORDIC, Schmidl–Cox chạy lại (20 ca); `results/xsim2_{A,B,C}.json/.txt` và `fig_thesis/*.png` ghi lại **trùng từng byte** với bản đã commit (các khối này không đổi; bộ này không biên dịch `ofdm_qpsk_demap`) |

## Việc người dùng làm trong Vitis (workspace mới `C:\vitis_ws5`)

> **Cập nhật pha C (19/12):** `C:\vitis_ws5` **đã được tạo** bằng `mk_ws5.py` và app đã là **rev 4.0** (`C:\vitis_ws5\ofdm33_app\build\ofdm33_app.elf`, bản sao `build_soft/ofdm33_app_rev40.elf`). Sau khi sửa `sw/ofdm33_app.c`, build lại bằng `vitis.bat -s docs\build_rev5\build_app_ws5.py` (chép source vào `src/` rồi build). Nếu báo `workspace ... already in use`: đóng Vitis IDE, hoặc dừng tiến trình `java` (RigelApp) / `python` (slxcmd server) còn sót từ lần chạy `vitis -s` trước. Bước 1 dưới đây chỉ dùng khi tạo lại từ đầu (xóa `C:\vitis_ws5` trước). Quy trình nạp và đo: `docs/TEST_SOFT.md`.

1. **Tạo workspace** (không đụng `C:\vitis_ws2`, `C:\vitis_ws3`; script dừng nếu `C:\vitis_ws5` đã có):
   ```
   C:\Xilinx2\Vitis\2024.2\bin\vitis.bat -s docs\build_rev5\mk_ws5.py        (khoảng 2 phút)
   ```
   Tạo platform `ofdm33_plat_r5` từ `build_soft\ofdm33_rx_rev5.xsa` (standalone, `psu_cortexa53_0`, có FSBL) và app `ofdm33_app` từ `sw/ofdm33_app.c` hiện tại (**rev 3.9** – app rev 4.0 là pha C), thêm thư viện `m` và `-u _printf_float` như ws3.
   Muốn làm bằng GUI: *File → New Component → Platform* chọn XSA trên, rồi *Application* `empty_application`, import `sw/ofdm33_app.c`, sửa `UserConfig.cmake` như `mk_ws3.py`.
2. **Mở** `C:\vitis_ws5` trong Vitis, kiểm *Run → Open Settings* của `ofdm33_app`: *Bitstream File* trỏ tới bit của `ofdm33_plat_r5` (`_ide/bitstream/ofdm33_rx_rev5.bit` – tên file bit trong XSA rev 5 – phải trùng md5 `a256cc5b…`), *Program Device* + *Reset System* được tích, *FSBL* = `ofdm33_plat_r5\export\ofdm33_plat_r5\sw\boot\fsbl.elf`.
3. **Run** (SW6 về JTAG như `docs/build_rev4/HUONG_DAN_VITIS.md`).
4. **Thử hồi quy rev 5 + app 3.9** (`soft_en = 0`): mọi thứ phải như rev 4 – `h` in `app rev 3.9`, khung REP2/FEC giải như ở bể 17/12 (`docs/build_rev4/TEST_REV4.md`, lượt hồi quy).
5. **Thử nhanh đường mềm bằng XSCT** (không cần app mới), khi app 3.9 đang dừng ở menu:
   ```
   targets -set -nocase -filter {name =~ "*A53*#0"}
   mrd 0xA0030008                 ;# gpio_stat ch2, ghi lại giá trị X
   mrd 0xA0020000                 ;# gpio_cfg ch1 hiện tại, gọi là C (mặc định app 3.9: 0x0200B422)
   mwr 0xA0020000 <C OR 0x80>     ;# ví dụ 0x0200B4A2: bật soft_en
   mrd 0xA0030008                 ;# phải = X ^ 0x8000 (chỉ bit 15 đổi)
   mwr 0xA0020000 <C>             ;# trả lại soft_en = 0
   ```
   Không để bit 7 = 1 khi app 3.9 đang nhận khung: app 3.9 chờ 224 byte, PL sẽ gửi 1792 byte/khung.

## Phiên bản

- **Bitstream rev 5:** rev 4 + `soft_en` (gpio_cfg bit 7) + đầu ra mềm 8 bit, `SOFT_SH = 16` cố định, D1 (phép thử Q) không làm.
- **App:** rev 4.0 (pha C, commit `fa88f63`): Viterbi mềm S0 / R2s, lệnh `S` / `K`, đo thời gian giải; chạy được cả trên rev 4 (chỉ cứng). Xem `sw/README_SW.md` mục rev 4.0.

# OFDM thủy âm 33 kHz – bộ thu trên FPGA ZCU104

Đồ án tốt nghiệp, 12/2026. Hệ thống truyền văn bản dưới nước bằng OFDM ở sóng mang 33 kHz:

- **Phát:** MATLAB (`run_tx.m`) → Focusrite Solo → đầu dò BII-7511H.
- **Thu:** BII-7511H → tiền khuếch đại NE5532 → ADC PCM1808 (96 kHz, I2S) → ZCU104.
  - **PL:** DDC, đồng bộ Schmidl–Cox, bù CFO, FFT, cân bằng và giải QPSK.
  - **PS (Cortex-A53, bare-metal):** CRC, giải mã FEC/REP2, tự động mức, menu UART.

| Tham số | Giá trị |
|---|---|
| Băng tần | 31–35 kHz: 64 sóng mang × 62,5 Hz (56 dữ liệu QPSK, 8 pilot) |
| FFT / CP | 128 / 32 mẫu ở băng gốc 8 kHz (16 ms + 4 ms) |
| Khung | preamble SC + LTF + 16 symbol dữ liệu = 360 ms, 1792 bit kênh |
| Văn bản mỗi khung | 219 byte (không mã), 106 byte (FEC), 50 byte (REP2) |

Tham số chi tiết, sơ đồ khối, bản đồ thanh ghi GPIO và toàn bộ kết quả đo chặng 1–3 nằm trong [`docs/NHAT_KY_PHAT_TRIEN.md`](docs/NHAT_KY_PHAT_TRIEN.md).

## Phiên bản hiện tại

| Thành phần | Phiên bản |
|---|---|
| App PS | **rev 3.9** (`sw/ofdm33_app.c`, 08/12/2026): thêm khung REP2 và tự nhận 3 kiểu khung |
| Bitstream | **rev 4** (build 16/12/2026 từ `tcl/build.tcl`): có chống nhiễu băng hẹp (`nb_off`, gpio_cfg bit 27) và lặp LTF (`ltf_rep`, bit 31:28). Báo cáo build, tài nguyên, timing: [`docs/build_rev4/`](docs/build_rev4/BUILD_REV4.md). Chưa đo lại trên board (kịch bản `docs/build_rev4/TEST_REV4.md`) |
| Công cụ | Vivado / Vitis 2024.2, MATLAB, Python 3 |

Bitstream trước đó (build 12/11/2026) có PL tổng hợp từ RTL ngày 29/10/2026, không có `nb_off`/`ltf_rep`; các kết quả đo trên board trước 16/12/2026 đều dùng bản này (xem ghi chú đầu `docs/NHAT_KY_PHAT_TRIEN.md`). App rev 3.8–3.9 không đổi PL. File `.bit` và `.xsa` không commit; build lại bằng lệnh ở mục Build.

## Cấu trúc thư mục

| Thư mục | Nội dung |
|---|---|
| `rtl/` | RTL tự viết: `ofdm_sync_sc`, `ofdm_eq_ctrl`, `ofdm_qpsk_demap`, `i2s_ch_sel`, `axis_tap_pkt` |
| `tcl/` | `build.tcl` (project + bitstream + XSA), `ofdm33_rx_bd.tcl` (block design và cấu hình IP) |
| `xdc/` | Ràng buộc chân PMOD0 (J55) cho PCM1808 |
| `sw/` | App bare-metal `ofdm33_app.c`, `README_SW.md` (lệnh và lịch sử bản), `tools/get_raw.tcl` (đọc dump qua XSCT) |
| `matlab/` | Bộ phát, bộ thu tham chiếu, công cụ đo và phân tích, giao diện `ofdm33_gui` |
| `model/` | `ofdm_ref.py`: đặc tả tham chiếu (bộ phát, LTF, hệ số FIR) |
| `sim/` | Mô phỏng Icarus end-to-end (`gen_vectors.py`, `tb_rx.v`, `check.py`) |
| `sim/vivado/` | Mô phỏng XSim với IP Xilinx thật: từng khối, chuỗi tích hợp, xsim2 (DDC, CORDIC, Schmidl–Cox ở SNR thấp) |
| `docs/` | Đề bài từng giai đoạn (`CLAUDE_TASK_*.md`), thiết kế BEN, biên bản đo |
| `eth/`, `pc/` | Thử nghiệm app Ethernet (lwIP) và phần mềm PC `Ofdm33Monitor` (dở dang, không dùng cho bảo vệ) |

Hướng dẫn đo: [`TEST_LOOPBACK.md`](TEST_LOOPBACK.md) (nối dây Focusrite → ADC) và [`TEST_HO.md`](TEST_HO.md) (đo kênh ngoài hồ).

## Build và nạp

**Bitstream và XSA** (từ thư mục gốc repo):

```
vivado -mode batch -source tcl/build.tcl                 # chỉ tạo project + block design
vivado -mode batch -source tcl/build.tcl -tclargs impl   # + tổng hợp, bitstream, XSA trong vivado/
```

**Bitstream rev 4 + app đã build sẵn:** workspace Vitis `C:\vitis_ws3` (tạo bằng `docs/build_rev4/mk_ws3.py`); cách nạp và cách quay về bản cũ: [`docs/build_rev4/HUONG_DAN_VITIS.md`](docs/build_rev4/HUONG_DAN_VITIS.md).

**App:** làm theo `sw/README_SW.md`.

1. Trong Vitis 2024.2 tạo platform từ XSA (standalone, `psu_cortexa53_0`).
2. Tạo application, chép `sw/ofdm33_app.c` vào `src/`.
3. Thêm thư viện `m` rồi build.

**Nạp qua JTAG:**

1. Gạt SW6 về JTAG (cả 4 công tắc ON), cắm micro-USB J164.
2. Trong Vitis chọn **Run → Launch Hardware**: Vitis chạy psu_init, nạp bitstream rồi chạy app.
3. Mở UART 115200 8N1 (cổng COM UART0 của ZCU104). Dòng chào phải có `OFDM33 RX app rev 3.9`.

## Chế độ khung và lệnh UART

Lệnh `e` chọn kiểu khung được thử trước, theo vòng **off → FEC → REP2**. Board tự thử cả ba kiểu theo CRC, nên chọn sai chỉ chậm hơn chứ không mất khung. Bộ phát phải dùng cùng kiểu khung (`S.fec` trong `run_tx.m`).

| Chế độ | `S.fec` | Mã | Văn bản/khung |
|---|---|---|---|
| off | `false` | không mã | 219 byte |
| FEC | `true` | chập K = 7, R = 1/2, xen kẽ 16 × 112, Viterbi cứng | 106 byte |
| REP2 | `'rep2'` | FEC + lặp ×2 theo tần số (sóng mang i và i + 28), Viterbi có xóa | 50 byte |

| Lệnh | Việc |
|---|---|
| `h` / `s` | trợ giúp / trạng thái |
| `g` | chạy bộ thu, in từng khung `[OK]`/`[BAD]`; phím bất kỳ để dừng |
| `n` / `l` / `m` | đo nhiễu (đặt `rmin`) / đo mức tone 33 kHz / theo dõi tone |
| `d` / `D` | dump băng gốc qua UART / vào DDR để đọc bằng XSCT (`sw/tools/get_raw.tcl`) |
| `k` | chế độ khung thử (nội dung biết trước, đếm bit lỗi) |
| `a` | tự động mức: AGC chọn `gain_shift` và `rmin` (mặc định bật) |
| `p` / `f` | chống nhiễu băng hẹp bật/tắt / lặp LTF 0, 4, 8 (bộ phát phải đặt cùng giá trị) |
| `+` `-` `t` `r` `o` `b` `c` `v` | `gain_shift`, `thr`, `rmin`, `toffs`, `bb_shift`, kênh L/R, hiển thị đầy đủ |

## Công cụ MATLAB (`matlab/`)

| File | Việc |
|---|---|
| `run_tx.m` | Bộ phát. Sửa mục THIẾT LẬP (chế độ `text`/`test`/`probe`, `S.fec`, `S.ltf_rep`, biên độ) rồi Run |
| `ofdm33_gui.m` | Giao diện điều khiển board thay Tera Term; ghi `uart.log` và `frames.csv` vào `data/gui_*`; `ofdm33_gui('replay', file)` để phát lại log |
| `rx_log.m` | Điều khiển board qua COM từ script (`g`, `d`, `m`); ghi CSV/log |
| `test_ho.m` | Kịch bản đo ngoài hồ nhiều điểm (H0–H3: nhiễu, tone, chirp thăm dò, OFDM) |
| `lake_channel.m`, `lake_summary.m` | Phân tích kênh từ một dump chirp (đáp ứng xung, trải trễ, Doppler, SNR); tổng hợp theo cự ly |
| `lake_selftest.m`, `lake_ddc.m`, `lake_collect.m` | Tự kiểm `lake_channel` bằng dữ liệu tổng hợp; mô hình DDC; hàm phụ |
| `ofdm_rx_ref.m`, `ofdm_channel_report.m` | Bộ thu tham chiếu (cùng thuật toán RTL); báo cáo kênh từ dump |
| `ben_sim.m`, `test_rep2.m` | Mô phỏng so sánh các phương án tăng độ bền; kiểm thử khung REP2 |
| `test_*.m` khác | Kịch bản đo từng chặng (`test_a1`, `test_s2`–`s4`, `test_agc`, `test_nb`, `test_ltf`, ...) |

## Kết quả

| Nơi | Nội dung |
|---|---|
| `sim/vivado/results/` | XSim: `unit_results.txt`, `chain_results.txt`, `xsim2_results.md` (số liệu và chú thích hình phần A/B/C); hình 300 dpi trong `sim/vivado/fig_thesis/` |
| `matlab/ben_results/` | Mô phỏng BEN: FER/BER/thông lượng theo kênh, `results.md`, `thresholds.csv` |
| `matlab/data/` | Dữ liệu đo trên board (bể, hồ, phiên `ofdm33_gui`), danh mục trong `runs.csv` |
| `docs/MEAS_20261209_REP2.md` | Đo bể 09/12/2026: REP2 so với FEC theo biên độ phát |

Cách chạy lại mô phỏng XSim: xem `sim/vivado/README.md`.

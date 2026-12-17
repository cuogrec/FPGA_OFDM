# CLAUDE_TASK_XSIM2 – Thêm mô phỏng Vivado (XSim) cho quyển đồ án: DDC, CORDIC, đồng bộ ở SNR thấp

Repo: `C:\Users\npcuo\Documents\ofdm33`. Trả lời bằng tiếng Việt.
Tạo nhánh **`xsim2`** từ `ben`. Commit theo từng phần, **không push, không merge**.
Chỉ thêm/sửa trong `sim/vivado/` (và `sim/mc` nếu cần mô hình). **Không sửa `rtl/`, `tcl/`, `sw/`.**
**Không ghi vào quyển LaTeX** (`C:\Users\npcuo\OneDrive\Desktop\DATN_LATEX`): chỉ được đọc để khớp kiểu hình; người dùng tự đưa hình vào quyển.

## Bối cảnh
- Đã có (01/12, xem `sim/vivado/README.md`): `run_unit.tcl`, `run_chain.tcl`, `common.tcl`, `ip_from_bd.tcl` (đọc cấu hình IP `dds_lo mix fir_dec bb_split cfo_atan cfo_rot fft128 eq_mult` từ `tcl/ofdm33_rx_bd.tcl`), `tb/*.v`, `py/`, `wcfg/*.wcfg`, Vivado 2024.2.
- Quyển hiện có mục 6.3 với 5 hình dạng sóng vẽ lại từ VCD (`Images/xsim_i2s.png`, `xsim_sync.png`, `xsim_eq.png`, `xsim_demap.png`, `xsim_tap.png`) và chỗ chờ `Images/xsim_chain_gui.png` (ảnh chụp Vivado GUI).
- Phát hiện cũ cần giữ nhất quán: FIR DC gain IP 0,502 (gen_vectors 0,384), DDS bắt đầu pha 0, giữ mẫu 12m+11, trễ nhóm FIR 35,5 mẫu ADC.

## Yêu cầu chung về hình
Mỗi trường hợp xuất **hai dạng**:
1. **Hình vẽ lại từ VCD** (Python/matplotlib, script lưu trong repo `sim/vivado/py/fig_xsim2.py`, chạy lại được): cùng kiểu với 5 hình hiện có (mở các file `Images/xsim_*.png` trong thư mục quyển để khớp font, màu, cỡ chữ, cách ghi nhãn). Nhãn tiếng Việt có dấu, trục thời gian ghi đơn vị (µs/ms hoặc số mẫu), 300 dpi, rộng vừa 15 cm trên A4. Tín hiệu số nhiều bit dùng kiểu "analog" (đường) khi là mẫu tín hiệu, kiểu bus (hex/dec) khi là điều khiển. Xuất vào `sim/vivado/fig_thesis/`.
2. **Bộ xem trên Vivado GUI** để người dùng chụp màn hình: file `.wdb` + `.wcfg` cho mỗi trường hợp, đã sắp sẵn nhóm tín hiệu, radix (signed dec cho mẫu), kiểu Analog cho I/Q/metric, marker tại các mốc quan trọng, khung thời gian (zoom) đã đặt. Thêm script `sim/vivado/open_wave.tcl <case>` (hoặc `.bat`) mở đúng wdb + wcfg bằng `xsim --gui`. Ghi trong README các bước: chạy lệnh nào, zoom/marker nào, lưu ảnh tên gì (`Images/xsim_gui_<case>.png`).

Mỗi hình kèm **chú thích đề xuất bằng tiếng Việt** (1–2 câu) và các con số đọc được trên hình, ghi vào `sim/vivado/results/xsim2_results.md`.

---

## Phần A – DDC (trộn tần + lọc + hạ mẫu 96 → 8 kHz)

Testbench `tb_ddc_ip` dùng IP thật (`dds_lo`, `mix`, `fir_dec`, `bb_split`) với cấu hình đọc từ BD như các testbench hiện có.

Trường hợp:
- **A1 tone:** đầu vào thực 96 kHz là sin 33,25 kHz biên độ khoảng −6 dBFS → đầu ra I/Q 8 kHz phải là phức quay 250 Hz. Hiện: mẫu ADC, LO cos/sin, đầu ra bộ trộn I/Q (có thành phần 66,25 kHz), đầu ra FIR I/Q, `tvalid` đầu ra (1 xung mỗi 12 mẫu vào).
- **A2 đoạn khung OFDM** (từ `gen_vectors`, băng 31–35 kHz) → baseband I/Q ±2 kHz.

Cần có:
- Hình toàn cảnh (vài ms): dải thông vào → băng gốc ra.
- Hình phóng: nhịp hạ mẫu 12:1 (`tvalid`), độ trễ từ mẫu vào tới mẫu ra đầu tiên ổn định.
- Hình phổ trước/sau DDC tính từ dữ liệu VCD (FFT, dB): đỉnh 33,25 kHz → 250 Hz, ảnh 66 kHz bị nén bao nhiêu dB, băng chặn của FIR.
- Số liệu: tần số đo được ở đầu ra, hệ số khuếch đại DC (so 0,502), trễ nhóm (so 35,5 mẫu), suy hao ảnh, so khớp với mô hình định điểm hiện có (số mẫu khác).

## Phần B – CORDIC (đo góc và quay bù CFO)

Testbench dùng IP `cfo_atan` (translate) và `cfo_rot` (rotate) thật.

- **B1 translate:** quét vectơ vào (x, y) qua 16 góc đều trên 360° và vài biên độ → góc ra. Hiện vectơ vào, góc ra, độ trễ (số chu kỳ từ vào tới ra). Bảng sai số góc (LSB và độ). Minh họa hệ số khuếch đại CORDIC ≈ 1,647 nếu IP xuất biên độ (hoặc giải thích IP đã bù).
- **B2 rotate – bù CFO:** baseband một tone/khung có CFO +20 Hz và −50 Hz (đặt riêng). Hiện: I/Q vào (quay chậm), pha tích lũy đưa vào CORDIC, I/Q ra (đứng yên). Thêm hình pha mở (unwrap) trước và sau bù theo thời gian: trước là đường dốc 2π·Δf·t, sau là đường phẳng. Đo pha dư (rms, max) và biên độ ra/vào.
- **B3 nối với đồng bộ:** trong chuỗi `tb_chain` có sẵn (hoặc chạy lại 1 ca), lấy góc từ `ofdm_sync_sc` (`cfo`) → `cfo_rot`: chỉ ra trên dạng sóng giá trị CFO ước lượng, so với CFO đặt (Hz), và chòm sao trước/sau bù (vẽ từ dữ liệu sau FFT/cân bằng nếu lấy được).

## Phần C – Đồng bộ Schmidl–Cox ở SNR thấp

Dùng `ofdm_sync_sc` (RTL) với baseband sinh từ `gen_vectors` (kênh AWGN hoặc kênh bể/hồ có sẵn nếu tiện), cấu hình như board: `thr` 180 (0,70), `nb` bật, rmin như dưới. Thăm dò các tín hiệu trong khối (dùng đường dẫn phân cấp): |P|, R, metric M = 2|P|/R so với ngưỡng, so sánh R với rmin, cờ trên ngưỡng / plateau, phép thử băng hẹp |P32| < 0,625|P|, xung kích hoạt, `d1/d2/n0`, `cfo`.

Trường hợp (mỗi ca 1–2 khung, có khoảng nghỉ trước để thấy nền nhiễu):
- **C1 SNR 25 / 15 / 10 / 5 dB** (rmin hợp lệ): plateau cao/thấp dần, M dao động quanh ngưỡng ở 5 dB; ghi phát hiện được không, sai số `n0` so với vị trí thật (mẫu), sai số CFO.
- **C2 chỉ có nhiễu:** M nền khoảng 0,1–0,2, không kích hoạt.
- **C3 tín hiệu dưới rmin:** SNR 15 dB nhưng rmin đặt cao hơn R trên plateau → M vượt ngưỡng nhưng bị cổng năng lượng chặn (minh họa bài học rmin đo được ở bể 09/12: A = 0,3 với rmin 2000 chỉ bắt 1/150 khung).
- **C4 tone nhiễu băng hẹp** (ví dụ tone trong băng, mạnh hơn tín hiệu): M cao giả nhưng phép thử nb loại; thêm một ca tắt nb để thấy bắt nhầm.
- **C5 (tùy chọn) quét ngưỡng:** ở 5–8 dB so `thr` 180 / 150 / 128 trên cùng dữ liệu: hiện M với ba đường ngưỡng.

Cần có:
- Mỗi ca một hình (hoặc hình ghép nhiều hàng cùng trục thời gian, mỗi hàng một SNR) cho M, R vs rmin, cờ kích hoạt.
- Bảng: ca, SNR, phát hiện (có/không), sai số n0 (mẫu), sai số CFO (Hz), độ dài plateau (mẫu).
- **Thống kê Pd theo SNR** (nhiều khung) chạy bằng mô hình bit-exact Python/MATLAB đã có trong `sim/mc` (XSim quá chậm cho Monte Carlo), kèm kiểm khớp: các ca XSim ở trên phải cho cùng quyết định với mô hình. Vẽ đường Pd theo SNR cho `thr` 180 (và 150, 128 nếu làm C5).

---

## Tự kiểm
- Mọi testbench mới in PASS/FAIL theo tiêu chí ghi trong `results/xsim2_results.md` (ví dụ tần số ra A1 sai < 1 Hz; sai số góc B1 ≤ 2 LSB; CFO dư B2 rms nhỏ; C1 25 dB phát hiện đúng n0 ±2 mẫu).
- Testbench cũ (`run_unit.tcl`, `run_chain.tcl`) vẫn chạy được như trước (chạy lại `run_unit.tcl`; `run_chain` chỉ cần chạy nếu đã sửa file dùng chung).
- Báo thời gian chạy mỗi phần.

## Commit
- `sim/vivado: DDC ip testbench + figures (xsim2 A)`
- `sim/vivado: CORDIC translate/rotate testbench + figures (xsim2 B)`
- `sim/vivado: Schmidl-Cox low-SNR, rmin gate, nb cases + Pd curve (xsim2 C)`
- Không commit file `.wdb`/VCD lớn hơn 20 MB (thêm vào `.gitignore`, ghi cách tạo lại); hình PNG và `.wcfg` thì commit.

## Báo cáo cuối
- Danh sách hình (tên file, chú thích đề xuất, các số đọc được) và danh sách ảnh GUI người dùng cần tự chụp kèm lệnh mở.
- Bảng kết quả từng phần, chỗ nào khác kỳ vọng.
- Nhắc: chưa push, chưa merge.

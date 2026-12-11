# Kết quả mô phỏng XSim bổ sung (xsim2): DDC, CORDIC, đồng bộ ở SNR thấp

Vivado 2024.2, `sim/vivado/run_xsim2.tcl` (xem README, mục "xsim2"). IP được tạo với cấu hình đọc
trực tiếp từ `tcl/ofdm33_rx_bd.tcl` (`ip_from_bd.tcl`, dừng nếu có tên/giá trị CONFIG sai). Hình vẽ
lại từ VCD bằng `py/fig_xsim2.py`, lưu ở `fig_thesis/`. Số liệu máy đọc được: `results/xsim2_<phần>.txt`
và `.json`.

Thời gian mô phỏng trong XSim không phải thời gian thực: mẫu vào được đưa cách nhau `sp` chu kỳ
100 MHz (`sp` ghi ở từng phần). Chuỗi DSP chạy theo bắt tay AXIS, nên kết quả bit không phụ thuộc
`sp` (README, mục SAMPLE_PERIOD). Trên hình, trục thời gian được quy về thời gian thực hoặc số mẫu.

---

## Phần A: DDC (trộn tần, lọc, hạ mẫu 96 → 8 kHz)

Testbench `tb/tb_ddc_ip.v`: x16 (đầu ra `i2s_ch_sel` với gain 0 = ADC[23:8]) → `mix` (cmpy) × `dds_lo`
(−33 kHz) → `fir_dec` (/12, 2 nhánh I/Q) → `bb_split`, đều là IP thật. `sp = 16` chu kỳ cho mỗi mẫu vào
(1 mẫu ADC = 160 ns thời gian mô phỏng). Thời gian chạy: dựng project, IP và biên dịch ≈ 45 s;
A1 15 s; A2 36 s; vẽ hình ≈ 10 s. Tổng lần chạy đầu ≈ 1 phút 50 s, chạy lại (`reuse 1`) ≈ 1 phút.

| Ca | Kích thích |
|---|---|
| A1_tone | 120 mẫu 0, sau đó sin 33,25 kHz biên độ 0,5·2²³ (−6 dBFS), 3000 mẫu 96 kHz |
| A2_ofdm | đoạn một khung OFDM của tuyến (mô hình `sim/mc/mc_chain.py` = `gen_vectors.py`, AWGN 30 dB, ADC −6 dBFS): 1440 mẫu trước preamble + 7200 mẫu (SC, LTF, D1–D3…) |

### Tự kiểm (PASS/FAIL)

| Tiêu chí | Kết quả | |
|---|---|---|
| Đầu ra IP trùng từng bit với mô hình định điểm `sim/mc/rtl_model.ddc_ip` | 0/250 (A1), 0/720 (A2) mẫu khác | PASS |
| Tần số ra A1 = 250 Hz, sai < 1 Hz | 250,000 Hz | PASS |
| Độ lợi FIR đo ở 250 Hz khớp \|H(250 Hz)\| của hệ số IP (±2 %) | 0,5013 so với 0,5014 (DC 0,5019) | PASS |
| Trễ nhóm = 35,5 mẫu ADC (±0,5) | 35,50 mẫu | PASS |
| Ảnh −66,25 kHz sau DDC < −60 dB | −61,2 dB | PASS |

### Số liệu

* **Hạ mẫu:** 3000 mẫu vào → 250 mẫu ra (12,000 : 1); 8640 → 720. `bb_tvalid` xuất đúng 1 xung mỗi
  12 mẫu vào (192 chu kỳ với sp 16). Mẫu ra m xuất sau mẫu vào 12m + 11. Trễ xử lý từ lúc IP nhận mẫu
  12m + 11 tới khi có mẫu ra m là **24 chu kỳ 100 MHz** (0,24 µs), như nhau ở mọi mẫu.
* **Tần số và biên độ:** A1 ra phức quay +250,000 Hz, \|y\| = 1026,7 LSB. Thành phần 250 Hz sau bộ
  trộn là 2047,9 LSB, đúng bằng A/8 lý thuyết (A16 = 16384; cmpy giữ bit [32:17] ⇒ ×32766/2¹⁷; tín
  hiệu thực ⇒ ×½). Độ lợi FIR đo được 1026,7/2047,9 = **0,5013**, so với \|H(250 Hz)\| = 0,5014 và độ
  lợi DC 0,502 (khớp phát hiện cũ: FIR IP 0,502, gen_vectors 0,384).
* **Trễ nhóm:** pha đầu ra so với pha thành phần 250 Hz của bộ trộn tại mẫu 12m + 11 cho
  **τ = 35,50 mẫu ADC** = 0,37 ms thời gian thực (FIR đối xứng 72 hệ số, (72 − 1)/2 = 35,5).
* **Quá độ:** mẫu ra đầu tiên chứa tín hiệu là m = 10 (mẫu vào 131). Từ m = 15 (mẫu vào 191) cửa sổ
  72 hệ số nằm trọn trong tín hiệu và biên độ ổn định.
* **Ảnh:** sau bộ trộn, ảnh −66,25 kHz (gập về +29,75 kHz) lớn bằng thành phần mong muốn (0,0 dB). Sau
  FIR và hạ mẫu, ảnh gập về −2,25 kHz, còn **−61,2 dB** so với 250 Hz; \|H(29,75 kHz)\|/\|H(250 Hz)\|
  tính từ hệ số là −61,5 dB. SNR dư của đầu ra (so với một tone lý tưởng, gồm cả lượng tử hóa) là 68,2 dB.
* **Đáp ứng FIR (hệ số IP):** dải thông 0–2 kHz phẳng trong 0,065 dB; −3 dB tại 3,45 kHz; −60 dB từ
  6,0 kHz; dải chặn (≥ 6 kHz) tối đa −60,4 dB.
* **A2:** dải 31–35 kHz → băng gốc ±2 kHz. Phổ ra phẳng trong ±2 kHz, sườn phải dốc thoải tới
  ≈ 2,5 kHz theo đáp ứng FIR (vùng chuyển tiếp 2,3–6 kHz). Đầu ra trùng bit với mô hình.

### Hình

| File | Chú thích đề xuất | Số đọc trên hình |
|---|---|---|
| `fig_thesis/xsim2_ddc_tone.png` | Mô phỏng XSim bộ hạ tần với IP thật. (a) Toàn cảnh: sin 33,25 kHz trộn với DDS −33 kHz cho thành phần 250 Hz cộng ảnh −66,25 kHz; FIR hạ mẫu 12 lần còn lại phức quay 250 Hz ở 8 kHz. (b) Phóng to lúc tín hiệu bắt đầu: `bb_tvalid` một xung mỗi 12 mẫu vào; đầu ra ổn định khi cửa sổ 72 hệ số nằm trọn trong tín hiệu. | f = 250,00 Hz; \|y\| = 1027 LSB; mẫu ra m sau mẫu vào 12m + 11, trễ 24 chu kỳ; ổn định từ m = 15 (mẫu vào 191) |
| `fig_thesis/xsim2_ddc_spectrum.png` | Phổ trước và sau DDC tính từ dữ liệu XSim. (a, b) Tone 33,25 kHz: đỉnh chuyển về 250 Hz, ảnh −66,25 kHz bị FIR nén còn −61,2 dB sau khi gập về −2,25 kHz. (c, d) Khung OFDM băng 31–35 kHz chuyển về băng gốc ±2 kHz; đường nét đứt là đáp ứng FIR tính từ hệ số của IP. | ảnh −61,2 dB; độ lợi FIR −6 dB (0,50); dải chặn ≤ −60 dB từ 6 kHz |
| `fig_thesis/xsim2_ddc_ofdm.png` | Khung OFDM (AWGN 30 dB) qua DDC thật: tín hiệu 96 kHz, đầu ra bộ trộn và băng gốc I/Q 8 kHz; vạch chấm đánh dấu ranh giới các ký hiệu (20 ms). | preamble bắt đầu tại 0 ms; 160 mẫu băng gốc/ký hiệu |

### Ảnh GUI cần chụp (phần A)

| Ảnh | Lệnh mở | Cửa sổ thời gian (mô phỏng) | Ghi chú |
|---|---|---|---|
| `Images/xsim_gui_A1_tone.png` | `sim\vivado\open_wave.bat A1_tone` | 17,2–36,2 µs (zoom đặt sẵn, bắt đầu 3 µs trước marker "tin hieu vao") | nhóm 2–5: x_in, LO cos/sin, mix I/Q (analog), `bb_tvalid`, bb I/Q giữ mẫu; 4 marker: tín hiệu vào 20,175 µs, mẫu ra đầu có tín hiệu 22,175 µs, ổn định 31,775 µs |
| `Images/xsim_gui_A2_ofdm.png` | `sim\vivado\open_wave.bat A2_ofdm` | toàn bộ (Zoom Fit, 0–1,4 ms); hoặc 228–247 µs quanh đầu preamble | nhóm 2, 4, 5 |

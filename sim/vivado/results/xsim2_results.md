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

## Phần B: CORDIC (cfo_atan dịch, cfo_rot quay) và bù CFO trong ofdm_sync_sc

Testbench `tb/tb_cordic_ip.v` (B1, B2) dùng hai IP thật `cfo_atan` (Translate, Word_Serial, đầu vào
SignedFraction 16 bit 2¹⁴ = 1, pha Scaled_Radians 2¹³ = π, không bù hệ số) và `cfo_rot` (Rotate,
Word_Serial, bù hệ số bằng Embedded_Multiplier). Cấu hình lấy từ `tcl/ofdm33_rx_bd.tcl`.
Testbench `tb/tb_sync_rot.v` (B3, dùng lại cho phần C) nối `rtl/ofdm_sync_sc.v` với hai IP như trong
block design. Đầu vào là băng gốc 8 kHz, sinh bằng mô hình DDC bit-exact (`sim/mc/rtl_model.ddc_ip`)
từ khung của link. CFO là dịch tần thuần trên tín hiệu giải tích ở dải thông. Chạy:
`vivado -mode batch -source sim/vivado/run_xsim2.tcl -tclargs part B`.

| Ca | Kích thích | Tham số tb |
|---|---|---|
| B1_atan | 16 góc k·22,5° × biên độ 8191, 4096, 1024, 128 (64 vectơ) | mode atan, gap 4 |
| B2_p20 / B2_m50 | âm 6000·e^{j(2πΔf n/8000 + 0,3)}, Δf = +20 / −50 Hz, 2176 mẫu; kênh phase = pha bù tính như ofdm_sync_sc (inc = round(−Δf/8000·2²²), 2²¹ = π, >> 8, cắt 14 bit) | mode rot, gap 0 |
| B3_p20 / B3_m50 | khung OFDM, CFO +20 / −50 Hz, SNR trong băng 25 dB, ADC −6 dBFS → DDC bit-exact | sp 16, thr 180, rmin 4000, nb on |

### Tự kiểm (PASS/FAIL)

| Tiêu chí | Kết quả |
|---|---|
| B1: sai số pha ≤ 2 LSB | PASS, max 2,00 LSB (0,044°) ở A = 128; max 1,0–1,2 LSB với A ≥ 1024 |
| B2: CFO dư ở đầu ra < 0,05 Hz và pha dư rms < 0,01 rad | PASS, +20 Hz → −0,0005 Hz, rms 6,7·10⁻⁴ rad; −50 Hz → −0,0008 Hz, rms 9,7·10⁻⁴ rad |
| B3: d1/d2/n0, đầu vào atan và 2176 từ cart/phase trùng mô hình bit-exact | PASS cả hai ca |
| B3: CFO ước lượng sai < 1 Hz | PASS, +20,256 Hz (đặt +20) và −50,003 Hz (đặt −50) |

### Số liệu

* **cfo_atan (B1):** trễ 22 chu kỳ (220 ns ở 100 MHz) từ bắt tay đầu vào tới `m_axis_dout_tvalid`.
  Sai số pha so với atan2 lệch âm trung bình −0,4…−0,6 LSB (Round_Mode = Truncate). So với mô hình hành vi
  `int(atan2/π·8192)` của `ref_model.cordic_atan` lệch tối đa 2 LSB, nên mô hình đó chỉ gần đúng.
* **Biên độ cfo_atan (sai khác so với dự kiến):** từ magnitude chia \|v\| (cùng thang 2¹⁴ = 1) ra
  **1,1643**, không phải 1,6468. 1,1643 = 1,6468/√2. Số này được ghi đúng như đo, chưa giải thích. RTL
  chỉ dùng trường pha [31:16], nên không ảnh hưởng tới link.
* **cfo_rot (B2):** trễ 25 chu kỳ, thông lượng 1 mẫu/28 chu kỳ (Word_Serial). Ở 8 kHz có 12 500 chu kỳ
  cho mỗi mẫu, dư rất nhiều. \|out\|/\|in\| = 0,9999 (0,99979–1,00000), tức hệ số CORDIC đã được bù.
  So với phép quay số thực bằng đúng pha đầu vào: rms 0,83 LSB, max 1,5 LSB.
* **Pha dư (B2):** độ dốc pha mở cuộn giảm từ +20,000 Hz xuống −0,0005 Hz và từ −50,000 Hz xuống
  −0,0008 Hz. Pha dư sau 2176 mẫu (272 ms) trôi tuyến tính tới −0,07° (+20 Hz) và −0,10° (−50 Hz). Lý do
  là inc được làm tròn về lưới 2²¹ = π và pha bị cắt 8 bit; độ lớn tương đương sai số tần dưới 0,001 Hz.
* **B3, đồng bộ + bù:**
  * +20 Hz: d1 747, d2 838 (plateau 92 mẫu), n0 = 800. Mô hình không nhiễu cho n0 = 801, lệch 1 mẫu.
    cfo_phase = 2655, Δf = 2655 × 0,00763 = **+20,26 Hz**.
  * −50 Hz: d1 747, d2 839, n0 = 801 (đúng). cfo_phase = −6554, Δf = **−50,00 Hz**. Ở ca này cfo_atan
    của IP lệch −1 LSB so với atan hành vi. Kênh phase vẫn trùng mô hình khi mô hình dùng cfo_phase
    của IP.
  * Độ trải lý thuyết của ước lượng Schmidl–Cox ở 25 dB là fs/(2πL)/√(L·SNR) ≈ 0,14 Hz rms, nên sai
    0,26 Hz nằm trong khoảng 2σ.
* **Chòm sao (B3, 16 ký hiệu × 56 sóng mang dữ liệu, cân bằng bằng LTF):**
  * Trước bù, +20 Hz quay 2,5 rad mỗi ký hiệu nên EVM là +1,5 dB (mất hoàn toàn); −50 Hz ra −3,4 dB.
  * Sau bù: −50 Hz đạt **−21,5 dB**; +20 Hz chỉ đạt −9,7 dB. Nguyên nhân là CFO dư +0,26 Hz làm các ký
    hiệu cuối quay tới ≈ 30°. `ofdm_eq_ctrl` chỉ dùng LTF và không bám pha bằng pilot, nên CFO dư tích
    lũy suốt khung. Đây là lý do cần LTF lặp (ltf_rep) cho khung dài.

### Hình

| File | Chú thích đề xuất | Số đọc trên hình |
|---|---|---|
| `fig_thesis/xsim2_cordic_atan.png` | Kiểm tra CORDIC dịch (cfo_atan, IP thật). (a) Giản đồ thời gian XSim: vectơ vào, `m_axis_dout_tvalid` sau 22 chu kỳ, pha ra 0, 1024, 2048… cho các góc 0°, 22,5°, 45°… (b) 64 vectơ thử: 16 góc × 4 biên độ. (c) Sai số pha so với atan2 nằm trong ±2 LSB. | trễ 22 clk = 220 ns; 1 LSB = 0,022°; max 2 LSB (A = 128), ≤ 1,2 LSB (A ≥ 1024) |
| `fig_thesis/xsim2_cordic_rot.png` | Bù lệch tần bằng CORDIC quay (cfo_rot, IP thật). (a) Âm phức có CFO +20 Hz; (b) pha bù tích lũy dạng răng cưa do ofdm_sync_sc tạo; (c) I/Q ra gần như hằng; (d) pha mở cuộn trước bù (dốc 2πΔf) và sau bù (phẳng) cho +20 và −50 Hz; (e) pha dư sau bù. | dốc +20,00 → −0,0005 Hz; −50,00 → −0,0008 Hz; pha dư rms 0,038° / 0,056°, max 0,071° / 0,101°; \|out\|/\|in\| = 0,9999 |
| `fig_thesis/xsim2_cfo_sync.png` | Đồng bộ Schmidl–Cox và bù CFO trên RTL với hai IP CORDIC (CFO +20 Hz, SNR 25 dB). (a) Băng gốc vào; (b) độ đo M = 2\|P\|/R vượt ngưỡng 0,70 trên plateau d1…d2; (c) pha bù đưa vào cfo_rot từ cfo_phase = 2655; (d) LTF và 16 ký hiệu dữ liệu (đã bỏ CP) trước và sau khi quay. | plateau 92 mẫu; n0 = 800 (thật 801); Δf = 20,26 Hz |
| `fig_thesis/xsim2_cfo_const.png` | Chòm sao QPSK sau FFT và cân bằng bằng LTF, trước và sau bù CFO (dữ liệu cart/rot từ XSim; màu chỉ số thứ tự ký hiệu). Với +20 Hz, CFO dư 0,26 Hz làm các ký hiệu cuối quay dần vì bộ cân bằng không bám pha bằng pilot. | EVM +1,5 → −9,7 dB (+20 Hz); −3,4 → −21,5 dB (−50 Hz) |

### Ảnh GUI cần chụp (phần B)

| Ảnh | Lệnh mở | Cửa sổ thời gian (mô phỏng) | Ghi chú |
|---|---|---|---|
| `Images/xsim_gui_B1_atan.png` | `sim\vivado\open_wave.bat B1_atan` | 0,315–2,915 µs (zoom đặt sẵn) | nhóm 2–3; marker "vao dau" 0,415 µs và "ra dau" 0,635 µs, cách nhau 22 clk; `at_phase_h` dạng analog đi bậc 1024 LSB/vectơ |
| `Images/xsim_gui_B2_p20.png` | `sim\vivado\open_wave.bat B2_p20` | Zoom Fit (0–610 µs) | nhóm 4–5: I/Q vào hình sin, phase răng cưa, I/Q ra phẳng; muốn nhìn trễ 25 clk thì dùng zoom đặt sẵn quanh marker "vao dau"/"ra dau" (0,415 / 0,665 µs) |
| `Images/xsim_gui_B3_p20.png` | `sim\vivado\open_wave.bat B3_p20` | 89–199 µs (zoom đặt sẵn quanh "n0 that" 129,1 µs) | nhóm 3–4: M×256 vượt thr = 180, `above`, `plateau`, `trigger`; marker d1/d2 là thời điểm tính độ đo của cửa sổ kết thúc tại d + 127; nhóm 5: cfo_phase = 2655 |
| `Images/xsim_gui_B3_m50.png` | `sim\vivado\open_wave.bat B3_m50` | như B3_p20 | cfo_phase = −6554 |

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
| B3_p20 / B3_m30 / B3_m50 | khung OFDM, CFO +20 / −30 / −50 Hz, SNR trong băng 25 dB, ADC −6 dBFS → DDC bit-exact | sp 16, thr 180, rmin 4000, nb on |

### Tự kiểm (PASS/FAIL)

| Tiêu chí | Kết quả |
|---|---|
| B1: sai số pha ≤ 2 LSB | PASS, max 2,00 LSB (0,044°) ở A = 128; max 1,0–1,2 LSB với A ≥ 1024 |
| B2: CFO dư ở đầu ra < 0,05 Hz và pha dư rms < 0,01 rad | PASS, +20 Hz → −0,0005 Hz, rms 6,7·10⁻⁴ rad; −50 Hz → −0,0008 Hz, rms 9,7·10⁻⁴ rad |
| B3: d1/d2/n0, đầu vào atan và 2176 từ cart/phase trùng mô hình bit-exact | PASS cả ba ca |
| B3: CFO ước lượng sai < 1 Hz | PASS, +20,256 Hz (đặt +20), −30,029 Hz (đặt −30), −50,003 Hz (đặt −50) |

### Số liệu

* **cfo_atan (B1):** trễ 22 chu kỳ (220 ns ở 100 MHz) từ bắt tay đầu vào tới `m_axis_dout_tvalid`.
  Sai số pha so với atan2 lệch âm trung bình −0,4…−0,6 LSB (Round_Mode = Truncate). So với mô hình hành vi
  `int(atan2/π·8192)` của `ref_model.cordic_atan` lệch tối đa 2 LSB, nên mô hình đó chỉ gần đúng.
* **Biên độ cfo_atan (sai khác so với dự kiến):** magnitude chia \|v\| (cùng thang 2¹⁴ = 1) ra
  **1,1643**, không phải 1,6468.
  * Theo từng vectơ: với A ≥ 1024 tỉ số nằm trong 1,1641–1,1644; với A = 128 trong 1,158–1,166 (do
    lượng tử hóa). Vậy đây là hằng số, không phụ thuộc góc.
  * tb tính \|v\| = hypot(x, y) từ đúng các từ x, y đã gửi vào IP, nên không phải lỗi tính toán ở tb.
  * PG105 (mục "Rectangular to Polar Translation" và Example 2) ghi X_OUT = Zi·Mag(X_IN, Y_IN), cùng định
    dạng 1QN với đầu vào (2 bit nguyên, 16 bit ⇒ 2¹⁴ = 1). Theo tài liệu thì phải ra 1,647.
  * Giá trị đo 1,1644 = 1,6468/√2. Tài liệu không giải thích hệ số 1/√2 này.
  * Giả thuyết (chưa kiểm chứng): IP chia trước cho √2 để √2·Zi = 2,33 vẫn nằm trong dải ±2 của định
    dạng 2 bit nguyên. Có thể kiểm bằng C model bit-accurate trong `cordic_v6_0/cmodel` (chưa làm).
  * RTL chỉ dùng trường pha [31:16], nên không ảnh hưởng tới link.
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
  * −30 Hz: d1 749, d2 835, n0 = 800 (thật 799). cfo_phase = −3936, Δf = **−30,03 Hz**. IP lệch −1 LSB
    so với atan hành vi.
  * Độ trải lý thuyết của ước lượng Schmidl–Cox ở 25 dB là fs/(2πL)/√(L·SNR) ≈ 0,14 Hz rms, nên sai
    0,26 Hz nằm trong khoảng 2σ.
* **Chòm sao (B3, 16 ký hiệu × 56 sóng mang dữ liệu).** Ba cột trong hình:
  * Trước bù: dữ liệu cart, cân bằng bằng LTF.
  * Sau bù CFO: dữ liệu rot của cfo_rot, cân bằng bằng LTF.
  * Sau bám pha pilot: D = Z·C* của `ofdm_qpsk_demap`, với C nội suy tuyến tính từ 2 pilot kề nhau.
    Đường đi: FFT không chia tỉ lệ có làm tròn (xấp xỉ IP xfft, như `rtl_model.rot_fft`), rồi
    `ofdm_eq_ctrl` (`rtl_model.eq`), `eq_mult` (`ref_model.cmpy_model`) và phép tính của demap. Ba bước
    sau là bit-exact; bit cứng của D trùng `ref_model.demap_model`. D được chuẩn hóa về năng lượng 1.

  | CFO | trước bù | sau bù CFO | sau bám pha pilot |
  |---|---|---|---|
  | +20 Hz | +1,5 dB | −9,7 dB | **−19,9 dB** |
  | −30 Hz | +5,2 dB | −20,9 dB | **−20,0 dB** |
  | −50 Hz | −3,4 dB | −21,5 dB | **−20,0 dB** |

  * Với +20 Hz, CFO dư +0,26 Hz làm các ký hiệu cuối quay tới ≈ 30° sau khi cân bằng bằng LTF
    (`ofdm_eq_ctrl` chỉ dùng LTF). Phép bám pha bằng pilot trong `ofdm_qpsk_demap` sửa phần quay này,
    nên EVM về −19,9 dB.
  * Với −30 và −50 Hz, CFO dư chỉ 0,03 và 0,004 Hz. Bám pha pilot tốn khoảng 1 dB (−21,5 → −20,0 dB) vì
    C được nội suy từ pilot có nhiễu.
  * Trước bù, ca −50 Hz đỡ hơn ca −30 Hz: chu kỳ ký hiệu là 20 ms (160 mẫu), nên 50 Hz làm pha quay đúng
    2π·50·0,02 = 2π mỗi ký hiệu. Giữa các ký hiệu không còn quay pha tích lũy, chỉ còn ICI (50 Hz = 0,8
    khoảng cách sóng mang 62,5 Hz) làm bông chòm sao. Với −30 Hz pha quay 1,2π mỗi ký hiệu nên chòm sao
    bị xóa hoàn toàn (+5,2 dB).

### Hình

| File | Chú thích đề xuất | Số đọc trên hình |
|---|---|---|
| `fig_thesis/xsim2_cordic_atan.png` | Kiểm tra CORDIC dịch (cfo_atan, IP thật). (a) Giản đồ thời gian XSim: vectơ vào, `m_axis_dout_tvalid` sau 22 chu kỳ, pha ra 0, 1024, 2048… cho các góc 0°, 22,5°, 45°… (b) 64 vectơ thử: 16 góc × 4 biên độ. (c) Sai số pha so với atan2 nằm trong ±2 LSB. | trễ 22 clk = 220 ns; 1 LSB = 0,022°; max 2 LSB (A = 128), ≤ 1,2 LSB (A ≥ 1024) |
| `fig_thesis/xsim2_cordic_rot.png` | Bù lệch tần bằng CORDIC quay (cfo_rot, IP thật). (a) Âm phức có CFO +20 Hz; (b) pha bù tích lũy dạng răng cưa do ofdm_sync_sc tạo; (c) I/Q ra gần như hằng; (d) pha mở cuộn trước bù (dốc 2πΔf) và sau bù (phẳng) cho +20 và −50 Hz; (e) pha dư sau bù. | dốc +20,00 → −0,0005 Hz; −50,00 → −0,0008 Hz; pha dư rms 0,038° / 0,056°, max 0,071° / 0,101°; \|out\|/\|in\| = 0,9999 |
| `fig_thesis/xsim2_cfo_sync.png` | Đồng bộ Schmidl–Cox và bù CFO trên RTL với hai IP CORDIC (CFO +20 Hz, SNR 25 dB). (a) Băng gốc vào; (b) độ đo M = 2\|P\|/R vượt ngưỡng 0,70 trên plateau d1…d2; (c) pha bù đưa vào cfo_rot từ cfo_phase = 2655; (d) LTF và 16 ký hiệu dữ liệu (đã bỏ CP) trước và sau khi quay. | plateau 92 mẫu; n0 = 800 (thật 801); Δf = 20,26 Hz |
| `fig_thesis/xsim2_cfo_const.png` | Chòm sao QPSK từ dữ liệu cart/rot của XSim, CFO +20, −30, −50 Hz (SNR 25 dB; màu là thứ tự ký hiệu). Cột trái: trước bù, cân bằng bằng LTF. Cột giữa: sau bù CFO bằng cfo_rot, cân bằng bằng LTF; với +20 Hz, CFO dư 0,26 Hz làm các ký hiệu cuối quay dần. Cột phải: sau bám pha pilot của ofdm_qpsk_demap (D = Z·C*), phần quay dư được sửa. Ở −50 Hz pha quay đúng 2π mỗi ký hiệu 20 ms, nên trước bù chỉ còn ICI (50 Hz = 0,8 Δf). | EVM trước / sau bù / sau pilot: +1,5 / −9,7 / −19,9 dB (+20 Hz); +5,2 / −20,9 / −20,0 dB (−30 Hz); −3,4 / −21,5 / −20,0 dB (−50 Hz) |

### Ảnh GUI cần chụp (phần B)

| Ảnh | Lệnh mở | Cửa sổ thời gian (mô phỏng) | Ghi chú |
|---|---|---|---|
| `Images/xsim_gui_B1_atan.png` | `sim\vivado\open_wave.bat B1_atan` | 0,315–2,915 µs (zoom đặt sẵn) | nhóm 2–3; marker "vao dau" 0,415 µs và "ra dau" 0,635 µs, cách nhau 22 clk; `at_phase_h` dạng analog đi bậc 1024 LSB/vectơ |
| `Images/xsim_gui_B2_p20.png` | `sim\vivado\open_wave.bat B2_p20` | Zoom Fit (0–610 µs) | nhóm 4–5: I/Q vào hình sin, phase răng cưa, I/Q ra phẳng; muốn nhìn trễ 25 clk thì dùng zoom đặt sẵn quanh marker "vao dau"/"ra dau" (0,415 / 0,665 µs) |
| `Images/xsim_gui_B3_p20.png` | `sim\vivado\open_wave.bat B3_p20` | 89–199 µs (zoom đặt sẵn quanh "n0 that" 129,1 µs) | nhóm 3–4: M×256 vượt thr = 180, `above`, `plateau`, `trigger`; marker d1/d2 là thời điểm tính độ đo của cửa sổ kết thúc tại d + 127; nhóm 5: cfo_phase = 2655 |
| `Images/xsim_gui_B3_m50.png` | `sim\vivado\open_wave.bat B3_m50` | như B3_p20 | cfo_phase = −6554 |
| `Images/xsim_gui_B3_m30.png` (tùy chọn) | `sim\vivado\open_wave.bat B3_m30` | như B3_p20 | cfo_phase = −3936 |

## Phần C: Schmidl–Cox ở SNR thấp, cổng rmin, loại băng hẹp, đường Pd

Testbench `tb/tb_sync_rot.v` (như B3): `rtl/ofdm_sync_sc.v` cùng `cfo_atan` và `cfo_rot` là IP thật.
Kích thích lấy từ `py/xsim2_vec.py` (`link_bb`): khung của link, AWGN với SNR trong băng định nghĩa như
`sim/mc`, ADC chuẩn −6 dBFS, rồi qua DDC bit-exact. Không có CFO. Tham số mặc định: thr 180 (0,703),
nb on, rmin 4000. Mỗi ca XSim được so với mô hình bit-exact `sim/mc/rtl_model.sync` chạy trên cùng file
`bb.hex`. Đường Pd lấy từ `py/xsim2_pd.py`: cũng mô hình bit-exact đó, cùng bộ sinh kích thích. Chạy:
`vivado -mode batch -source sim/vivado/run_xsim2.tcl -tclargs part C`, sau đó
`python sim/vivado/py/xsim2_pd.py 1000 2000` (37 s trên 14 tiến trình) và `python sim/vivado/py/fig_xsim2.py C`.

| Ca | Kích thích | Tham số |
|---|---|---|
| C1_25 / 15 / 10 / 05 | khung, SNR 25 / 15 / 10 / 5 dB (seed 41–44, cố định trước khi chạy) | thr 180, rmin 4000, nb on |
| C2_noise | chỉ có nhiễu, 500 ms, đỉnh −6 dBFS | như trên |
| C3_rmin2000 / C3_rmin500 | khung SNR 15 dB, ADC ×0,011 (≈ −45 dBFS) ⇒ R trên plateau ≈ 1500 | rmin 2000 / 500 |
| C4_nb_on / C4_nb_off | khung SNR 20 dB; chùm âm 33,5 kHz (+500 Hz băng gốc) dài 25 ms, rms gấp 2 lần khung, kết thúc 150 ms trước preamble | nb_off 0 / 1 |
| C5_thr180 / 150 / 128 | khung SNR 6 dB, seed 79 (minh họa: seed đầu tiên ≥ 70 mà mô hình bỏ lỡ ở thr 180 nhưng bắt được ở thr 150) | thr 180 / 150 / 128 |

### Tự kiểm (PASS/FAIL)

| Tiêu chí | Kết quả |
|---|---|
| Mỗi ca: quyết định XSim (số khung, d1/d2/n0) = mô hình bit-exact | PASS 12/12 |
| C1 25 dB: phát hiện, \|n0 − n0 thật\| ≤ 2 | PASS, n0 = 799 = n0 thật |
| C2: không kích hoạt, M < ngưỡng | PASS, M lớn nhất 0,375 |
| C3: rmin trên R của plateau thì chặn, rmin dưới thì bắt được | PASS (R plateau ≈ 1500: rmin 2000 bỏ lỡ, rmin 500 bắt được) |
| C4: nb on bỏ qua chùm âm và bắt khung thật; nb off kích hoạt nhầm | PASS |

### Bảng theo ca (XSim)

| Ca | SNR | thr / rmin / nb | Phát hiện | Sai n0 (mẫu) | CFO ước lượng (thật 0) | Plateau (mẫu) | Ghi chú |
|---|---|---|---|---|---|---|---|
| C1_25 | 25 dB | 180 / 4000 / on | có | 0 | +0,41 Hz | 81 | M ≈ 1,00 |
| C1_15 | 15 dB | 180 / 4000 / on | có | −2 | −1,42 Hz | 75 | M ≈ 0,99 |
| C1_10 | 10 dB | 180 / 4000 / on | có | +3 | −0,79 Hz | 65 | M ≈ 0,88 |
| C1_05 | 5 dB | 180 / 4000 / on | **không** | – | – | – | M lớn nhất 0,68 < 0,70 (Pd ở 5 dB = 0,54) |
| C2_noise | – | 180 / 4000 / on | không (đúng) | – | – | – | M trung bình 0,12, 99 % 0,31, lớn nhất 0,38 |
| C3_rmin2000 | 15 dB, −45 dBFS | 180 / 2000 / on | **không** | – | – | – | R plateau ≈ 1500 < rmin; M vẫn 0,95 |
| C3_rmin500 | 15 dB, −45 dBFS | 180 / 500 / on | có | −2 | −0,70 Hz | 75 | |
| C4_nb_on | 20 dB + âm | 180 / 4000 / on | có | −1 | −0,63 Hz | 78 | chùm âm bị loại (\|P32\|/\|P\| ≈ 1) |
| C4_nb_off | 20 dB + âm | 180 / 4000 / off | **không** | – | – | – | khung giả n0 = 223 (trong chùm âm, plateau 124 mẫu), bận 355 ms, che mất preamble thật |
| C5_thr180 | 6 dB | 180 / 4000 / on | không | – | – | – | M lớn nhất 0,698, sát ngưỡng 0,703 |
| C5_thr150 | 6 dB | 150 / 4000 / on | có | +9 | +3,97 Hz | 50 | |
| C5_thr128 | 6 dB | 128 / 4000 / on | có | +11 | +3,97 Hz | 68 | |

### Số liệu

* **Pd (mô hình bit-exact, 1000 lần thử mỗi điểm, chung một nhiễu cho cả ba ngưỡng):**
  * thr 180: 0,005 / 0,032 / 0,186 / 0,544 / 0,915 / 0,998 ở 2 / 3 / 4 / 5 / 6 / 7 dB; **Pd = 0,9 ở 5,96 dB**.
  * thr 150: Pd = 0,9 ở 3,88 dB.
  * thr 128: Pd = 0,9 ở 2,47 dB.
  * Như vậy hạ ngưỡng 180 → 150 được ≈ 2,1 dB, 180 → 128 được ≈ 3,5 dB.
  * So với `sim/mc/results/sync.dat` (chuỗi đầy đủ, 300 lần thử, thr 180): hai đường trùng nhau trong
    khoảng tin cậy. Ở 5 dB là 0,54 so với 0,61; ở 6 dB là 0,92 so với 0,91.
* **Báo động giả** (`results/xsim2_pd_fa.txt`, 2000 × 500 ms = 1000 s nhiễu, đỉnh −6 dBFS):
  * thr 180 và 150: 0 lần.
  * thr 128: 1 lần, tức 3,6 lần/giờ.
  * M lớn nhất trên nhiễu là 0,52, nằm giữa 0,50 (thr 128) và 0,59 (thr 150).
* **Sai số khi phát hiện (thr 180):** CFO rms 3,1 Hz ở 5 dB, 2,0 Hz ở 8 dB, 1,6 Hz ở 10 dB.
  σ(n0) 9,3 mẫu ở 5 dB, 2,6 mẫu từ 8 dB. Ở SNR thấp plateau ngắn lại: trung bình 21 mẫu ở 5 dB, 61 mẫu
  ở 10 dB. Vì n0 là điểm giữa plateau, sai số n0 tăng khi plateau ngắn.
* **C3, bài học từ bể nước:** khi tín hiệu yếu (−45 dBFS), M trên preamble vẫn 0,95. Nhưng R ≈ 1500 nhỏ
  hơn rmin 2000 nên không có mẫu nào "above", khung bị bỏ lỡ dù SNR 15 dB. Ngược lại, trong khoảng lặng
  M cũng chạm 0,70–0,74 (nhiễu lượng tử hóa của băng gốc chỉ vài LSB có tương quan). Ở đó chính cổng
  rmin (R lặng ≈ 200–270 < 500) chặn kích hoạt nhầm. rmin phải đặt giữa R lúc lặng và R trên plateau.
* **C4:** chùm âm cho M ≈ 1,00 và \|P32\|/\|P\| ≈ 1,0 (> 0,625); preamble cho \|P32\|/\|P\| ≈ 0,02–0,1.
  * Với nb off: chùm âm 25 ms ngắn hơn MAXP = 256 mẫu (32 ms), nên plateau kết thúc và FSM xuất một khung
    giả. Trong 355 ms xuất khung đó, preamble thật đến và bị bỏ lỡ.
  * Với nb on: khung thật được bắt, n0 sai −1.
  * Chùm âm dài hơn 32 ms không gây khung giả (FSM bỏ plateau quá dài), nhưng chặn bắt khung trong suốt
    thời gian có âm.

### Hình

| File | Chú thích đề xuất | Số đọc trên hình |
|---|---|---|
| `fig_thesis/xsim2_sc_snr.png` | Độ đo Schmidl–Cox M = 2\|P\|/R của RTL (XSim) quanh preamble ở SNR 25, 15, 10, 5 dB, ngưỡng 180/256. Vùng xanh: mẫu thỏa cả ba điều kiện (M ≥ ngưỡng, R ≥ rmin, kiểm tra băng hẹp). Vạch đỏ: n0 ước lượng. | plateau 81 / 75 / 65 mẫu; sai n0 0 / −2 / +3; 5 dB: M lớn nhất 0,68 < 0,70, không phát hiện |
| `fig_thesis/xsim2_sc_noise_rmin.png` | (a) Chỉ có nhiễu: M dao động quanh 0,12, không chạm ngưỡng. (b–d) Tín hiệu yếu −45 dBFS, SNR 15 dB: R trên plateau ≈ 1500 nằm dưới rmin = 2000 nên khung bị bỏ lỡ dù M = 0,95. Với rmin = 500 khung được bắt, đồng thời các đoạn lặng có M chạm ngưỡng vẫn bị chặn vì R ≈ 250. | M nhiễu: trung bình 0,12, lớn nhất 0,38; R lặng 200–270, R plateau ≈ 1500 |
| `fig_thesis/xsim2_sc_nb.png` | Loại nhiễu băng hẹp: chùm âm 25 ms mạnh gấp 2 lần khung, kết thúc 150 ms trước preamble. Cả âm và preamble cho M ≈ 1, nhưng chỉ âm có \|P32\|/\|P\| ≈ 1. Khi tắt kiểm tra (nb_off = 1), bộ đồng bộ kích hoạt nhầm trên âm và bận 355 ms nên bỏ lỡ khung thật. Khi bật, khung thật được bắt đúng. | n0 giả 223; n0 thật 1599, ước lượng 1598 |
| `fig_thesis/xsim2_sc_pd.png` | (a) Xác suất phát hiện theo SNR trong băng của mô hình bit-exact `ofdm_sync_sc` với ngưỡng 180, 150, 128 (1000 lần thử mỗi điểm, dải tin cậy Wilson 95 %). Nét chấm: kết quả `sim/mc` của chuỗi đầy đủ. Tam giác: quyết định của các ca XSim C1, C5 (trùng mô hình). (b) CFO rms và độ lệch chuẩn n0 khi phát hiện, thr 180. | Pd = 0,9 ở 5,96 / 3,88 / 2,47 dB |

### Ảnh GUI cần chụp (phần C)

Mỗi mẫu băng gốc là 160 ns thời gian mô phỏng.

| Ảnh | Lệnh mở | Cửa sổ thời gian (mô phỏng) | Ghi chú |
|---|---|---|---|
| `Images/xsim_gui_C1_10.png` | `sim\vivado\open_wave.bat C1_10` | zoom đặt sẵn quanh "n0 that" | nhóm 3–4: `metric_x256` (analog) vượt thr = 180, `above`, `plateau`, `trigger` |
| `Images/xsim_gui_C1_05.png` | `sim\vivado\open_wave.bat C1_05` | 88,8–198,8 µs (zoom đặt sẵn, "n0 that" 128,8 µs) | `metric_x256` đạt tối đa 174 < 180, `above` luôn 0 |
| `Images/xsim_gui_C3_rmin2000.png` | `sim\vivado\open_wave.bat C3_rmin2000` | 89,1–199,1 µs | `R_h` (analog) dưới `rmin` = 2000, `r_ge_rmin` = 0 trong khi `m_ge_thr` = 1 |
| `Images/xsim_gui_C4_nb_off.png` | `sim\vivado\open_wave.bat C4_nb_off` | 20–80 µs (kéo chọn quanh marker "d1" 45,9 µs, "kich hoat" 68,3 µs) | `qp_x256` ≈ 256 > 160 nhưng `nb_off` = 1 ⇒ `above` = 1, kích hoạt nhầm |
| `Images/xsim_gui_C4_nb_on.png` | `sim\vivado\open_wave.bat C4_nb_on` | 20–80 µs cho chùm âm (`nb_pass` = 0); zoom đặt sẵn 216,8–326,8 µs cho khung thật | |
| `Images/xsim_gui_C2_noise.png` | `sim\vivado\open_wave.bat C2_noise` | Zoom Fit | `metric_x256` < 100, `above` luôn 0 |

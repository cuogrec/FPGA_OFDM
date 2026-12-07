# Đo kênh thủy âm ngoài hồ (ZCU104, app rev 3.8)

**Mục tiêu:** mang về dữ liệu đặc tính kênh hồ (đáp ứng xung, trải trễ, đáp ứng tần số, Doppler, suy hao theo cự ly, nhiễu nền), **không** đặt mục tiêu giải mã được ở mọi cự ly.

**Điều kiện:** không có khuếch đại phát, máy thu duy nhất là FPGA (băng gốc 8 kHz quanh 33 kHz), không có oscilloscope.

**Nguyên tắc:**

- Dùng tín hiệu biên độ không đổi (tone, chirp): ở cùng biên độ đỉnh, công suất trung bình lớn hơn OFDM 7–9 dB, chirp còn có độ lợi xử lý 26 dB. OFDM chỉ để thử giải mã ở cự ly ngắn.
- **AGC tắt, mức cố định** (`gain_shift`, `rmin`), như cấu hình đã chứng minh ở bể. Mặc định `T.rmin = 'auto'` (luật trong `matlab/rmin_rule.m`, dùng chung với `ofdm33_gui`):
  - sau lệnh `n` ở H0, **chưa có mức tín hiệu**: `rmin = 8 x R_noise` (như app tự đặt; `R_noise` đọc từ dòng `Noise:`);
  - sau tone H1, **có mức tín hiệu**: `rmin = sqrt(R_noise x R_signal)`, với `R_signal = 128 x rms²` của tín hiệu OFDM, ước từ `|bb|` của tone trừ 8 dB (nhân thêm `T.amp_ofdm / T.amp_tone`). `test_ho` gửi lại `r` trước H2/H3.
  - `R = 128 x rms²` là tổng `|bb|²` trên cửa sổ 128 mẫu của bộ phát hiện khung, cùng định nghĩa với `R_noise` của app.
  - Muốn cố định thì gán một số, ví dụ `T.rmin = 300000`.
  - Luật cũ `1,4 x R_noise` gây bắt nhầm ở bể (07/12/2026: khung `[BAD]` seq 81/205, sửa ~225 bit khi không phát) nên đã bỏ; `T.rmin_k` không còn.
- Ghi đủ metadata. Dữ liệu không có cự ly và độ sâu đi kèm thì gần như vô dụng.

Công cụ (do Claude Code làm theo `docs/CLAUDE_TASK_HO.md`): `make_probe.m`, `run_tx.m` chế độ `'probe'`, `test_ho.m`, `lake_channel.m`, `lake_summary.m`, `lake_selftest.m`, lệnh `D` + XSCT.

---

## 1. Diễn tập ở bể (bắt buộc trước khi đi)

| # | Việc | Đạt khi |
|---|---|---|
| 1 | `lake_selftest` | mọi dòng PASS |
| 2 | Lưu lại file `.elf` rev 3.7 đang dùng; chép `sw/ofdm33_app.c` vào workspace Vitis, build, nạp. Tera Term `h` | thấy "rev 3.8"; `rx_log('d','npkt',4)` chạy như cũ |
| 3 | Tera Term `D`, 4 → đóng Tera Term → `xsct sw/tools/get_raw.tcl <addr> 16384 t.bin`; sau đó thử 64 gói (262 144 từ) | có dòng `GET_RAW_OK`; ghi lại `target`, `method`, `ms`. Nếu chỉ chạy được kiểu `stop-mrd-con`, kiểm tra app vẫn trả lời sau khi đọc. Hỏng thì ra hồ dùng UART |
| 3b | `rx_log('d','npkt',16,'xsct',true,'analyze_lake',true)` | ra `.bin` và kết quả `lake_channel` |
| 4 | `test_ho.m` ở 80 cm, `T.tag = 'be_dientap'`, đủ H0–H3 | `excess20` khoảng 0,4 ms, SNR khoảng 25–30 dB, CFO std khoảng 0,1 Hz (khớp các lần đo bể trước) |
| 5 | Lặp H2 với `T.amp_probe = 0.02` rồi `0.01` | vẫn tìm thấy chirp (chế độ SNR thấp) trong khi OFDM đã hỏng: chứng minh đo được ở xa |
| 6 | Chạy một lần với `T.tx_local = false` | quen quy trình hai nơi (một người phát, một người thu) |
| 7 | Bấm giờ một điểm đo | dùng để lập lịch ở mục 4 |
| 8 | `lake_summary` trên dữ liệu diễn tập | ra hình và bảng, không lỗi |

---

## 2. Mang theo

**Thiết bị:** ZCU104 + nguồn 12 V; cáp micro-USB JTAG/UART; mạch NE5532 + module PCM1808 + dây PMOD; Focusrite + cáp; hai BII-7511H với **cáp dài (ghi độ dài)**; laptop + sạc; laptop thứ hai nếu đặt hai nơi; ổ cắm kéo dài.

**Đo đạc:** dây đo có vạch mỗi mét (hoặc thước dây dài, máy đo laser, GPS điện thoại); dây dọi có vạch để đo độ sâu nước và độ sâu đầu dò; nhiệt kế; cọc hoặc giá để cố định đầu dò; vật nặng; dây buộc.

**Khác:** băng dính điện, túi chống nước, khăn, USB để sao lưu dữ liệu, phiếu ghi in sẵn (mục 6) + bút, điện thoại để chụp ảnh và quay video bố trí.

**Phần mềm trên laptop (kiểm tra trước):** bitstream hiện tại + app rev 3.8 build sẵn; Vitis/XSCT; MATLAB với repo mới nhất; `probe.wav` + `probe_meta.mat`; Tera Term (dự phòng).

---

## 3. Bố trí

**Kiểu A, cùng một chỗ** (cả hai cáp đầu dò về một laptop, `T.tx_local = true`): `test_ho.m` tự phát và tự thu, ít người, ít sai sót. Cự ly bị giới hạn bởi độ dài cáp.

**Kiểu B, hai nơi** (`T.tx_local = false`): bên phát chạy `run_tx.m` theo lời nhắc của kịch bản, liên lạc bằng điện thoại. Đo được xa hơn. **Hai laptop có đồng hồ độc lập, nên CFO đo được gồm cả lệch đồng hồ.**

**Đầu dò:**

- Ưu tiên **cố định** vào cọc hoặc cầu cảng. Treo từ thuyền trôi sẽ tạo Doppler giả. Nếu buộc phải dùng thuyền: neo lại, treo vật nặng, ghi `T.mount = 'thuyen'`.
- Hai đầu dò cùng độ sâu, khoảng giữa cột nước: cách mặt nước ít nhất 0,5–1 m và cách đáy ít nhất 0,5 m nếu được. Ghi độ sâu thật đo bằng dây dọi.
- Đường thẳng giữa hai đầu dò không có vật cản (thuyền, cọc).

---

## 4. Các điểm đo và lịch

| Điểm | Cự ly | Ghi chú |
|---|---|---|
| P0 | 1 m | **kiểm tra đầu buổi** (mục 5.1), chưa phải điểm đo |
| P1–P6 | 2, 5, 10, 20, 30, 50 m | điểm đo chính |
| P7… | 75, 100, 150 m… | tiếp tục chừng nào H1 còn thấy tone hoặc H2 còn thấy chirp, hoặc tới giới hạn cáp |
| Lặp | một điểm giữa (ví dụ 10 m) vào cuối buổi | đo độ ổn định của kênh theo thời gian trong buổi |

Một điểm mất khoảng 7–9 phút chạy kịch bản (dump qua UART) cộng 5–10 phút di chuyển và cố định. Với 7–8 điểm, dự trù **2,5–3 giờ** kể cả lắp đặt. Dùng XSCT thì nhanh hơn khoảng 2 phút mỗi điểm.

---

## 5. Quy trình

### 5.1 Đầu buổi (P0, 1 m)

1. Windows Sound → Focusrite → **24 bit, 96000 Hz**.
2. Bật bo, nạp bitstream + app rev 3.8; Tera Term `s` để xem trạng thái, rồi **đóng Tera Term** trước khi chạy MATLAB.
3. Phát tone `S.amp = 0.3`, chạy `l`: phải thấy khoảng **−10 đến −20 dBFS** và độ lệch tần vài Hz. Không thấy gì thì kiểm tra dây, kênh L/R (`c`), Focusrite, chưa đổ lỗi cho hồ.
4. Đo nhiễu `n`, đọc mức nhiễu nền.
5. Chụp ảnh bố trí.

### 5.2 Mỗi điểm đo

1. Cố định đầu dò, đo cự ly, độ sâu nước, độ sâu hai đầu dò, nhiệt độ; điền phiếu ghi.
2. Sửa khối THIẾT LẬP của `test_ho.m`: `T.tag = 'ho_P3_10m'`, `T.dist_m`, `T.depth_tx_m`, `T.depth_rx_m`, `T.water_m`, `T.temp_c`, `T.mount`, `T.note`. Nếu XSCT đã chạy được ở buổi diễn tập: `T.use_xsct = true`, `T.npkt = 64`, `T.ndump = 1` (33 s liên tục, khoảng 80 chirp, thống kê biến đổi theo thời gian tốt hơn nhiều so với 2 × 8 s).
3. Chạy `test_ho`. Kịch bản làm lần lượt:
   - **H0 nhiễu:** không phát, đo mức nhiễu và ghi 2 s im lặng.
   - **H1 tone:** tone biên độ 0,9 trong khoảng 40 s, theo dõi mức, CFO, độ ổn định.
   - **H2 probe:** phát vòng thăm dò 4 s liên tục, 2 lần `d` 16 gói, phân tích bằng `lake_channel`.
   - **H3 OFDM:** 60 khung thử có FEC, đếm khung đúng và bit sửa.
4. Đọc bảng tóm tắt in ra. **Xem ngay ba cảnh báo:** bão hòa, không thấy chirp, `excess20` > 4 ms.
5. Sao lưu thư mục `data/ho_<ngày>` sang USB.

### 5.3 Chỉnh mức

| Tình huống | Làm gì |
|---|---|
| Đỉnh ADC > −6 dBFS (thường ở 1–5 m) | giảm `T.amp_*` (0,3 → 0,1) hoặc giảm `T.gain`; ghi lại giá trị đã dùng |
| Nhiễu nền ở H0 dưới khoảng 1 LSB rms (ở bể với `gain` 4 đo được khoảng 1,9 LSB) | tăng `T.gain` thêm 1 bước; khuếch đại số không tăng SNR nhưng tránh để sai số cắt về 16 bit lấn nhiễu thật. Kiểm tra lại bão hòa ở H1 |
| H0 có bắt nhầm khung | đặt `T.rmin` cố định lớn hơn (H0 dùng 8 x R_noise); H3 chỉ là thử, không ảnh hưởng phép đo kênh |
| OFDM mất khung dù tone còn mạnh | giảm `T.rmin` về khoảng 4 lần mức nhiễu `n`, chừa ít nhất 10 dB dưới tín hiệu |

### 5.4 Dự phòng: không chạy được MATLAB điều khiển UART

1. Bên phát: `run_tx.m` với `S.mode = 'probe'`, `S.amp = 0.9`, `S.loop = Inf`.
2. Tera Term: *File → Log* bật ghi; gõ `n`; gõ `d`, nhập 16; chờ `RAW_END`; lặp lại một lần; tắt log.
3. Đổi bên phát sang `S.mode = 'tone'`; Tera Term gõ `m` khoảng 30 s, bấm phím để dừng.
4. Đặt tên file log theo điểm đo; ghi phiếu. Phân tích sau bằng `lake_channel('<log>.txt', opt)` và `read_tone_log`.

---

## 6. Phiếu ghi (in ra, điền tay)

| Điểm | Giờ | Cự ly (m) | Sâu nước (m) | Sâu TX (m) | Sâu RX (m) | Cách treo | Nhiệt độ nước (°C) | Gió / sóng / mưa | Tag | amp | gain | rmin | Ghi chú (thuyền máy, nguồn nhiễu…) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| P0 | | 1 | | | | | | | | | | | |
| P1 | | 2 | | | | | | | | | | | |
| P2 | | 5 | | | | | | | | | | | |
| P3 | | 10 | | | | | | | | | | | |
| P4 | | 20 | | | | | | | | | | | |
| P5 | | 30 | | | | | | | | | | | |
| P6 | | 50 | | | | | | | | | | | |
| P7 | | | | | | | | | | | | | |
| Lặp | | | | | | | | | | | | | |

Tốc độ âm tham khảo theo nhiệt độ nước ngọt: khoảng 1466 m/s ở 15 °C, khoảng 1482 m/s ở 20 °C, khoảng 1497 m/s ở 25 °C.

---

## 7. Xử lý sự cố nhanh

| Hiện tượng | Kiểm tra |
|---|---|
| Không mở được cổng COM | Tera Term còn mở; đúng `T.port` chưa |
| `l` không thấy tone ở 1 m | dây đầu dò, kênh L/R (`c`), Focusrite 96 kHz, `S.out_ch` |
| Dump dừng giữa chừng | giảm `T.npkt` xuống 8; kiểm tra cáp USB |
| XSCT không tải được | đặt `T.use_xsct = false`, dùng UART |
| Bo không trả lời | Tera Term bấm Enter rồi `h`; vẫn im thì reset, chạy lại app, đặt lại `gain`, `rmin` |
| Không thấy chirp kể cả chế độ SNR thấp | đã quá xa với công suất hiện tại: ghi lại cự ly này, quay về điểm gần hơn |
| Mức nhiễu nhảy theo đợt | ghi giờ và nguồn khả nghi (thuyền máy, máy bơm, inverter); đo lại H0 |

---

## 8. Sau chuyến đi

1. Sao lưu thư mục dữ liệu ở ít nhất hai nơi trước khi xử lý.
2. `lake_summary('data/lake_summary.csv', struct('tag_filter', '^ho_'))`: suy hao theo cự ly (hệ số n), SNR, trải trễ so với CP, băng thông kết hợp, Doppler, tỉ lệ khung OFDM theo cự ly.
3. Khi đọc đáp ứng xung: băng 4 kHz (cộng cửa sổ Hamming của bộ lọc phối hợp) cho độ phân giải trễ khoảng 0,3 ms, tức chênh lệch đường đi khoảng 45 cm. Ở hồ nông và cự ly xa, tia phản xạ mặt và đáy đến sát tia thẳng nên sẽ gộp thành một tia; τ_rms đo được là trải trễ "nhìn thấy" ở băng thông này, cũng là đại lượng quyết định với OFDM của hệ.
4. Từ kết quả, kiểm tra lại lựa chọn tham số: CP 4 ms có đủ không; Δf 62,5 Hz so với Doppler; 8 pilot có đủ dày so với băng thông kết hợp không; công suất phát cần cho cự ly mong muốn.
5. Đưa các file `*_cir.mat` vào mô phỏng (`gen_vectors.py`) làm mô hình kênh hồ, để thử các cải tiến (giải mã mềm, lặp tần số, lặp LTF) mà không phải ra hồ lại.
6. Ghi kết quả chính vào tài liệu project `claude/ofdm33_test_ho.md`.

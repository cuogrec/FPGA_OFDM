# RX2 – kết quả mô phỏng và kiểm trên dữ liệu ghi thật (22/12/2026)

## Cách làm
- Chuỗi PL (sync, FFT, eq, demap λ 8 bit) viết lại bằng C, trùng từng bit với `sim/mc/rtl_model.py` + `soft_model.py` trên 13 khung lấy từ dump thật (23 296 giá trị λ). Phần giải mã là khối FEC của app 4.0.
- Tín hiệu REP2 / FEC cắt đỉnh 7 dB → kênh → CFO ngẫu nhiên ±2 Hz → nhiễu Gauss có phổ của bộ lọc DDC → làm tròn int16 ở mức của gain 7 (nhiễu ≈ 4,9 LSB rms). 300–400 khung mỗi điểm.
- SNR tính trong băng 4 kHz. PL tính cả phát hiện khung (thr 180, rmin không chặn).
- Kênh: `bể` = đáp ứng đo từ dump 30/11 (phẳng, −3…+1,5 dB); `hai tia` = tia thứ hai −1,4 dB, trễ 3–8 mẫu; `hồ` = 4 đáp ứng xung đo 06/12.
- Đối chiếu số đo 22/12 ở gain 7, chọn A = 0,025 ứng với 7,0 dB. A90 mô hình / đo được: REP2 cứng 0,027 / 0,027; REP2 mềm 0,024 / 0,024; FEC mềm 0,034 / 0,034; FEC cứng lệch 1,2 dB (0,048 / 0,041).

## Tỉ lệ khung đúng, kênh bể (%)

| SNR (dB) | REP2: PL mềm | REP2: RX2 | REP2: RX2 gộp 2 lần | FEC: PL mềm | FEC: RX2 | FEC: RX2 gộp 2 lần |
|---|---|---|---|---|---|---|
| −3 | 0 | 0 | 75 | – | – | – |
| −2 | 0 | 4 | 98 | – | – | – |
| −1 | 0 | 45 | 100 | – | – | – |
| 0 | 0 | 90 | 100 | – | – | – |
| 1 | 0 | 100 | 100 | 0 | 0 | 88 |
| 2 | 0 | 100 | 100 | 0 | 6 | 99 |
| 3 | 0 | 100 | 100 | 0 | 58 | 100 |
| 4 | 2 | 100 | 100 | 0 | 95 | 100 |
| 5 | 30 | 100 | 100 | 0 | 100 | 100 |
| 6 | 78 | 100 | 100 | 0 | 100 | 100 |
| 7 | 97 | 100 | 100 | 5 | 100 | 100 |
| 8 | 100 | 100 | 100 | 37 | 100 | 100 |
| 9 | – | – | – | 76 | 100 | 100 |
| 10 | – | – | – | 98 | 100 | 100 |

SNR cần cho 90 % khung đúng trên các kênh khác: bảng ở `docs/CLAUDE_TASK_RX2.md` mục 1.

## Cả bản tin văn bản (551 byte, phát 3 lần, 20 bản tin mỗi điểm)

| | PL + app 4.0 | RX2 không gộp | RX2 có gộp |
|---|---|---|---|
| REP2, 12 khung: SNR thấp nhất nhận đủ mọi bản tin | 6 dB | 0 dB | −3 dB |
| FEC, 6 khung | 10 dB | 4 dB | 0 dB |

## Cả app chạy trên bo giả lập (`sw/tools/app_sim`)

Bản thử app 4.1 (`app41_proto.diff`), văn bản phát 3 lần, 8 lượt mỗi mức, kênh ba tia nhẹ, nhiễu như bể 22/12. Mức A nhỏ nhất mà cả 8 lượt đều nhận đủ bản tin:

| | app 4.0 mặc định (gain 2) | app 4.0 chỉnh tay (gain 7, rmin 6000) | app 4.1 mặc định |
|---|---|---|---|
| REP2, 12 khung | 0,35 | 0,025 | 0,008 |
| FEC, 6 khung | 0,35 | 0,035 | 0,011 |

## Nhiễu và chuyển động (120 khung mỗi ô, % khung đúng, PL mềm → RX2)

| Tình huống | REP2, 8 dB | FEC, 11 dB |
|---|---|---|
| không nhiễu thêm | 100 → 100 | 98 → 100 |
| tone trong băng, −6 dB so với tín hiệu | 38 → 100 | 4 → 100 |
| tone 0 dB | 16 → 100 | 0 → 97 |
| tone +6 dB | 0 → 94 | 0 → 73 |
| chùm nhiễu 5 ms, +10 dB | 100 → 100 | 38 → 98 |
| chùm nhiễu 5 ms, +20 dB | 94 → 100 | 0 → 6 |
| xung chu kỳ 8 ms, −3 dB | 0 → 100 | 0 → 98 |
| chuyển động đều 0,5 m/s | 100 → 100 | 99 → 100 |

## Kiểm khác
- Bộ lọc phối hợp trên nhiễu: nhiễu hồ ghi thật 0,025; nhiễu Gauss 0,041 (16 s); tone 0,035; xung chu kỳ 8 ms 0,064. Ngưỡng dùng 0,09. Khung thật ở SNR −2 dB cho khoảng 0,22.
- Luồng dài 160–180 s, khoảng nghỉ ngẫu nhiên 20–150 ms: tìm đủ 400/400 khung, không khung thừa.
- CRC 16 bit không đủ cho RX2, vì mỗi khung hỏng được thử giải tới 9 lần: 2 khung nhận nhầm trong khoảng 4300 khung. Thêm phép kiểm phần đầu khung (`rx2_header_ok`): không còn khung nhầm.
- Tương quan LLR để nhận ra cùng một khung ở các lần phát (văn bản của `run_tx.m`, −4…0 dB): cùng khung ≥ 0,20; khác khung ≤ 0,14. Ngưỡng 0,15.
- Bản dịch aarch64 (`-O0` và `-O2`, chạy bằng qemu) cho kết quả trùng bản x86.
- Thời gian trên A53 chưa đo được, chỉ ước lượng. Đếm lệnh ở `-O2`: phần tìm khung khoảng 10 ms cho mỗi gói 512 ms. Chạy bằng qemu (quy theo 3,45 ms đo được của giải mềm REP2; qemu tính số thực rất chậm nên chỉ là cận trên): tìm khung 130–300 ms mỗi gói, một khung phải thử đủ 6 bước 35–80 ms. Dòng dừng của lệnh `g` sẽ cho số thật.

## Giới hạn
- Nhiễu mô phỏng là Gauss. Nhiễu bể ngày 22/12 có đợt mạnh hơn vài dB và chưa có bản ghi thô ở gain 7, nên số ở bể có thể kém hơn mô phỏng.
- RX2 chỉ nhận khung không lặp LTF (`ltf 0`) và khung có mã (FEC, REP2).
- Lượt di chuyển trong xô 12/11 (7 khung): cả PL và RX2 đều hỏng, kênh đổi quá nhanh trong một khung.

## Khối bản 3 (24/12/2026, app 4.3)

Mẫu vào qua bộ lọc thông thấp 25 hệ số (0 dB tới ±2 kHz, −50 dB từ ±3 kHz) trước khi tìm khung; ngưỡng 0,09 → 0,11. `<start>` trong `expected.txt` trễ hơn 12 mẫu so với bản 2.

**Tone 30 kHz ngoài băng.** File thô ghi ở bể 24/12, cộng thêm tone. Số khung thấy trên 63, bản 2 / bản 3:

| Tone thêm (LSB) | 0 | 5 | 8 | 10,5 | 30 | 100 |
|---|---|---|---|---|---|---|
| FEC A 0,018 (SNR −3,4 dB) | 63 / 63 | 32 / 63 | 0 / 63 | 0 / 63 | 0 / 63 | 0 / 63 |
| REP2 A 0,0125 (SNR −6,9 dB) | 22 / 41 | 0 / 42 | 0 / 41 | 0 / 43 | 0 / 41 | 0 / 40 |

Khung mô phỏng (REP2 1 và 3 dB, FEC 5 và 8 dB) với tone tới 50 LSB: bản 3 thấy 60/60 và đúng ít nhất 59/60 ở mọi ô; bản 2 mất hết ở 50 LSB.

**Khả năng thấy khung, kênh bể (%)**, bản 2 / bản 3:

| SNR (dB) | −8 | −7 | −6 | −5 | −4 |
|---|---|---|---|---|---|
| REP2 | 24 / 46 | 47 / 74 | 78 / 94 | 97 / 100 | 100 / 100 |

Tỉ lệ giải đúng không đổi (chênh không quá 3 điểm %).

**Khung nhầm ở ngưỡng 0,11:** 0 trong 1800 s nhiễu Gauss (giá trị lớn nhất 0,097), 0 trong 960 s nhiễu có tone trong băng 0…+20 dB, 0 trong 360 s tone 30 kHz, 1 trong 720 s xung chu kỳ 8 ms, 0 trong file im lặng 24/12.

**Dữ liệu ghi thật:** 212/212 khung của `expected.txt` giữ nguyên vị trí và kết quả giải.

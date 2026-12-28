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
- Lượt di chuyển trong xô 12/11 (7 khung): PL và RX2 bản 1–3 đều hỏng, kênh đổi quá nhanh trong một khung. Bản 4 giải đúng cả 7 (mục cuối).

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

## Khối bản 4 (28/12/2026, app 4.4): bám kênh khi đầu dò chuyển động

Bước (C) chỉ chạy khi mọi bước cũ đều sai CRC, nên khung bản 3 giải đúng thì bản 4 cho kết quả y hệt. Ý tưởng bám kênh theo quyết định với ít tap không phải của dự án này, nguồn sẽ bổ sung sau; phần lặp với bộ giải mã là thêm mới.

**Cách làm**
1. Ước lượng MMSE đầu tiên từ preamble + LTF trên 57 tap (trễ −1…6 ms, bước 1/8 ms). Giữ các tap cách tap mạnh (trong 15 dB của tap lớn nhất) không quá 4 mẫu, tối đa 24 tap.
2. Lượt đầu, bộ lọc Kalman, mỗi tap là một bước ngẫu nhiên (đổi 20 % công suất trung bình mỗi ký hiệu): dự đoán kênh của ký hiệu s, sửa pha chung bằng 8 pilot, quyết định mềm, rồi dùng chính ký hiệu đó cập nhật tap.
3. Tối đa 8 vòng: giải max-log-MAP → độ tin cậy từng bit kênh → ký hiệu mềm → bám tap xuôi và ngược khung → kênh của ký hiệu s lấy từ mọi ký hiệu khác → LLR → giải lại. Dừng khi CRC đúng, hoặc khi hai vòng liền ra cùng dãy bit.

`how` = 6 ở lượt đầu, 7…14 ở các vòng.

**Khung ghi thật** (FEC, 7 khung mỗi lượt đo; các cột có SNR là cộng thêm nhiễu Gauss, 100 lần mỗi khung). % khung đúng, bản 3 → bản 4:

| Lượt đo | không thêm nhiễu | 16 dB | 12 dB | 8 dB | 6 dB | 4 dB |
|---|---|---|---|---|---|---|
| xô 12/11, di chuyển đầu thu | 0 → 100 | 0 → 93 | 0 → 75 | 0 → 20 | – | – |
| xô 12/11, khuấy nước | 100 → 100 | – | – | 91 → 100 | 41 → 92 | 1 → 29 |
| bể 30/11, di chuyển, lượt 1 | 100 → 100 | – | – | 97 → 100 | 86 → 91 | 44 → 74 |
| bể 30/11, di chuyển, lượt 2 | 100 → 100 | – | – | – | – | 90 → 98 |
| bể 30/11, nước yên | 100 → 100 | – | – | – | – | 99 → 100 |

**Mô phỏng** (1000 khung mỗi ô, cắt đỉnh 7 dB, mỗi tia một độ trễ và một Doppler ngẫu nhiên). % khung đúng, bản 3 → bản 4, đầu dò chuyển động 10 cm/s:

| Kênh | FEC | REP2 |
|---|---|---|
| kiểu xô (nhiều tia, tới 3,2 ms) | 8 dB 17 → 87; 10 dB 28 → 95; 15 dB 47 → 98; 20 dB 55 → 99 | 4 dB 53 → 96; 8 dB 86 → 99 |
| kiểu hồ (tia trễ 3–8 ms) | 6 dB 21 → 77; 8 dB 38 → 92; 12 dB 63 → 99; 20 dB 74 → 100 | 2 dB 47 → 86; 4 dB 80 → 97; 8 dB 97 → 100 |
| kiểu bể (tia phụ dưới 0,5 ms) | 4 dB 15 → 56; 6 dB 52 → 89; 8 dB 83 → 98; 12 dB 97 → 100 | 0 dB 19 → 58; 2 dB 67 → 92; 4 dB 91 → 99 |

Theo tốc độ (FEC):

| | 5 cm/s | 10 cm/s | 20 cm/s | 30 cm/s | 50 cm/s | 1 m/s |
|---|---|---|---|---|---|---|
| kiểu xô, 20 dB | 76 → 100 | 55 → 99 | 45 → 97 | 46 → 89 | 39 → 50 | – |
| kiểu hồ, 15 dB | 82 → 100 | – | 71 → 100 | 75 → 98 | 77 → 87 | 58 → 63 |
| kiểu bể, 12 dB | – | 97 → 100 | 97 → 100 | 96 → 100 | 95 → 97 | 60 → 61 |

Từ khoảng 0,5 m/s trở lên lợi còn ít, vì các tia lệch Doppler nhau quá nhiều trong một ký hiệu. Đây là lệch Doppler **giữa các tia**; phần lệch chung (cả hệ đi thẳng tới ±2,2 m/s) đã được bù từ bản 2.

**Đứng yên, SNR thấp:** thêm vài điểm %: FEC xô 6 dB 74 → 78, hồ 5 dB 74 → 76, bể 3 dB 40 → 47; REP2 xô 2 dB 81 → 85, hồ 1 dB 82 → 85, bể −1 dB 37 → 45.

**Dữ liệu ghi thật, không thêm nhiễu:** 212/212 khung được tìm như cũ; xô 56 → 63 trên 63, bể 42/42, hồ 5/8, gui 69/69. Khung hồ 06/12 hỏng vì thiếu SNR (3–6 dB) nên không cứu thêm được. `nstep 6` cho lại đúng từng dòng của bản 3. File thô 24/12: im lặng 0 khung; REP2 A 0,0125 và FEC A 0,018 vẫn 0 khung đúng, vì SNR −7 và −3 dB.

**Nguyên app trên bo giả lập:** 23/23 bài. App 4.3 với cùng bộ bài: 22/23, trượt đúng `track` (tia thứ hai 0,7, trễ 1,5 ms, quay 2 Hz, 12 dB: 5/36 khung, app 4.4: 36/36).

**Khung nhận nhầm.** Bước mới giải thử thêm tối đa 9 lần cho mỗi khung hỏng, mà CRC chỉ có 16 bit. Với phép kiểm phần đầu khung cũ: 27 000 khung hỏng có 1 khung nhầm ở các bước cũ và 3 ở bước mới (3 byte đầu của khung giải sai thường vẫn đúng). Vì vậy `rx2_header_ok` kiểm cả nội dung: khung thử phải đúng dãy 29k + 7; khung văn bản phải là UTF-8 không có ký tự điều khiển, phần đệm sau `len` bằng 0. Mọi khung đúng đều qua; trong các lần giải sai mà phần đầu đúng, chỉ 2–5 % (văn bản) và 0 % (khung thử) lọt qua phép kiểm này. Kết quả: 0 khung nhầm trong 100 000 khung văn bản mô phỏng ở vùng khó, 65 000 khung trong đó bị các bước cũ giải hỏng.

**Thời gian trên A53 (ước lượng, chưa đo):** 6 bước cũ của một khung hỏng mất 2,3 ms trên PC và 12–15 ms trên bo ngày 24/12. Bước mới với 24 tap, đủ 8 vòng mất 14 ms trên PC (`gcc -O2`), suy ra khoảng 70–100 ms trên bo; khung cứu được thường xong trong 3 vòng đầu, tức 15–40 ms. Bộ nhớ: `.bss` thêm 0,4 MB, stack sâu nhất khoảng 3,8 KB (trên 8 KB).

**Chạy lại các bảng trên:** `sw/tools/rx2_mc.c` (dịch như `rx2_host.c`, cách dùng ở đầu file), ví dụ `rx2_mc sim ho 0.1 12 1000 101 1` cho 62,6 → 98,9 %.

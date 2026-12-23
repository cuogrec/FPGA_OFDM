# Thử bộ thu thứ hai (RX2) ở bể – bitstream rev 5 + app rev 4.2 (nhánh `soft`)

Kế hoạch đo cho pha C của `docs/CLAUDE_TASK_RX2.md` và `docs/CLAUDE_TASK_RX2B.md`. Mục tiêu: so **PL mềm** (đường cũ: phát hiện khung và giải điều chế trên FPGA, `soft 1`) với **RX2** (A53 tự tìm khung và giải lại từ baseband thô) trên **cùng các khung của cùng một lượt `g`**; và kiểm RX2 còn thu được khi khoảng cách thay đổi tới 2 m/s (giả lập bằng tín hiệu phát).

Bản demo bảo vệ (bitstream rev 4 + app 3.9, `C:\vitis_ws2` / `C:\vitis_ws3`) **không bị đụng**. Thời gian: khoảng 40–50 phút, trong đó `test_rx2.m` khoảng 35 phút (25 phút bảng biên độ, 10 phút phần tốc độ).

App 4.2 (và 4.1) mới chỉ chạy trên bộ giả lập trên PC. Buổi đo này là lần đầu chạy trên board, nên phải xem kỹ thời gian RX2 (`packet … max`) và `overrun`.

## 1. Nạp bitstream rev 5 + app 4.2

| Mục | Đường dẫn | md5 |
|---|---|---|
| Bitstream rev 5 | `build_soft/ofdm33_rx_rev5.bit` (như buổi đo 22/12) | `a256cc5b…` |
| Workspace Vitis | `C:\vitis_ws5`, platform `ofdm33_plat_r5`, app `ofdm33_app` | |
| ELF app 4.2 | `C:\vitis_ws5\ofdm33_app\build\ofdm33_app.elf` (bản sao `build_soft/ofdm33_app_rev42.elf`) | `0172bdb9…` |

1. Nạp như `docs/TEST_SOFT.md` mục 1 (*Run* từ `C:\vitis_ws5`).
2. Dòng chào phải là `OFDM33 RX app rev 4.2 (...)`: app 4.1 in y hệt ở mọi dòng khác, nhưng sẽ trượt phần tốc độ. Phải có dòng `# rx2: init <n> ms`, không có `# PL without soft output ...`.
3. Bấm `s`, dòng trạng thái phải có: `gain_shift 7`, `soft 1`, `clamp 1`, `pl 5`, `rx2 1`, `comb 1`.
4. Nếu dùng `ofdm33_gui`: nút "Preset bể" tự chọn theo rev app, từ 4.1 trở lên là gain 7, rmin 10500 (bản cũ vẫn gain 4, rmin 1000). Hai ô mới `RX2 (R)` và `gộp lần phát (C)` phải được tích.

### Lệnh và dòng in mới

| Phím | Tác dụng | Dòng trả lời |
|---|---|---|
| `R` | RX2 bật/tắt (mặc định bật; cần `ltf 0`) | `RX2 ON (...)` / `RX2 off (PL path only)` |
| `C` | RX2 cộng các lần phát lại của khung văn bản hỏng (mặc định bật) | `RX2 combining ON (...)` / `RX2 combining off` |

- Chế độ văn bản: khung chỉ RX2 giải được in `[OK ] … bytes 0  fixed <bit kênh sai>  rx2`; thêm `x<n>` khi phải cộng n lần phát. Khung PL đã giải đúng thì không in lại.
- Chế độ test (`k`): mỗi khung RX2 một dòng `X,t_ms,seq,ok,cfo_hz,bit_err,M,chan_err,snr_db,type,how,ncomb,ms`, in **chậm hơn** dòng `F` của PL tới khoảng 1 s. Chế độ này không cộng các lần phát.
- Dòng dừng thêm `rx2: <n> frames, <ok> OK (<a> missed by the PL path, <c> by combining) | packet avg <x> ms, max <y> ms | overrun <o>`.

## 2. Thử nhanh bằng văn bản (≈ 5 phút)

Không ampli, Focusrite max volume. Trong `run_tx.m`: `S.mode = 'text'`, `S.fec = 'rep2'`, `S.repeat = 3`. Trên board để nguyên mặc định sau khi nạp (AGC bật, gain 7), gõ `e` đến khi có REP2.

1. `S.amp = 0.9`: `g`, phát, phải nhận đủ bản tin (`>>> message complete`).
2. `S.amp = 0.045`: như trên. **Không chỉnh `rmin`** ở cả hai mức.

Ghi dòng dừng `g` của cả hai lượt (thời gian RX2, `overrun`, `I2S drops`).

## 3. Đo so sánh: `matlab/test_rx2.m`

```matlab
cd matlab
test_rx2             % sửa khối T.* đầu file nếu cần (COM, biên độ, số khung)
```

Đóng Tera Term và `ofdm33_gui` trước khi chạy. Script tự đặt: AGC tắt, gain 7, thr 180, rmin 6000, ltf 0, test bật, `soft 1`, kẹp bật, RX2 và gộp bật, rồi đọc lại bằng `s`. rmin chỉ ảnh hưởng PL, RX2 không dùng.

| Loại | Biên độ A |
|---|---|
| REP2 | 0,029 / 0,025 / 0,022 / 0,016 / 0,0125 / 0,011 / 0,01 / 0,009 |
| FEC | 0,04 / 0,034 / 0,029 / 0,022 / 0,018 / 0,016 / 0,014 |

- Mỗi biên độ **một** lượt `g`, 150 khung, khoảng nghỉ 150 ms, cắt đỉnh 7 dB.
- `g` dừng theo thời gian (hết tín hiệu thêm 4 s), vì ở tín hiệu yếu PL gần như không ra dòng `F` nào.
- `T.rec = true`: ghi thêm 3 file thô 32,8 s bằng lệnh `D` + XSCT (cần cáp JTAG): im lặng, REP2 ở A 0,0125, FEC ở A 0,018. Script tự giải thử một lần bằng `rx2_offline`; giải lại sau: `rx2_offline(file, 2)` cho REP2, `rx2_offline(file, 1)` cho FEC. File im lặng không được có khung đúng nào.
- `T.dry_run = true`: không cần board, mỗi lượt chạy nguyên app 4.2 trên bộ giả lập (`app_sim -run`), khoảng 1,5 phút cho cả hai phần. Bảng in ra ghi rõ "BO GIA LAP".

### Phần tốc độ (chạy ngay sau bảng biên độ)

Chuyển động 1 m/s gây lệch tần 22 Hz. RX2 của app 4.1 chỉ dò ±12 Hz nên mất hết khung từ khoảng 1,5 m/s; app 4.2 dò ±48 Hz, tức tới ±2,2 m/s.

- Hai đầu dò **vẫn đứng yên**. Script co giãn tín hiệu phát: `y = resample(y, 1500, 1500 + v)`, `v > 0` là lại gần nhau. Tần số và chu kỳ khung thay đổi đúng như khi chuyển động thật (chu kỳ 510 · 1500 / (1500 + v) ms).
- Mặc định `T.speeds = [1 2 -2]` m/s, REP2 ở `T.speed_rep2 = 0.0125`, FEC ở `T.speed_fec = 0.022`: 6 lượt `g`, tên lượt có đuôi `_vp1`, `_vp2`, `_vm2`. `T.speeds = []` để bỏ phần này; muốn chỉ đo tốc độ thì đặt `T.rep2_amps = []` và `T.fec_amps = []`.
- PL ở hai biên độ này gần như bằng 0 là bình thường: tín hiệu quá yếu cho PL, kể cả khi đứng yên.
- Cột `lech Hz` là lệch tần RX2 đo được, phải gần 22·v cộng với lệch đồng hồ sẵn có (vài Hz). Nếu cột này gần 0 ở mọi tốc độ thì tín hiệu phát chưa được co giãn.
- Đây chỉ là phần lệch tần và co giãn thời gian của chuyển động. Kênh đa đường trong bể vẫn đứng yên, nên kết quả không thay cho phép đo với đầu dò chuyển động thật.

### Cách đếm khung (`matlab/rx2_slot_count.m`)

- Ô nhịp dựng từ dòng `X`: ô `k` ở `t0 + k·T` (T = 510 ms, phần tốc độ là 510 · 1500 / (1500 + v) ms), dòng `X` thuộc ô nếu lệch không quá 15 ms.
- **phat** = từ ô đầu tới ô cuối có dòng `X`. Khung sau dòng `X` cuối không tính, vì RX2 ra chậm hơn PL.
- Dòng `F` thuộc ô nếu `t_F − t_ô` trong −60…+250 ms; ngoài mọi ô là bắt nhầm (`batnham`).
- `PL>RX2` = số khung PL đúng mà RX2 sai hoặc không thấy (mong đợi 0). `RX2>PL` là ngược lại.
- Cảnh báo riêng: số ô ít hơn 95 % số khung đã phát, PL có khung đúng trước dòng `X` đầu, `overrun` > 0, `I2S drops` > 0, mất dòng `rx2:`.

### File kết quả

Trong `matlab/data/rx2_<yyyymmdd>/`:
- `<lượt>.csv` (khung PL), **`<lượt>_x.csv`** (khung RX2, đủ cột dòng `X`), `<lượt>.log`, `runs.csv` (số khung là của PL; cột note có `[soft … clamp … rx2 … comb …]`);
- `RX2_results_<thời gian>.txt` và `.csv` (cột `speed_mps` = 0 ở bảng biên độ).

## 4. Văn bản ở tín hiệu yếu (≈ 10 phút)

Sau `test_rx2.m` board vẫn ở gain 7, rmin 6000, AGC tắt và **test bật**: gõ `k` để tắt test, `e` đến khi có REP2, `s` để kiểm.

`run_tx.m`: `S.mode = 'text'`, `S.fec = 'rep2'`, `S.repeat = 3`, `S.gap_ms = 150` (như mô phỏng). Phát ở A 0,02 → 0,0125 → 0,01 → 0,008. Mỗi mức làm hai lượt: gộp bật, rồi gõ `C` (gộp tắt).

| A | gộp bật: đủ bản tin? (khung đúng / gộp) | gộp tắt: đủ bản tin? |
|---|---|---|
| 0,02 | | |
| 0,0125 | | |
| 0,01 | | |
| 0,008 | | |

Ghi mức thấp nhất còn đủ bản tin ở mỗi cột. Xong gõ `C` để bật lại.

## 5. Dự kiến và tiêu chí đạt

Dự kiến quy từ mô phỏng theo số đo 22/12, với kênh và nhiễu như hôm đó:

| | PL mềm | RX2 (dự kiến) |
|---|---|---|
| REP2, 90 % khung đúng | A ≈ 0,024 (đã đo) | A ≈ 0,011 |
| FEC, 90 % khung đúng | A ≈ 0,034 (đã đo) | A ≈ 0,018 |
| Văn bản REP2 phát 3 lần, nhận đủ | A ≈ 0,022 (mô phỏng) | A ≈ 0,008 (có gộp) |
| Văn bản FEC phát 3 lần, nhận đủ | A ≈ 0,03 (mô phỏng) | A ≈ 0,011 (có gộp) |

**Đạt khi** (script in ở cuối bảng):
1. RX2 không kém PL ở mọi biên độ.
2. Lợi ≥ 4 dB ở mức 90 % khung đúng, cho cả REP2 và FEC. Lợi = 20·log10(A₉₀ PL / A₉₀ RX2), nội suy theo dB như `test_soft.m`. A₉₀ nằm ngoài dải đo thì script in cận và chỉ kết luận khi cận đã đủ.
3. Thời gian RX2 lớn nhất mỗi gói < 300 ms (một gói baseband dài 512 ms), `overrun 0`.
4. `I2S drops 0`.
5. Phần tốc độ: RX2 đúng ≥ 95 % ở mọi tốc độ. Trên bộ giả lập (300 khung mỗi ô):

| RX2 đúng | 0 m/s | 1 m/s | 2 m/s | −2 m/s |
|---|---|---|---|---|
| REP2, A 0,0125: app 4.1 / app 4.2 | 99 / 99 % | 88 / 99 % | 0 / 100 % | 0 / 100 % |
| FEC, A 0,022: app 4.1 / app 4.2 | 100 / 100 % | 99 / 100 % | 0 / 100 % | 0 / 100 % |

Nếu ở bể RX2 đứng yên tại A 0,0125 đã dưới 95 % thì phần tốc độ không nói lên gì: tăng `T.speed_rep2` tới mức đứng yên đạt ~100 % rồi đo lại.

Nếu biên độ lớn nhất PL vẫn < 90 %, hoặc nhỏ nhất RX2 vẫn ≥ 90 %: thêm biên độ vào `T.rep2_amps` / `T.fec_amps` rồi chạy lại riêng loại đó (đặt loại kia `[]`).

## 6. Sau buổi đo

- Commit thư mục `matlab/data/rx2_<ngày>/`, viết `docs/MEAS_<ngày>_RX2.md` theo mẫu `docs/MEAS_20261222_SOFT.md`.
- Nếu `max` > 300 ms hoặc `overrun` > 0: gửi dòng dừng `g` và file `_x.csv` (cột `ms`), **đừng tự đổi hằng số** trong khối RX2.

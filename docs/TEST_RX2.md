# Thử bộ thu thứ hai (RX2) ở bể – bitstream rev 5 + app rev 4.4 (nhánh `soft`)

Kế hoạch đo cho pha C của `docs/CLAUDE_TASK_RX2.md`, `docs/CLAUDE_TASK_RX2B.md`, `docs/CLAUDE_TASK_RX2C.md`, `docs/CLAUDE_TASK_RX2D.md` và `docs/CLAUDE_TASK_RX2E.md`. Mục tiêu: so **PL mềm** (đường cũ: phát hiện khung và giải điều chế trên FPGA, `soft 1`) với **RX2** (A53 tự tìm khung và giải lại từ baseband thô) trên **cùng các khung của cùng một lượt `g`**; và kiểm RX2 còn thu được khi khoảng cách thay đổi tới 2 m/s (giả lập bằng tín hiệu phát) và khi đầu dò thu được đưa qua lại thật.

Bản demo bảo vệ (bitstream rev 4 + app 3.9, `C:\vitis_ws2` / `C:\vitis_ws3`) **không bị đụng**. Thời gian ở bể: khoảng 45–50 phút, trong đó `test_rx2.m` khoảng 32 phút (đo mức, 14 lượt bảng biên độ, 6 lượt phần tốc độ, 5 lượt di chuyển đầu thu, 2 file thô). Khoảng 10 phút cuối cần người đứng ở bể đưa đầu thu bằng tay. Đo trong xô (`T.place = 'xo'`): khoảng 8 phút.

App 4.2 đã chạy ổn trên board ngày 24/12 (`docs/MEAS_20261224_RX2.md`: RX2 lớn nhất 27 ms mỗi gói, không bỏ gói nào), nhưng buổi đó chưa có số lợi vì tín hiệu yếu hơn 22/12 khoảng 7 dB và có tone nhiễu 30 kHz. Từ app 4.3 RX2 lọc bỏ tone này trước khi tìm khung, và `test_rx2.m` tự bù mức tín hiệu. App 4.4 thêm bước bám kênh khi đầu dò chuyển động (`docs/rx2/SIM_RX2.md`, khối bản 4). App 4.4 đã đo ở bể ngày 29/12 và đạt mọi tiêu chí (`docs/MEAS_20261229_RX2.md`).

## 1. Nạp bitstream rev 5 + app 4.4

| Mục | Đường dẫn | md5 |
|---|---|---|
| Bitstream rev 5 | `build_soft/ofdm33_rx_rev5.bit` (như buổi đo 22/12) | `a256cc5b…` |
| Workspace Vitis | `C:\vitis_ws5`, platform `ofdm33_plat_r5`, app `ofdm33_app` | |
| ELF app 4.4 | `C:\vitis_ws5\ofdm33_app\build\ofdm33_app.elf` (bản sao `build_soft/ofdm33_app_rev44.elf`) | `8532ef49…` |

1. Nạp bằng một trong hai cách:
   - **Nhanh, không cần mở Vitis**: SW6 ở JTAG, cắm J164, cấp nguồn, đóng cửa sổ Vitis nếu đang mở. Mở Tera Term (COM6, 115200 8N1) **trước** để kịp thấy dòng chào, rồi bấm đúp `sw\tools\nap_app.bat` và chờ dòng `NAP_OK`. Script nạp bitstream rev 5, FSBL và `build_soft/ofdm33_app_rev44.elf`; muốn nạp ELF khác thì chạy `nap_app.bat <file.elf>`. Không có bo thì báo `LOI: khong thay bo` sau khoảng 20 giây. *Cách này chưa thử trên bo (28/12/2026).*
   - **Bằng Vitis**, khi cách trên báo lỗi: như `docs/TEST_SOFT.md` mục 1 (*Run* từ `C:\vitis_ws5`).
2. Dòng chào phải là `OFDM33 RX app rev 4.4 (...)`: app 4.1, 4.2 và 4.3 in y hệt ở mọi dòng khác, nên chỉ phân biệt được ở đây. Phải có dòng `# rx2: init <n> ms`, không có `# PL without soft output ...`.
3. Bấm `s`, dòng trạng thái phải có: `gain_shift 7`, `soft 1`, `clamp 1`, `pl 5`, `rx2 1`, `comb 1`.
4. Nếu dùng `ofdm33_gui`: nút "Preset bể" tự chọn theo rev app, từ 4.1 trở lên là gain 7, rmin 10500 (bản cũ vẫn gain 4, rmin 1000). Hai ô mới `RX2 (R)` và `gộp lần phát (C)` phải được tích.

### Lệnh và dòng in mới

| Phím | Tác dụng | Dòng trả lời |
|---|---|---|
| `R` | RX2 bật/tắt (mặc định bật; cần `ltf 0`) | `RX2 ON (...)` / `RX2 off (PL path only)` |
| `C` | RX2 cộng các lần phát lại của khung văn bản hỏng (mặc định bật) | `RX2 combining ON (...)` / `RX2 combining off` |

- Chế độ văn bản: khung chỉ RX2 giải được in `[OK ] … bytes 0  fixed <bit kênh sai>  rx2`; thêm `x<n>` khi phải cộng n lần phát. Khung PL đã giải đúng thì không in lại.
- Chế độ test (`k`): mỗi khung RX2 một dòng `X,t_ms,seq,ok,cfo_hz,bit_err,M,chan_err,snr_db,type,how,ncomb,ms`, in **chậm hơn** dòng `F` của PL tới khoảng 1 s. Chế độ này không cộng các lần phát. Cột `how`: 0–5 là các bước có từ app 4.1, 6–14 là nhờ bám kênh (app 4.4), −1 là không giải được.
- Dòng dừng thêm `rx2: <n> frames, <ok> OK (<a> missed by the PL path, <c> by combining) | packet avg <x> ms, max <y> ms | overrun <o>`.

## 2. Thử nhanh bằng văn bản (≈ 5 phút)

Không ampli, Focusrite max volume. Trong `run_tx.m`: `S.mode = 'text'`, `S.fec = 'rep2'`, `S.repeat = 3`. Trên board để nguyên mặc định sau khi nạp (AGC bật, gain 7), gõ `e` đến khi có REP2.

1. `S.amp = 0.9`: `g`, phát, phải nhận đủ bản tin (`>>> message complete`).
2. `S.amp = 0.045`: như trên. **Không chỉnh `rmin`** ở cả hai mức.

Ghi dòng dừng `g` của cả hai lượt (thời gian RX2, `overrun`, `I2S drops`).

## 3. Đo so sánh: `matlab/test_rx2.m`

```matlab
cd matlab
test_rx2             % sửa khối T.* đầu file nếu cần (COM, số khung); không phải đổi biên độ
```

Đóng Tera Term và `ofdm33_gui` trước khi chạy. Script tự đặt: AGC tắt, gain 7, thr 180, rmin 6000, ltf 0, test bật, `soft 1`, kẹp bật, RX2 và gộp bật, rồi đọc lại bằng `s`. rmin chỉ ảnh hưởng PL, RX2 không dùng.

### Tự chỉnh mức

Biên độ `A` trong khối `T.*` và trong bảng kết quả là **thang 22/12**: SNR = 7 + 20·log10(A / 0,025) dB. Cùng một `A` luôn là cùng một SNR, dù buổi đo mạnh hay yếu hơn, nên không phải đổi dải biên độ.

1. Trước bảng, script chạy một lượt REP2 30 khung ở biên độ phát 0,06 (`T.level_amp`, tên lượt `RX2_muc`) và đọc SNR từ các dòng `X`.
2. `att` = SNR phải có theo 22/12 − SNR đo được. Mỗi biên độ phát thật = A · 10^(att/20), tối đa 0,9; áp dụng cho cả bảng, phần tốc độ và file thô.
3. RX2 thấy ít hơn 20 khung thì thử lại một lần ở biên độ ×4. Vẫn ít hơn 20 thì script dừng: kiểm dây đầu dò thu (cả dây mass) và núm Focusrite.
4. |att| > 4 dB thì có cảnh báo nhưng vẫn đo tiếp. Nên tìm nguyên nhân trước khi đo lâu: dây đầu dò thu, núm Focusrite, âm lượng Windows, vị trí đầu dò. Ngày 24/12 `att` khoảng +7 dB.

`T.auto_level = false` để phát đúng `A`.

### Bảng biên độ

| Loại | A (thang 22/12) |
|---|---|
| REP2 | 0,036 / 0,029 / 0,025 / 0,0145 / 0,0125 / 0,011 / 0,01 |
| FEC | 0,05 / 0,04 / 0,034 / 0,029 / 0,02 / 0,018 / 0,016 |

- Mỗi biên độ **một** lượt `g`, 100 khung, khoảng nghỉ 150 ms, cắt đỉnh 7 dB.
- Cột `A phat` là biên độ phát thật, `SNRdat` là SNR đặt, `SNR` là SNR RX2 đo được. Hai cột SNR phải gần nhau (chênh khoảng 1 dB); lệch nhiều hơn là mức tín hiệu đã đổi giữa buổi đo.
- `g` dừng theo thời gian (hết tín hiệu thêm 4 s), vì ở tín hiệu yếu PL gần như không ra dòng `F` nào.
- `T.rec = true` (mặc định tắt): ghi thêm 3 file thô 32,8 s bằng lệnh `D` + XSCT (cần cáp JTAG): im lặng, REP2 ở A 0,0125, FEC ở A 0,018. Script tự giải thử một lần bằng `rx2_offline`; giải lại sau: `rx2_offline(file, 2)` cho REP2, `rx2_offline(file, 1)` cho FEC. File im lặng không được có khung đúng nào.
- `T.dry_run = true`: không cần board, mỗi lượt chạy nguyên app 4.4 trên bộ giả lập (`app_sim -run`), khoảng 1–2 phút. `T.dry_att_db` giả lập đường truyền yếu đi, `T.dry_tone` thêm tone 30 kHz (LSB). Bảng in ra ghi rõ "BO GIA LAP".

### Phần tốc độ (chạy ngay sau bảng biên độ)

Chuyển động 1 m/s gây lệch tần 22 Hz. RX2 của app 4.1 chỉ dò ±12 Hz nên mất hết khung từ khoảng 1,5 m/s; từ app 4.2 dò ±48 Hz, tức tới ±2,2 m/s.

- Hai đầu dò **vẫn đứng yên**. Script co giãn tín hiệu phát: `y = resample(y, 1500, 1500 + v)`, `v > 0` là lại gần nhau. Tần số và chu kỳ khung thay đổi đúng như khi chuyển động thật (chu kỳ 510 · 1500 / (1500 + v) ms).
- Mặc định `T.speeds = [1 2 -2]` m/s, REP2 ở `T.speed_rep2 = 0.0145`, FEC ở `T.speed_fec = 0.023` (thang 22/12): 6 lượt `g`, tên lượt có đuôi `_vp1`, `_vp2`, `_vm2`. `T.speeds = []` để bỏ phần này; muốn chỉ đo tốc độ thì đặt `T.rep2_amps = []`, `T.fec_amps = []`, `T.move_be = {}` và `T.rec_move = false`.
- PL ở hai biên độ này gần như bằng 0 là bình thường: tín hiệu quá yếu cho PL, kể cả khi đứng yên.
- Cột `lech Hz` là lệch tần RX2 đo được, phải gần 22·v cộng với lệch đồng hồ sẵn có (vài Hz). Nếu cột này gần 0 ở mọi tốc độ thì tín hiệu phát chưa được co giãn.
- Đây chỉ là phần lệch tần và co giãn thời gian của chuyển động. Kênh đa đường trong bể vẫn đứng yên, nên kết quả không thay cho phép đo với đầu dò chuyển động thật. Phần dưới đây làm việc đó.

### Di chuyển đầu thu thật (chạy sau phần tốc độ)

Khi đầu dò chuyển động, các tia quay lệch nhau và kênh ước lượng ở đầu khung chỉ đúng được vài ký hiệu. Phần này xem bước bám kênh của app 4.4 cứu được bao nhiêu khung. **Mức phát thấp là có chủ ý**: ở bể, tín hiệu mạnh thì các bước cũ đã đúng khoảng 99 %, không thấy được khác biệt.

Chuẩn bị: máy đếm nhịp 60 nhịp/phút (ứng dụng điện thoại), thước hoặc vạch dấu 20 cm (xô: 10 cm), que khuấy nếu đo trong xô, cáp JTAG cho file thô.

| `T.place` | Các lượt `g` (A thang 22/12, `T.move_frames = 100` khung mỗi lượt) | File thô (FEC, A 0,2) |
|---|---|---|
| `'be'` (mặc định), danh sách `T.move_be` | FEC 0,022: đứng yên, 5, 10, 20 cm/s; REP2 0,014: 10 cm/s | 10 và 20 cm/s |
| `'xo'`, danh sách `T.move_xo` | FEC 0,07: đứng yên, 10 cm/s; FEC 0,1: khuấy nước | 10 cm/s và khuấy |

- Trước mỗi lượt script in hướng dẫn và **chờ Enter**. Sau Enter có 3 giây im lặng rồi mới tới khung đầu.
  - *Đứng yên*: giữ hai đầu dò đứng yên, không chạm vào dây.
  - *Đưa tay*: đưa đầu **thu** ra xa rồi lại gần đầu phát, quãng 20 cm (xô 10 cm), theo máy đếm nhịp. Ở bể, mỗi chiều 4 nhịp là 5 cm/s, 2 nhịp là 10 cm/s, 1 nhịp là 20 cm/s; ở xô, 1 nhịp là 10 cm/s. Bấm Enter rồi đưa ngay, đều tay tới khi script in `XONG`. Không chạm thành. Không cần đúng tốc độ: tốc độ thật của từng khung tính được từ `cfo_hz` (22 Hz mỗi m/s), và khi đọc kết quả thì dùng tốc độ này, không dùng số trong tên lượt.
  - *Khuấy*: khuấy nước đều bằng que tới khi in `XONG`, không chạm đầu dò.
- Tên lượt có đuôi `_yen`, `_di5`, `_di10`, `_di20`, `_khuay`.
- Bảng riêng: `RX2 buoc cu` là khung đúng ở `how` 0–5 (bằng app 4.3), `co bam kenh` là tổng khi thêm các khung chỉ đúng nhờ bám kênh (`how` từ 6).
- Cột `CFO sd` (độ lệch chuẩn của `cfo_hz` ở các khung RX2 đúng) kiểm tốc độ tay: 5 / 10 / 20 cm/s cho khoảng 1,1 / 2,2 / 4,5 Hz. Nhiễu đã cho sẵn khoảng 0,7 Hz ở FEC A 0,022 và 1,2 Hz ở REP2 A 0,014 (đo trên bộ giả lập), nên phải so với lượt đứng yên; ở 5 cm/s chênh lệch này nhỏ, chỉ đọc được gần đúng.
- **Không có tiêu chí đạt/không đạt** cho phần này, vì tốc độ tay mỗi lần một khác. Script vẫn cảnh báo nếu bỏ gói (`tran`), I2S drops hoặc `ms max` từ 300 ms.
- `T.rec_move = true` (mặc định): sau các lượt trên, ghi 2 file thô 32,8 s khi đang đưa tay hoặc khuấy, tên file có `tho_di10`, `tho_di20`, `tho_khuay`. Tiếp tục đưa tay cả lúc máy đang tải file qua JTAG, tới khi in `XONG`. Script giải thử ngay và in số khung tìm được, số đúng ở các bước cũ và số đúng khi có bám kênh. Không có cáp JTAG hoặc XSCT lỗi thì chỉ cảnh báo rồi chạy tiếp.
- `T.only_move = true`: bỏ bảng biên độ và phần tốc độ, chỉ đo lại phần này (vẫn tự chỉnh mức), khoảng 10 phút. Lúc script đo mức, giữ đầu thu ở **giữa quãng đưa tay**: ngày 29/12 đo mức ở chỗ tín hiệu mạnh, khi di chuyển SNR trung vị chỉ còn khoảng 1 dB và hai lượt đó không dùng được.
- Phân tích file thô khi di chuyển: `rx2_mc spd 40 1 1 0.1 4,5,6,7,8,10,12 <file_raw.bin> ...` cộng nhiễu vào từng khung rồi chia nhóm theo tốc độ thật (cách dùng ở đầu `sw/tools/rx2_mc.c`).

**Đo trong xô** (`T.place = 'xo'`): chỉ chạy phần di chuyển. Trong xô tín hiệu mạnh hơn bể khoảng 25 dB, nên script đo mức ở biên độ phát 0,003; `att` khoảng −25 dB là đúng và không bị cảnh báo. Đừng tăng `T.level_amp`: đo ở mức cao thì SNR bị vang của xô chặn trên và tự chỉnh mức sẽ sai.

Dự kiến (mô phỏng, % khung đúng):

| Lượt | Các bước cũ (%) | Có bám kênh (%) |
|---|---|---|
| Bể, FEC 0,022, đứng yên | 88–100 | 90–100 |
| Bể, FEC 0,022, 5 / 10 / 20 cm/s | 64 / 51 / 45 | 90 / 89 / 86 |
| Bể, REP2 0,014, 10 cm/s | 64 | 91 |
| Xô, FEC 0,07, đứng yên | 100 | 100 |
| Xô, FEC 0,07, 10 cm/s | 0–50 | 92–99 |
| Xô, FEC 0,1, khuấy (bọt khí làm yếu tới 14 dB) | 10–100 | 70–100 |

### Cách đếm khung (`matlab/rx2_slot_count.m`)

- Ô nhịp dựng từ dòng `X`: ô `k` ở `t0 + k·T` (T = 510 ms, phần tốc độ là 510 · 1500 / (1500 + v) ms), dòng `X` thuộc ô nếu lệch không quá 15 ms.
- **phat** = từ ô đầu tới ô cuối có dòng `X`. Khung sau dòng `X` cuối không tính, vì RX2 ra chậm hơn PL.
- Dòng `F` thuộc ô nếu `t_F − t_ô` trong −60…+250 ms; ngoài mọi ô là bắt nhầm (`batnham`).
- `PL>RX2` = số khung PL đúng mà RX2 sai hoặc không thấy (mong đợi 0). `RX2>PL` là ngược lại.
- `ms max` có thể tới **100–200 ms** ở mức yếu và khi di chuyển (app 4.2: 27 ms), vì khung hỏng nào cũng được thử thêm tối đa 8 vòng bám kênh. Vẫn bình thường nếu dưới 300 ms và `tran` = 0.
- Cảnh báo riêng: số ô ít hơn 95 % số khung đã phát, PL có khung đúng trước dòng `X` đầu, `overrun` > 0, `I2S drops` > 0, mất dòng `rx2:`.

### File kết quả

Trong `matlab/data/rx2_<yyyymmdd>/`:
- `<lượt>.csv` (khung PL), **`<lượt>_x.csv`** (khung RX2, đủ cột dòng `X`), `<lượt>.log`, `runs.csv` (số khung là của PL; cột note có `[soft … clamp … rx2 … comb …]`);
- `RX2_results_<thời gian>.txt` và `.csv` (`amp` là A thang 22/12, `amp_tx` biên độ phát thật, `snr_set` SNR đặt; `speed_mps` = 0 ở bảng biên độ, NaN ở phần di chuyển; `rx_old` / `rx_track` là số khung RX2 đúng ở các bước cũ / nhờ bám kênh; `move_cms` là tốc độ đưa tay, 0 khi đứng yên hoặc khuấy, NaN ở các phần khác; `cfo_sd` là độ lệch chuẩn của `cfo_hz`).

## 4. Văn bản ở tín hiệu yếu (≈ 10 phút)

Sau `test_rx2.m` board vẫn ở gain 7, rmin 6000, AGC tắt và **test bật**: gõ `k` để tắt test, `e` đến khi có REP2, `s` để kiểm.

`run_tx.m`: `S.mode = 'text'`, `S.fec = 'rep2'`, `S.repeat = 3`, `S.gap_ms = 150` (như mô phỏng), `S.out_ch = 0` (cả hai ngõ ra như `test_rx2.m`; một ngõ ra yếu hơn khoảng 6 dB). `run_tx` không tự chỉnh mức: đặt `S.amp` = A trong bảng × hệ số ở dòng `Tu chinh muc … bien do phat = A x …` của `test_rx2.m`. Làm ở A 0,02 → 0,0125 → 0,01 → 0,008. Mỗi mức làm hai lượt: gộp bật, rồi gõ `C` (gộp tắt).

| A (thang 22/12) | gộp bật: đủ bản tin? (khung đúng / gộp) | gộp tắt: đủ bản tin? |
|---|---|---|
| 0,02 | | |
| 0,0125 | | |
| 0,01 | | |
| 0,008 | | |

Ghi mức thấp nhất còn đủ bản tin ở mỗi cột. Xong gõ `C` để bật lại.

## 5. Dự kiến và tiêu chí đạt

Dự kiến quy từ mô phỏng theo số đo 22/12, với kênh và nhiễu như hôm đó (A là thang 22/12):

| | PL mềm | RX2 (dự kiến) |
|---|---|---|
| REP2, 90 % khung đúng | A ≈ 0,024 (đã đo) | A ≈ 0,011 |
| FEC, 90 % khung đúng | A ≈ 0,034 (đã đo) | A ≈ 0,016 |
| Văn bản REP2 phát 3 lần, nhận đủ | A ≈ 0,022 (mô phỏng) | A ≈ 0,008 (có gộp) |
| Văn bản FEC phát 3 lần, nhận đủ | A ≈ 0,03 (mô phỏng) | A ≈ 0,011 (có gộp) |

**Đạt khi** (script in ở cuối bảng):
1. RX2 không kém PL ở mọi biên độ.
2. Lợi ≥ 4 dB ở mức 90 % khung đúng, cho cả REP2 và FEC. Lợi = 20·log10(A₉₀ PL / A₉₀ RX2), nội suy theo dB như `test_soft.m`. A₉₀ nằm ngoài dải đo thì script in cận và chỉ kết luận khi cận đã đủ. Với FEC, RX2 của app 4.4 có thể còn trên 90 % ở A nhỏ nhất (0,016); khi đó script in `loi >= …`, tức lợi thật còn cao hơn số này.
3. Thời gian RX2 lớn nhất mỗi gói < 300 ms (một gói baseband dài 512 ms), `overrun 0`.
4. `I2S drops 0`.
5. Phần tốc độ: RX2 đúng ≥ 95 % ở mọi tốc độ.

% khung đúng trên bộ giả lập (200 khung mỗi ô). "Tone" là tone 30 kHz 10 LSB như lúc mạnh nhất ngày 24/12:

| REP2, A | 0,036 | 0,029 | 0,025 | 0,0145 | 0,0125 | 0,011 | 0,01 |
|---|---|---|---|---|---|---|---|
| PL, không tone / tone | 100 / 90 | 100 / 82 | 96 / 47 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| RX2, không tone / tone | 100 / 100 | 100 / 100 | 100 / 100 | 100 / 100 | 100 / 100 | 95 / 96 | 70 / 66 |

| FEC, A | 0,05 | 0,04 | 0,034 | 0,029 | 0,02 | 0,018 | 0,016 |
|---|---|---|---|---|---|---|---|
| PL, không tone / tone | 100 / 91 | 99 / 90 | 94 / 84 | 62 / 45 | 0 / 0 | 0 / 0 | 0 / 0 |
| RX2, không tone / tone | 100 / 100 | 100 / 100 | 100 / 100 | 100 / 100 | 100 / 100 | 100 / 100 | 93 / 94 |

App 4.3 ở ba mức REP2 yếu nhất, không tone: 99 / 86 / 47; ở FEC A 0,016: 83.

Phần tốc độ: RX2 100 % ở cả ba tốc độ, cả hai loại (100 khung mỗi ô).

Phần di chuyển trên bộ giả lập (100 khung mỗi lượt; lượt đưa tay và khuấy thêm tia thứ hai 0,7, trễ 1,5 ms, quay 2 Hz, giống nhau ở mọi tốc độ). Đây là kênh giả định để thử script, không phải dự báo; dự báo xem bảng ở mục 3.

| `T.place` | Lượt | Các bước cũ (%) | Có bám kênh (%) |
|---|---|---|---|
| `'be'` | FEC 0,022 đứng yên | 100 | 100 |
| `'be'` | FEC 0,022 đưa tay (cả ba tốc độ) | 0 | 100 |
| `'be'` | REP2 0,014 đưa tay | 0 | 95 |
| `'xo'` | FEC 0,07 đứng yên | 100 | 100 |
| `'xo'` | FEC 0,07 đưa tay; FEC 0,1 khuấy | 0 | 100 |

Cách đọc khi kết quả lệch:
- **PL thấp ở cả biên độ lớn, cột `batnham` khác 0** ở nhiều lượt: tone 30 kHz đang bật. PL chịu ảnh hưởng, RX2 thì không. Độ lợi tính được khi đó cao hơn thật, vì A₉₀ của PL bị tone đẩy lên; ghi rõ khi báo cáo.
- **RX2 ở A 0,0145 đứng yên dưới 95 %**: phần tốc độ không kết luận được gì. So cột `SNR` với `SNRdat` trước.
- **Script in "chua ket luan"**: gửi file kết quả, không tự đổi dải biên độ.

## 6. Sau buổi đo

- Commit thư mục `matlab/data/rx2_<ngày>/`, viết `docs/MEAS_<ngày>_RX2.md` theo mẫu `docs/MEAS_20261222_SOFT.md`.
- Nếu `max` > 300 ms hoặc `overrun` > 0: gửi dòng dừng `g` và file `_x.csv` (cột `ms`), **đừng tự đổi hằng số** trong khối RX2.

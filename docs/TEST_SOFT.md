# Thử quyết định mềm ở bể – bitstream rev 5 + app rev 4.0 (nhánh `soft`)

Kế hoạch đo cho pha C/D của `docs/CLAUDE_TASK_SOFT.md`. Mục tiêu: so REP2 và FEC giải **cứng** (`soft 0`, giống rev 4) với giải **mềm** (`soft 1`: λ 8 bit, Viterbi mềm, kẹp 4 × trung vị) trên **cùng tín hiệu, cùng rmin**, chạy liền nhau ở từng biên độ phát.

Bản demo bảo vệ (bitstream rev 4 + app 3.9, `C:\vitis_ws2`/`C:\vitis_ws3`) **không bị đụng**. Mọi thứ của bản mềm nằm trong `build_soft/` và `C:\vitis_ws5`.

## 1. Nạp bitstream rev 5 + app 4.0

| Mục | Đường dẫn | md5 |
|---|---|---|
| Bitstream rev 5 | `build_soft/ofdm33_rx_rev5.bit` (trong XSA: `build_soft/ofdm33_rx_rev5.xsa`) | `a256cc5b…` / xsa `815abdfe…` |
| Workspace Vitis | `C:\vitis_ws5`, platform `ofdm33_plat_r5`, app `ofdm33_app` | |
| ELF app 4.0 | `C:\vitis_ws5\ofdm33_app\build\ofdm33_app.elf` (bản sao `build_soft/ofdm33_app_rev40.elf`) | xem `md5sum` lúc build |

1. Đóng Tera Term và các cửa sổ Vitis đang mở `C:\vitis_ws2` / `ws3`. ZCU104: SW6 về JTAG, cắm J164, cấp nguồn (như `docs/build_rev4/HUONG_DAN_VITIS.md`).
2. Vitis 2024.2 → *File → Open Workspace* `C:\vitis_ws5`. Trong *Run → Open Settings* của `ofdm33_app`, kiểm ba mục:
   - *Bitstream File* = bit của `ofdm33_plat_r5` (`ofdm33_rx_rev5.bit`, md5 `a256cc5b…`);
   - *Program Device* và *Reset System* đều được tích;
   - *FSBL* = `ofdm33_plat_r5\export\ofdm33_plat_r5\sw\boot\fsbl.elf`.
3. **Run**. Mở UART 115200 8N1 (hoặc `ofdm33_gui`) rồi kiểm:
   - dòng chào `OFDM33 RX app rev 4.0 (...)`, **không** có dòng `# PL without soft output ...` (dòng này nghĩa là đang chạy bitstream rev 4);
   - lệnh `s` in `... verbose 0  soft 1  clamp 1  pl 5`. Mặc định sau khi nạp: soft 1, kẹp bật.
4. Sửa source thì build lại bằng `C:\Xilinx2\Vitis\2024.2\bin\vitis.bat -s docs\build_rev5\build_app_ws5.py`. Nếu báo `workspace already in use`: đóng Vitis IDE, hoặc dừng tiến trình `java`/`python` của Vitis còn sót.

### Lệnh mới (app rev 4.0)

| Phím | Tác dụng | Dòng trả lời |
|---|---|---|
| `S` | quyết định mềm bật/tắt (gpio_cfg bit 7 = `soft_en`) | `soft mode ON (...)` / `soft mode off (hard bits, as rev 3.9)`; trên bitstream rev 4: `soft mode: PL khong ho tro ...` |
| `K` | kẹp \|λ\| ở 4 × trung vị của khung bật/tắt (mặc định bật) | `soft clamp ON (...)` / `soft clamp off` |
| `s` | thêm `soft 0\|1  clamp 0\|1  pl 5\|4` (`pl 5` = PL có ngõ ra mềm) | |

Phím `o` vẫn là toffs như các bản trước, vì tài liệu thiết kế định `o` cho lệnh mềm nhưng `o` đã có chủ.

Trong `g`:
- đầu lượt in `SOFT ON (8-bit lambda, soft Viterbi, clamp 4 x median, hard fallback)`;
- mỗi khung mềm (1792 byte) có tag `  soft` (Viterbi mềm) hoặc `  hard` (khung không mã hoặc dự phòng cứng);
- dòng dừng thêm `| soft <n>, hard <n> | decode avg <ms> ms, max <ms> ms`.

Ở khung mềm, các trường có nghĩa như sau:
- `fixed` (trường 8 của dòng `F`) = số bit kênh sai so với từ mã mã hoá lại;
- `erased` (trường 9, chỉ REP2) = số bit mã có |λ1 + λ2| ≤ 2;
- cột `bytes` = 1792 cho biết khung mềm. `rx_log` / GUI / `test_ho` đã hiểu các nghĩa này.

## 2. Thử nhanh trước khi đo (≈ 10 phút, bể, A = 0,3)

1. **Mềm / cứng:** gõ `e` đến khi có REP2, `k` (test). Phát `run_tx.m` (`S.mode = 'test'`, `S.fec = 'rep2'`, `S.amp = 0.3`).
   - `g` với `soft 1`: dòng `F` có `bytes` = 1792; dòng dừng có thời gian giải.
   - `S`, rồi `g` lần nữa: `bytes` = 224, `soft 0, hard 0`.
2. **Đổi chế độ khi đang thu:** để `run_tx` phát liên tục.
   - `g` ở `soft 1`, dừng, gõ `S`, rồi `g` ngay: khung đầu tiên không được BAD vì độ dài. App nhận cả 224 lẫn 1792 byte và giải theo độ dài thực nhận.
   - Làm ngược lại (`soft 0` → `soft 1`).
3. **Thời gian giải:** ghi `decode avg / max` ở cả FEC và REP2. Ước tính trên PC là ~1 ms/khung ở `-O0`; A53 chậm hơn vài lần, nên dự kiến cỡ 5–20 ms.
   - Nếu `max` > 100 ms: thêm `FEC_O2` vào `USER_COMPILE_DEFINITIONS` (`C:\vitis_ws5\ofdm33_app\src\UserConfig.cmake`) rồi build lại.
   - Giới hạn đạt là < 200 ms.
4. **`soft 0` trên rev 5 = rev 4:** ở `soft 0`, một lượt REP2 A = 0,2 phải cho kết quả cùng cỡ bảng 17/12 (`matlab/data/rev4_20261217`, 150/150 khung, BER kênh ≈ 9 %).

## 3. Cấu hình đo

Giống 09/12 và 17/12:
- không ampli, Focusrite max volume, cắt đỉnh 7 dB (cả REP2 lẫn FEC);
- gain_shift 4, AGC tắt, thr 180, nb bật, ltf 0;
- 150 khung/lượt, khoảng nghỉ 150 ms.

Ngày 17/12 tín hiệu mạnh hơn 09/12 khoảng 3,5 dB: REP2 A = 0,2 đã đúng 150/150, BER kênh 9 %. Vì vậy dải biên độ được **kéo xuống**. Các bước cách nhau khoảng 1–1,5 dB quanh vách, đủ mịn để nội suy A₉₀ cho cả cứng lẫn mềm:

| Loại | Biên độ A | Mỗi A |
|---|---|---|
| REP2 | 0,2 / 0,17 / 0,15 / 0,135 / 0,12 / 0,1 | `soft 0` rồi `soft 1`, liền nhau, cùng rmin |
| FEC | 0,3 / 0,25 / 0,2 / 0,17 / 0,15 | `soft 0` rồi `soft 1` |

- Nếu REP2 mềm vẫn ≥ 90 % ở A = 0,1: thêm 0,085 và 0,07.
- Nếu REP2 cứng còn < 90 % ở A = 0,2: thêm 0,25. Lúc đó A₉₀ cứng nằm ngoài dải và lợi chỉ là cận dưới.

**rmin:** một giá trị cho mỗi biên độ, dùng chung cho cả `soft 0` và `soft 1`.
- Đầu buổi đo nhiễu bằng `n` (R_noise) và đo tone 33 kHz bằng `l` (|bb|).
- `rmin(A) = √(R_noise · R_signal(A))` (`rmin_rule.m`, |bb| tỉ lệ với A); rmin giảm dần theo biên độ.
- Không đặt dưới 800 (09/12: `g` im lặng ở 800 cho 0 dòng `F`), và không dưới mức đã từng bắt nhầm.
- **Mỗi rmin mới phải chạy `g` im lặng 30 s.** Có dòng `F` thì nhân rmin với 1,5 rồi kiểm lại, tối đa 3 lần.
  - rmin đã tăng mà im lặng sạch thì thành sàn cho các biên độ sau.
  - Hết 3 lần mà vẫn còn dòng `F`: script in **cảnh báo lớn** và ghi vào `SOFT_results`. Biên độ đó dùng rmin cuối nhưng sàn không bị nâng, để rmin không leo mãi. Lượt đó có thể lẫn khung bắt nhầm: tìm nguồn nhiễu trước khi tin kết quả.

## 4. Chạy tự động: `matlab/test_soft.m`

```matlab
cd matlab
test_soft            % sửa khối T.* đầu file nếu cần (COM, biên độ, số khung)
```

- Trước khi chạy: đóng Tera Term; board đã nạp rev 5 + app 4.0. Script tự dừng nếu `s` không có `soft` hoặc `pl` ≠ 5.
- Script tự đặt AGC tắt, gain 4, thr 180, ltf 0, nb bật, test bật, kẹp bật.
- Đo rmin: script hỏi một lần "KHÔNG phát gì" để chạy `n`, sau đó tự phát tone để chạy `l`.
- Với mỗi loại × biên độ:
  1. kiểm `g` im lặng nếu rmin mới;
  2. phát 150 khung, chạy `g` với `soft 0` (lệnh `S`, đọc lại `s`);
  3. phát lại cùng tín hiệu, chạy `g` với `soft 1`.
- `T.softs = [0 1]` (mặc định) chạy cứng trước. Có thể đặt `[1 0]`, chỉ `1` hoặc chỉ `0`. Đặt `T.rep2_amps = []` hoặc `T.fec_amps = []` để bỏ hẳn một loại.
- Thời gian: 22 lượt × khoảng 1,6 phút (chu kỳ khung 510 ms), cộng các lần kiểm im lặng, tổng ≈ 50–80 phút.
- Kết quả lưu ở `matlab/data/rev5_<yyyymmdd>/`:
  - CSV/log của từng lượt `g` (tag `SOFT_<loại>_A<1000·A>_s<soft>`, `SOFT_imlang_r<rmin>`);
  - một dòng mỗi lượt trong `runs.csv` (cột note có thêm `[soft s clamp c]`);
  - bảng tổng `SOFT_results_<thời gian>.txt` và `.csv`.
- Chạy khô không cần board để xem trình tự lệnh: đặt `T.dry_run = true` (kết quả là số giả).

### Cách đếm khung (`matlab/soft_frame_count.m`)

Script không dùng `classify_frames.m`. Hàm đó coi khung CRC sai có `raw_err` > 200 là bắt nhầm, nên ở REP2 A = 0,2 ngày 09/12 nó chỉ đếm được 23 khung thật, trong khi board phát hiện 150. `classify_frames.m` giữ nguyên vì các script khác còn dùng.

| Cột | Cách tính |
|---|---|
| **phát** | Số ô nhịp khung từ dòng `F` đúng nhịp đầu tiên đến cuối cùng: `round((t cuối − t đầu) / chu kỳ) + 1`. Chu kỳ được khớp trên các khung CRC đúng. Với `test_soft` chu kỳ danh nghĩa là 510 ms (360 ms khung + 150 ms nghỉ). Cộng thêm **mdau**. |
| **phát hiện** | Bộ đếm của board ở dòng dừng `g` (`detected n`), tính cả khung bắt nhầm. Chỉ để tham khảo, **không** dùng để tính tỉ lệ. Dấu `!` nghĩa là lượt không được dùng để tính dB (xem dưới). |
| **đúng** | Số dòng `F` có CRC đúng. % đúng = đúng / phát, **không** chia cho 150 cố định. |
| **mất** | Số ô nhịp không có dòng `F` nào, cộng thêm **mdau**. |
| **mdau** | Số khung mất **trước** dòng `F` đúng nhịp đầu tiên. Tín hiệu luôn phát từ seq 0 và lặp lại 50 khung, nên suy được từ khung CRC đúng đầu tiên (seq *s*, ô nhịp *k_ok*) và ô đúng nhịp đầu tiên *k_dau*: `mdau = mod(s − (k_ok − k_dau), 50)`. Không có khung CRC đúng nào thì ghi `-` và không cộng. |
| **bắt nhầm** | Khung CRC sai **và** lệch nhịp. Khung CRC sai mà đúng nhịp là lỗi giải mã. Nếu không có khung CRC đúng nào để làm mốc nhịp thì ghi `-` (NaN) và cuối dòng có `khong co moc nhip, khong ro mat dau luot`; phát / mất vẫn được tính, trên mọi dòng `F`. |

**Cửa sổ "đúng nhịp" là [−5, 5 + trễ] ms, không phải ±5 ms.** App lấy `t_ms` **sau** khi giải mã (`sw/ofdm33_app.c`, `cmd_run`), và khung giải hỏng phải thử hết các bộ giải nên tới trễ hơn.
- Log 09/12 (app 3.9): 263/271 khung CRC sai trễ 9–12 ms so với nhịp của khung đúng. 8 khung còn lại đều ở lượt REP2 A = 0,2: 2 khung lệch trong ±5 ms và 6 khung tới sớm 45–76 ms.
- Nếu dùng ±5 ms, FEC A = 0,3 sẽ ra 138 bắt nhầm trên 150 khung, trong khi thực tế không có khung nào.
- Trễ = max(15 ms, thời gian giải lớn nhất của lượt). Đặt `T.late_ms` để chọn tay; `T.late_ms = 0` cho cửa sổ đối xứng ±5 ms.
- Khung tới **sớm** (ví dụ −45 ms) là bộ dò kích nhầm trong khoảng lặng trước khung. Trường hợp này thường kéo theo khung thật bị mất ở ô đó.
- **Tỉ lệ bắt được khung** `det_pct` = 100·(phát − mất) / phát. Không dùng bộ đếm của board, vì nó gồm cả bắt nhầm nên che khung mất: 09/12 REP2 A = 0,2 mất 3 khung mà phát hiện / phát ra 102 %, còn `det_pct` là 98,0 %.

**Lượt bị loại khi tính dB.** Chỉ cần lượt cứng hoặc lượt mềm bị loại thì bỏ biên độ đó ở cả hai:
- **`det_pct` < 95 %:** cảnh báo `mat x / phat y`.
- **Lượt thiếu, số dòng `F` < `T.frames`:** cảnh báo `luot thieu: n / 150 dong F`. Trong thời gian chờ, script phát khoảng 168 khung, nên thiếu 150 dòng nghĩa là đã mất từ khoảng 10 % trở lên. Điều kiện này bắt được khung mất ở cuối lượt. Ví dụ 09/12, FEC ở rmin 2000 chỉ nhận 1 dòng `F` mà `det_pct` vẫn ra 100 %.
- Không dùng điều kiện phát < 95 % `T.frames`: lượt dừng ở 150 dòng `F` gồm cả bắt nhầm, nên chỉ 8 khung bắt nhầm là lượt tốt bị loại oan.

**mdau > 18** (`T.head_max`): cảnh báo riêng, vì nhiều khả năng `g` bắt đầu trễ hơn lúc phát chứ không phải mất khung. Nên **đo lại** lượt đó. mdau = 49 thường là một khung bắt nhầm rơi đúng nhịp ngay trước khung thật đầu tiên.

`mdau` chỉ đúng khi tín hiệu phát từ seq 0, nên phải truyền `opt.seq_len = 50`; `test_soft` tự truyền. Với log phát bằng `run_tx` (như 09/12) thì không truyền. Kiểm trên 8 lượt bể 17/12 có cùng cách phát (`LTF_3a/3b/3c`, `NB*_khongtone`): `mdau` = 0 ở cả 8.

Kiểm trên log 09/12 (`test_soft_tools`, mục 4):

| Lượt (09/12, app 3.9) | phát hiện | đúng | phát | mất | bắt nhầm | `det_pct` | `classify_frames` cũ |
|---|---|---|---|---|---|---|---|
| REP2 A 0,2, rmin 800 | 150 | 23 | 147 | 3 | 6 | 98,0 % | 23 khung thật, 127 bắt nhầm |
| FEC A 0,3, rmin 1200 | 150 | 12 | 150 | 0 | 0 | 100 % | 12 khung thật, 138 bắt nhầm |

Làm tay bằng GUI cũng được: ô **mềm (S)** / **kẹp (K)** ở cột điều khiển. Ô trạng thái FEC hiện `· mềm`; bảng khung có cột loại `REP2 mềm` / `FEC cứng`; dòng dừng có thời gian giải. Nút Preset bể không đổi soft, cũng như không đổi loại khung.

`test_ho.m` (hồ) có thêm `T.soft = true`: script đặt soft bằng `S` trước H3, ghi chế độ vào tóm tắt, vào `ho_points.csv` (cột `soft`) và vào `h3_summary.csv` (cột `soft`, `dec_avg_ms`, `dec_max_ms`).

## 5. Bảng kết quả (mẫu `SOFT_results_*.txt`)

| Loại | A | rmin | soft | phát | phát hiện | đúng (%) | mất | mdau | bắt nhầm | BER kênh | trên | xóa* | giải mã TB / max (ms) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| REP2 | 0,2 | … | 0 | … | … | … (…%) | … | … | … | … | F | … | … |
| REP2 | 0,2 | … | 1 | | | | | | | | OK*n* | | |
| … | | | | | | | | | | | | | |
| FEC | 0,15 | … | 1 | | | | | | | | | | |

\* REP2 cứng: cặp bản sao khác nhau. REP2 mềm: bit mã có |λ1 + λ2| ≤ 2 (trung bình mỗi khung).

BER kênh, theo cột **trên**:
- **F**, lượt cứng: tính trên **mọi** dòng `F`, như trước (FEC = `fixed`, REP2 = `erased + 2·fixed`).
- **OK*n***, lượt mềm: **chỉ** tính trên *n* khung CRC đúng. Ở khung mềm, `raw_err` là số bit dấu khác với từ mã được mã hoá lại từ bản tin giải ra. Con số này chỉ bằng số bit kênh sai khi giải đúng; ở khung hỏng nó vô nghĩa.
- Vì vậy BER kênh của lượt mềm thường thấp hơn lượt cứng cùng biên độ (vì đã lọc theo khung đúng). Đừng so hai cột này với nhau.

File `.csv` cùng tên có đủ các cột, cùng với `f_rows` (số dòng F), `det_pct`, `chber_on`, `chber_n`, `late_ms`, `missed_head` (mdau) và `used` (1 = dùng để tính dB).

## 6. Tiêu chí đạt (script in ở cuối bảng)

**Tiêu chí chính: lợi REP2 ≥ 1,5 dB** (`T.gain_db`).
- Lợi = 20·log10(A₉₀ cứng / A₉₀ mềm), trong đó A₉₀ là biên độ đạt 90 % khung đúng (đúng / phát).
- A₉₀ được nội suy theo dB giữa biên độ **lớn nhất còn < 90 %** và biên độ ngay trên nó. Cách chọn này chịu được một điểm nhiễu bất thường.
- Chỉ dùng các biên độ mà cả lượt cứng lẫn lượt mềm đều đủ `T.frames` dòng `F` và có `det_pct` = (phát − mất) / phát ≥ 95 %.
- Nếu một A₉₀ nằm ngoài dải đo, script in **cận**, ví dụ `loi >= 1.8 dB`. Kết luận chỉ là `DAT` khi cận đã chắc chắn ≥ 1,5 dB. Ngược lại script in `CHUA KET LUAN` kèm gợi ý mở rộng dải biên độ.
- Mô phỏng pha A dự đoán REP2 lợi khoảng 1–2,5 dB trên kênh bể/hồ, FEC khoảng 0,5–4 dB.

Tiêu chí phụ (script in để tham khảo):
1. Ở biên độ mà REP2 **cứng** chỉ còn ≤ 20 % khung đúng, REP2 **mềm** đạt ≥ 90 %.
2. Không hồi quy ở biên độ lớn nhất: mềm ≥ cứng − 2 %.
3. Thời gian giải lớn nhất (mềm) < 200 ms.
4. `soft 0` trên rev 5 cho kết quả như rev 4: so với bảng 09/12 / 17/12 ở cùng biên độ, và với lượt thử nhanh mục 2.4.

FEC cũng được tính lợi và in ra, nhưng không thuộc tiêu chí chính.

## 7. Sau buổi đo

- Commit thư mục `matlab/data/rev5_<ngày>/` và `runs.csv` như các lần trước. Viết `docs/MEAS_<ngày>_SOFT.md` theo mẫu `docs/MEAS_20261209_REP2.md`.
- Nếu có lượt mềm hỏng mà dự phòng cứng cứu được (tag `hard` ở khung có mã, hoặc `hard <n>` > 0 ở dòng dừng): ghi lại. Mô phỏng chỉ thấy trường hợp này khi có nhiễu xung.
- Bắt baseband (`d`, đọc bằng `read_uart_dump.m`) ở một biên độ gần vách giúp chạy lại offline: `ofdm_rx_ref(x, P, 'baseband', struct('fec', 2, 'soft', 8))` cho λ theo mô hình bit-exact của PL và giải như app 4.0, để so với kết quả trên board.

# CLAUDE_TASK_RX2D – RX2 bám kênh khi đầu dò chuyển động (app rev 4.4)

Repo `C:\Users\npcuo\Documents\ofdm33`, nhánh **`soft`**, trả lời bằng tiếng Việt. Một pha, không cần bo. Ràng buộc như `docs/CLAUDE_TASK_RX2.md` mục 2.

## 1. Vì sao

Khi đầu dò chuyển động, các tia quay lệch nhau và kênh ước lượng ở LTF chỉ đúng được vài ký hiệu. Lượt di chuyển trong xô 12/11: PL và RX2 đều hỏng cả 7 khung.

Khối RX2 bản 4 thêm bước (C), chỉ chạy khi mọi bước cũ đều sai CRC: bám kênh theo từng ký hiệu bằng tối đa 24 tap, lặp tối đa 8 vòng với bộ giải max-log-MAP. Cách làm và bảng đầy đủ: mục cuối của `SIM_RX2.md` mới.

Vì giải thử nhiều lần hơn, phép kiểm sau CRC (`rx2_header_ok`, dùng cho mọi bước của RX2) cũng chặt hơn: khung thử phải đúng nội dung biết trước, khung văn bản phải là UTF-8 không có ký tự điều khiển, phần đệm phải bằng 0. Mọi khung đúng đều qua; 0 khung nhầm trong 100 000 khung văn bản mô phỏng ở vùng khó.

| % khung đúng (FEC) | App 4.3 | Khối mới |
|---|---|---|
| Khung ghi thật, xô 12/11, di chuyển đầu thu | 0/7 | 7/7 |
| Khung ghi thật cộng nhiễu: xô khuấy, 6 dB | 41 | 92 |
| Khung ghi thật cộng nhiễu: bể di chuyển lượt 1, 4 dB | 44 | 74 |
| Mô phỏng kênh kiểu hồ, 10 cm/s, 12 dB | 63 | 99 |

Đã kiểm: 212/212 khung cũ được tìm như trước, 202 dòng không đổi, 10 dòng đổi đều do bước mới; `nstep 6` cho lại đúng từng dòng của bản 3; x86 và aarch64 trùng nhau; bo giả lập 23/23.

## 2. Việc

1. Chép đè `docs/rx2/v4/`:
   - `rx2_block.c`, `expected.txt`, `SIM_RX2.md`, `rx2_host.c` lên `docs/rx2/`; `rx2_host.c` lên cả `sw/tools/`;
   - `app_sim.c`, `app_sim_tests.h` lên `sw/tools/app_sim/` (thêm bài `track` và ba tham số cuối của `-run`: `a2 dop d2`);
   - `rx2_mc.c` lên `sw/tools/` (mô phỏng Monte Carlo của RX2, công cụ mới). Dịch thử một lần với `-Wall`, chạy `rx2_mc sim ho 0.1 12 1000 101 1`: phải ra khoảng 62,6 → 98,9 %.
   Xong thì xóa thư mục `docs/rx2/v4/`.
2. `sw/ofdm33_app.c` (giữ kiểu xuống dòng CRLF của file):
   - đưa khối RX2 nguyên văn vào;
   - trong `rxq_step`: `rx2_next(t1, 3 - t1, 6, ...)` thành `rx2_next(t1, 3 - t1, 7, ...)`;
   - chú thích ở đầu phần "RX2 in 'g'": một lần `rx2_next` mất `10 .. 100 ms` thành `10 .. 150 ms`;
   - banner `app rev 4.4`, changelog. Không sửa gì khác trong app.
   - Build vào `C:\vitis_ws5`, chép ELF ra `build_soft/ofdm33_app_rev44.elf`, giữ các bản cũ.
3. `matlab/rx2_offline.m`: `nstep` mặc định 7, cho phép 1..7; dòng trợ giúp `how` thêm `6 bám kênh, lượt đầu; 7-14 bám kênh, vòng lặp`.
4. `matlab/test_rx2_host.m`: bài `text_rep2_x3.bin` đổi thành comb 0 đúng 1/15, comb 1 đủ seq 0–4 (bản 4 đúng 6 khung vì có một khung không cần gộp).
5. `matlab/test_rx2.m`, thêm phần **di chuyển đầu thu thật**, chạy sau phần tốc độ, trước phần ghi file thô cũ (`T.rec`):
   - `T.place = 'be'` (mặc định) hoặc `'xo'`, chọn danh sách lượt `T.move`, mỗi dòng {loại, A thang 22/12, tốc độ cm/s, ghi chú}. `T.move = {}` để bỏ, `T.move_frames = 100`.
     - `'be'`: FEC 0,022 đứng yên; FEC 0,022 ở 5, 10, 20 cm/s; REP2 0,014 ở 10 cm/s. Quãng tay `T.move_cm = 20`.
     - `'xo'`: FEC 0,07 đứng yên; FEC 0,07 ở 10 cm/s; FEC 0,022 khuấy nước. Quãng tay 10 cm. Với `'xo'` tự đặt `T.rep2_amps`, `T.fec_amps`, `T.speeds` = `[]`, và `T.level_amp = 0.01` (trong xô tín hiệu mạnh hơn bể khoảng 20 dB; đo mức ở 0,06 thì SNR bị vang của xô chặn trên, tự chỉnh mức sẽ sai).
     - `T.only_move = false`; `true` thì cũng bỏ bảng biên độ và phần tốc độ, để đo lại riêng phần này.
   - Mức phát thấp là có chủ ý (SNR khoảng 6 và 2 dB): ở bể, tín hiệu mạnh thì các bước cũ đã đúng 99 %, không thấy được khác biệt.
   - Trước mỗi lượt in hướng dẫn rồi chờ Enter. Lượt có tốc độ v: "đưa đầu thu ra xa rồi lại gần đầu phát, quãng <T.move_cm> cm, mỗi chiều <T.move_cm / v> nhịp của máy đếm nhịp 60/phút; đưa đều tay TRƯỚC khi bấm Enter, dừng khi script báo xong". Tên lượt có đuôi `_yen`, `_di5`, `_di10`, `_di20`, `_khuay`.
   - Đếm từ các dòng `X` có `ok = 1`: `how` 0–5 là "các bước cũ" (bằng app 4.3), mọi `how` là "có bám kênh". Bảng riêng: loại, A, A phát, cm/s, phát, PL đúng, RX2 các bước cũ, RX2 có bám kênh, SNR trung vị, độ lệch chuẩn của `cfo_hz` ở các khung đúng (kiểm tốc độ tay: 10 cm/s cho khoảng ±2,2 Hz), ms max, tràn. Không đặt tiêu chí đạt/không đạt.
   - `T.rec_move = true`: sau các lượt trên, ghi 2 file thô 32,8 s (lệnh `D` + XSCT, 64 gói, cách làm như `T.rec`), FEC ở `T.rec_move_amp = 0.2`: `'be'` ở 10 và 20 cm/s, `'xo'` ở 10 cm/s và khuấy nước. Cũng chờ Enter trước mỗi file. Giải thử bằng `rx2_offline` và in số khung, số đúng theo `how` ≤ 5 và mọi `how`. XSCT lỗi thì cảnh báo rồi chạy tiếp.
   - Chạy khô: không chờ Enter, không ghi file thô; lượt có chuyển động thêm ba tham số cuối `0.7 2 12` cho `app_sim -run`.
   - CSV kết quả thêm ba cột cuối `move_cms` (NaN nếu không phải phần này), `rx_old`, `rx_track` cho mọi lượt.
6. Sửa các chỗ ghi "4.3" cho đúng (`test_rx2.m`, `test_rx2_tools.m`, `test_app_sim.m`, `docs/TEST_RX2.md`). `TEST_RX2.md`: thêm phần di chuyển đầu thu, thời gian `test_rx2` khoảng 32 phút ở bể (22 phút phần cũ, 10 phút phần di chuyển và file thô), khoảng 8 phút với `T.place = 'xo'`; cột `ms max` có thể tới 100–200 ms ở mức yếu. Thêm vài dòng vào `sw/README_SW.md` và mục 14 của `docs/NHAT_KY_PHAT_TRIEN.md`.

## 3. Đạt khi

- `test_rx2_host`: 29/29 lần chạy trùng, khối nguyên văn. `test_app_sim`: **23/23** (app 4.3 trượt `track`: 5/36 khung).
- `test_soft_dec`, `test_rep2`, `test_soft_tools`, `test_rx2_tools` vẫn PASS.
- Dịch không cảnh báo mới; báo kích thước `.text`/`.bss` (bản thử: `.bss` thêm 0,4 MB) và `_STACK_SIZE` (bản thử dùng sâu nhất khoảng 3,8 KB).
- Chạy khô `test_rx2` (200 khung mỗi ô, cột PL như app 4.3), lệch không quá 6 điểm %:

| REP2, A | 0,036 | 0,029 | 0,025 | 0,0145 | 0,0125 | 0,011 | 0,01 |
|---|---|---|---|---|---|---|---|
| RX2 app 4.3 | 100 | 100 | 100 | 100 | 99 | 86 | 47 |
| RX2 app 4.4 | 100 | 100 | 100 | 100 | 100 | 95 | 70 |

| FEC, A | 0,05 | 0,04 | 0,034 | 0,029 | 0,02 | 0,018 | 0,016 |
|---|---|---|---|---|---|---|---|
| RX2 app 4.3 | 100 | 100 | 100 | 100 | 100 | 100 | 83 |
| RX2 app 4.4 | 100 | 100 | 100 | 100 | 100 | 100 | 93 |

  Phần tốc độ: RX2 100 % như cũ. Phần di chuyển (chạy khô, 100 khung mỗi lượt, các bước cũ / có bám kênh):

| `T.place` | Lượt | Các bước cũ | Có bám kênh |
|---|---|---|---|
| be | FEC 0,022 đứng yên | 100 | 100 |
| be | FEC 0,022 có chuyển động | 0 | ≥ 95 |
| be | REP2 0,014 có chuyển động | ≤ 5 | ≥ 90 |
| xo | FEC 0,07 đứng yên | 100 | 100 |
| xo | FEC 0,07 di chuyển; FEC 0,022 khuấy (cùng tham số `0.7 2 12`) | 0 | ≥ 95 |

Commit `app rev 4.4: RX2 channel tracking (moving transducer), test_rx2 moving part`, push `origin/soft`, dừng lại và báo cáo (md5 ELF, kết quả các bài thử, bảng chạy khô).

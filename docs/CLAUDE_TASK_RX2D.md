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
5. `matlab/test_rx2.m`, thêm phần **di chuyển đầu thu thật** sau phần tốc độ: FEC ở `T.move_fec = 0.1`, REP2 ở `T.move_rep2 = 0.05`, 100 khung mỗi lượt, chờ Enter trước mỗi lượt; đếm từ dòng `X` (`how` 0–5 là các bước cũ, từ 6 là nhờ bám kênh); CSV thêm `rx_old`, `rx_track`. *Đã làm ở commit app rev 4.4. Hai mức phát này quá cao cho bể, phần này được thay theo `docs/CLAUDE_TASK_RX2E.md`.*
6. Sửa các chỗ ghi "4.3" cho đúng (`test_rx2.m`, `test_rx2_tools.m`, `test_app_sim.m`, `docs/TEST_RX2.md`). `TEST_RX2.md`: thêm phần di chuyển đầu thu, thời gian `test_rx2` khoảng 25 phút, cột `ms max` có thể tới 100–200 ms ở mức yếu. Thêm vài dòng vào `sw/README_SW.md` và mục 14 của `docs/NHAT_KY_PHAT_TRIEN.md`.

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

  Phần tốc độ: RX2 100 % như cũ. Phần di chuyển (chạy khô): FEC A 0,1 các bước cũ 0/100, có bám kênh 100/100; REP2 A 0,05 các bước cũ đã đủ 100/100.

Commit `app rev 4.4: RX2 channel tracking (moving transducer), test_rx2 moving part`, push `origin/soft`, dừng lại và báo cáo (md5 ELF, kết quả các bài thử, bảng chạy khô).

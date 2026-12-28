# CLAUDE_TASK_RX2E – `test_rx2`: sửa phần di chuyển đầu thu

Repo `C:\Users\npcuo\Documents\ofdm33`, nhánh **`soft`**, trả lời bằng tiếng Việt. Một pha, không cần bo. Ràng buộc như `docs/CLAUDE_TASK_RX2.md` mục 2.

**App 4.4 giữ nguyên** (commit app rev 4.4, ELF md5 `8532ef49…`), không build lại. Chỉ sửa `matlab/test_rx2.m` và `docs/TEST_RX2.md`.

## 1. Vì sao

Mức phát của phần di chuyển trong RX2D (FEC `A` 0,1, REP2 `A` 0,05, tức SNR 19 và 13 dB) quá cao cho bể. Mô phỏng kênh bể: ở mức đó các bước cũ đã đúng khoảng 99 % khi đầu thu chuyển động, nên đo xong sẽ không thấy được tác dụng của bám kênh. Ở SNR 5,9 dB, 10 cm/s: các bước cũ 51 %, có bám kênh 89 %.

## 2. Việc trong `matlab/test_rx2.m`

1. Thay `T.move_fec`, `T.move_rep2` bằng hai danh sách lượt trong khối `T.*`, mỗi dòng {loại, `A` thang 22/12, tốc độ cm/s, kiểu}, kiểu là `'yen'`, `'di'` hoặc `'khuay'`; `{}` để bỏ:

```matlab
T.place     = 'be';              % 'be' | 'xo': chon T.move_be hay T.move_xo
T.only_move = false;             % true = bo bang bien do va phan toc do (van tu chinh muc)
T.move_be = {'fec', 0.022, 0, 'yen'; 'fec', 0.022, 5, 'di'; 'fec', 0.022, 10, 'di'; 'fec', 0.022, 20, 'di'; 'rep2', 0.014, 10, 'di'};
T.move_xo = {'fec', 0.07, 0, 'yen'; 'fec', 0.07, 10, 'di'; 'fec', 0.1, 0, 'khuay'};
T.move_frames = 100;
T.rec_move = true;  T.rec_move_amp = 0.2;      % ghi them 2 file tho khi dang di chuyen (FEC)
```

2. `T.place = 'xo'`: chỉ chạy phần di chuyển (như `T.only_move = true`), quãng tay 10 cm thay cho 20 cm, và `T.level_amp = 0.003`. Trong xô tín hiệu mạnh hơn bể khoảng 25 dB; đo mức ở 0,06 thì SNR bị vang của xô chặn trên và tự chỉnh mức sẽ sai. `att` khoảng −25 dB là đúng nên không in cảnh báo "mạnh hơn 22/12" cho `'xo'`.
3. Hướng dẫn trước mỗi lượt (vẫn chờ Enter, có 3 s im lặng trước khung đầu):
   - `'yen'`: giữ hai đầu dò đứng yên;
   - `'di'`: đưa đầu THU ra xa rồi lại gần đầu phát, quãng 20 cm (xô 10 cm), mỗi chiều `quãng / tốc độ` nhịp của máy đếm nhịp 60/phút; bấm Enter rồi đưa ngay, đều tay tới khi in XONG; không chạm thành;
   - `'khuay'`: khuấy nước đều bằng que, không chạm đầu dò.
   Tên lượt có đuôi `_yen`, `_di5`, `_di10`, `_di20`, `_khuay`.
4. Bảng di chuyển thêm hai cột: `cm/s` (hoặc `yen`, `khuay`) và `CFO sd` = độ lệch chuẩn của `cfo_hz` ở các khung RX2 đúng. Cột này để kiểm tốc độ tay: 5, 10, 20 cm/s cho khoảng 1,1, 2,2, 4,5 Hz. CSV thêm hai cột cuối `move_cms` (NaN nếu không phải phần này) và `cfo_sd`. Vẫn không có tiêu chí đạt/không đạt.
5. `T.rec_move = true`: sau các lượt trên, ghi 2 file thô 32,8 s (lệnh `D` + XSCT, 64 gói, dùng chung đoạn code của `T.rec`), FEC ở `T.rec_move_amp`: bể ở 10 và 20 cm/s, xô ở 10 cm/s và khuấy. Cũng hướng dẫn và chờ Enter trước mỗi file; tên file có `tho_di10`, `tho_di20`, `tho_khuay`. Giải thử bằng `rx2_offline`, in số khung, số đúng ở `how` ≤ 5 và số đúng mọi `how`. XSCT lỗi thì cảnh báo rồi chạy tiếp. `T.rec` (3 file cũ) giữ nguyên.
6. Không có bảng biên độ và phần tốc độ thì phần đánh giá in "khong danh gia (chi do phan di chuyen)", nhưng vẫn cảnh báo `tran`, `I2Smat` và `ms max` của các lượt di chuyển.
7. Chạy khô: không chờ Enter, không ghi file thô; lượt `'di'` và `'khuay'` thêm `0.7 2 12` cho `app_sim -run` như hiện nay; `'xo'` tự đặt `T.dry_att_db = -25`.

`docs/TEST_RX2.md`: viết lại mục "Di chuyển đầu thu thật" theo các điểm trên, thêm bảng dự kiến dưới đây; thời gian `test_rx2` khoảng 32 phút ở bể, khoảng 8 phút với `'xo'`.

| Lượt | Các bước cũ (%) | Có bám kênh (%) |
|---|---|---|
| Bể, FEC 0,022, đứng yên | 88–100 | 90–100 |
| Bể, FEC 0,022, 5 / 10 / 20 cm/s | 64 / 51 / 45 | 90 / 89 / 86 |
| Bể, REP2 0,014, 10 cm/s | 64 | 91 |
| Xô, FEC 0,07, đứng yên | 100 | 100 |
| Xô, FEC 0,07, 10 cm/s | 0–50 | 92–99 |
| Xô, FEC 0,1, khuấy (bọt khí làm yếu tới 14 dB) | 10–100 | 70–100 |

## 3. Đạt khi

- `test_rx2_tools` vẫn PASS.
- Chạy khô với `'be'`: bảng biên độ và phần tốc độ như lần chạy khô của RX2D. Phần di chuyển:

| `T.place` | Lượt | Các bước cũ | Có bám kênh |
|---|---|---|---|
| be | FEC 0,022 đứng yên | 100 | 100 |
| be | FEC 0,022 có chuyển động (3 lượt) | 0 | ≥ 95 |
| be | REP2 0,014 có chuyển động | ≤ 5 | ≥ 90 |
| xo | FEC 0,07 đứng yên | 100 | 100 |
| xo | FEC 0,07 di chuyển; FEC 0,1 khuấy | 0 | ≥ 95 |

- Chạy khô với `T.only_move = true` và với `'xo'` không lỗi, `att` của `'xo'` khoảng −25 dB.

Commit `test_rx2: moving part at tank levels, bucket preset, raw files while moving`, push `origin/soft`, dừng lại và báo cáo (bảng chạy khô của `'be'` và `'xo'`).

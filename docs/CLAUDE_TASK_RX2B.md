# CLAUDE_TASK_RX2B – RX2 chịu chuyển động tới ±2,2 m/s (app rev 4.2)

Repo `C:\Users\npcuo\Documents\ofdm33`, nhánh **`soft`**, trả lời bằng tiếng Việt. Một pha, không cần bo. Ràng buộc như `docs/CLAUDE_TASK_RX2.md` mục 2, trừ mục 2.5 dưới đây được sửa một file trong `ai/`.

## 1. Vì sao

RX2 của app 4.1 chỉ dò lệch tần trong ±12 Hz. Chuyển động 1 m/s gây lệch 22 Hz, nên từ khoảng 1,5 m/s (cỡ tốc độ AUV) RX2 không thấy khung nào, còn PL vẫn thu được khi tín hiệu đủ mạnh.

Khối mới dò ±48 Hz: bộ lọc phối hợp chia 8 đoạn 40 mẫu, 25 mức lệch tần, và bỏ qua phần dò lệch tần khi chắc chắn dưới ngưỡng. Không đổi gì khác.

Số khung RX2 giải đúng (%), cả app trên bo giả lập, 300 khung mỗi ô:

| | 0 m/s | 1 m/s | 2 m/s | −2 m/s |
|---|---|---|---|---|
| REP2, A 0,0125: app 4.1 / khối mới | 99 / 99 | 89 / 100 | 0 / 100 | 0 / 99 |
| FEC, A 0,022: app 4.1 / khối mới | 100 / 100 | 98 / 100 | 0 / 100 | 0 / 100 |

Đã kiểm: trùng 241/241 dòng `expected.txt` (x86 và aarch64); không khung nhầm nào trong 600 s nhiễu Gauss, 480 s nhiễu có tone (0 đến +20 dB) và 360 s xung chu kỳ 8 ms.

## 2. Việc

1. Chép đè `docs/rx2/v2/rx2_block.c` lên `docs/rx2/rx2_block.c`; đưa nguyên văn vào `sw/ofdm33_app.c`. `expected.txt` giữ nguyên.
2. Chép đè `docs/rx2/v2/app_sim.c` và `app_sim_tests.h` lên `sw/tools/app_sim/` (thêm hai bài `fast`, `away` và tham số tốc độ cho `-run`). Xong thì xóa thư mục `docs/rx2/v2/`.
3. App: banner `app rev 4.2`, changelog, chú thích. Không sửa gì khác trong app. Build vào `C:\vitis_ws5`, chép ELF ra `build_soft/ofdm33_app_rev42.elf`, giữ rev40 và rev41.
4. `matlab/test_rx2.m`: thêm phần đo tốc độ, chạy sau bảng biên độ.
   - `T.speeds = [1 2 -2]` (m/s; `[]` = bỏ), `T.speed_rep2 = 0.0125`, `T.speed_fec = 0.022`. Mỗi cặp một lượt `g`.
   - Hai đầu dò vẫn đứng yên; chuyển động được giả lập bằng cách co giãn tín hiệu phát: `y = resample(y, 1500, 1500 + v)`.
   - Chu kỳ khung khi đếm ô nhịp là `PER · 1500 / (1500 + v)`.
   - Chạy khô: `app_sim -run <phím> test <loại> <A> <n> <gap_ms> <seed> <v>`.
   - Đạt khi RX2 đúng ≥ 95 % ở mọi tốc độ. PL ở hai biên độ này gần như bằng 0 là bình thường.
5. Hai việc nhỏ còn lại của pha C: `ai/link_quality/build_dataset.py` bỏ qua file `*_x.csv`; nút "Preset bể" của GUI đặt gain 7, rmin 10500 khi bo chạy app từ 4.1 trở lên, bản cũ giữ như trước.
6. Sửa `docs/TEST_RX2.md` theo app 4.2 và phần đo tốc độ; thêm vài dòng vào `sw/README_SW.md`, `docs/NHAT_KY_PHAT_TRIEN.md`.

## 3. Đạt khi

- `test_rx2_host`: 29/29, khối nguyên văn; `test_app_sim`: **21/21** (app 4.1 chỉ đạt 19/21, trượt `fast` và `away`).
- `test_soft_dec`, `test_rep2`, `test_soft_tools`, `test_rx2_tools` vẫn PASS.
- Chạy khô `test_rx2`: bảng biên độ như trước, phần tốc độ gần bảng ở mục 1.

Commit `app rev 4.2: RX2 CFO range +-48 Hz (motion up to 2.2 m/s), speed test`, push `origin/soft`, dừng lại và báo cáo.

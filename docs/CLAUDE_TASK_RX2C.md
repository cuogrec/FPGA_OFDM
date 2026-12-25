# CLAUDE_TASK_RX2C – RX2 chịu nhiễu 30 kHz (app rev 4.3), test_rx2 tự chỉnh mức

Repo `C:\Users\npcuo\Documents\ofdm33`, nhánh **`soft`**, trả lời bằng tiếng Việt. Một pha, không cần bo. Ràng buộc như `docs/CLAUDE_TASK_RX2.md` mục 2.

## 1. Vì sao

Buổi đo 24/12 (`docs/MEAS_20261224_RX2.md`): app 4.2 chạy tốt trên bo, nhưng

- có tone nhiễu 30,000 kHz lúc bật lúc tắt. Khi tone mạnh, RX2 mất mọi khung yếu, vì bộ lọc phối hợp chia cho năng lượng của cả băng 8 kHz;
- tín hiệu yếu hơn 22/12 khoảng 7 dB, nên dải biên độ cố định của `test_rx2` thành quá thấp, PL 0 % ở mọi mức;
- `run_tx` chỉ phát một ngõ ra, yếu hơn các script đo khoảng 6 dB ở cùng `A`.

Khối RX2 bản 3 lọc thông thấp mẫu vào (25 hệ số, giữ 31–35 kHz) trước khi tìm khung, ngưỡng 0,09 → 0,11. Không đổi gì khác.

Đã kiểm: 212/212 khung ghi thật giữ nguyên kết quả (x86 và aarch64 trùng nhau); 0 khung nhầm trong 1800 s nhiễu Gauss; file thô 24/12 cộng tone 5–100 LSB vẫn thấy đủ 63/63 khung (bản 2: 0–32); bo giả lập 22/22.

## 2. Việc

1. Chép đè `docs/rx2/v3/rx2_block.c`, `expected.txt`, `SIM_RX2.md` lên `docs/rx2/`; `docs/rx2/v3/app_sim.c`, `app_sim_tests.h` lên `sw/tools/app_sim/` (thêm bài `tone30` và tham số tone cuối cùng của `-run`). Xong thì xóa thư mục `docs/rx2/v3/`.
2. `sw/ofdm33_app.c`: đưa khối RX2 nguyên văn vào, banner `app rev 4.3`, changelog. Không sửa gì khác trong app. Build vào `C:\vitis_ws5`, chép ELF ra `build_soft/ofdm33_app_rev43.elf`, giữ các bản cũ.
3. `matlab/test_rx2.m`, tự chỉnh mức:
   - Biên độ trong khối `T.*` là **biên độ theo thang 22/12**: SNR = 7 + 20·log10(A/0,025) dB.
   - `T.auto_level = true`: trước bảng, chạy một lượt `g` REP2 30 khung ở `T.level_amp = 0.06`, tag `RX2_muc`. Lấy trung vị `snr_db` các dòng `X`, tính `att = 7 + 20*log10(A_phat/0.025) - snr`. Thấy ít hơn 20 khung thì thử lại một lần ở biên độ ×4, vẫn ít hơn 20 thì dừng với thông báo kiểm dây đầu dò thu và núm Focusrite.
   - Biên độ phát thật = A · 10^(att/20), tối đa 0,9; áp dụng cho cả bảng, phần tốc độ và file thô. In `att`, và cảnh báo khi |att| > 4 dB nhưng vẫn chạy tiếp.
   - Bảng, txt và csv: giữ cột `A` (thang 22/12), thêm cột biên độ phát thật và cột SNR đặt (dB). Tiêu chí và cách nội suy giữ nguyên, tính theo A thang 22/12.
   - Mặc định mới: `T.frames = 100`, `T.rep2_amps = [0.036 0.029 0.025 0.0145 0.0125 0.011 0.01]`, `T.fec_amps = [0.05 0.04 0.034 0.029 0.02 0.018 0.016]`, `T.speed_rep2 = 0.0145`, `T.speed_fec = 0.023`, `T.rec = false`.
   - Chạy khô: thêm `T.dry_att_db = 0` (chia A đưa vào `app_sim` cho 10^(x/20)) và `T.dry_tone = 0` (tham số tone).
4. `matlab/run_tx.m`: `S.out_ch = 0` (cả hai ngõ ra), ghi chú lý do; `S.amp` về 0.9, các giá trị khác như bản đã commit.
5. Sửa các chỗ ghi "4.2" cho đúng (`test_rx2.m`, `test_rx2_tools.m`, `test_app_sim.m`, `docs/TEST_RX2.md`), thêm vài dòng vào `sw/README_SW.md`, `docs/NHAT_KY_PHAT_TRIEN.md`. Trong `TEST_RX2.md`: bỏ hướng dẫn tự đổi dải biên độ, thời gian đo mới khoảng 22 phút.
6. Dữ liệu 24/12: chuyển `matlab/data/teraterm241226.log` vào `matlab/data/rx2_20261224/`, commit cả thư mục đó và `docs/MEAS_20261224_RX2.md` (commit riêng, trước phần code). Không commit `matlab/data/gui_20261223_153933/` (file rỗng).

## 3. Đạt khi

- `test_rx2_host` 29/29, khối nguyên văn; `test_app_sim` **22/22** (app 4.2 trượt `tone30`).
- `test_soft_dec`, `test_rep2`, `test_soft_tools`, `test_rx2_tools` vẫn PASS.
- Chạy khô `test_rx2` ba lần: mặc định; `T.dry_att_db = 7.5`; `T.dry_tone = 10`. Lần 1 và 2 phải cho cùng bảng (chênh không quá 6 điểm %, `att` đo được 0 ± 1 và 7,5 ± 1 dB). % khung đúng dự kiến (200 khung mỗi ô):

| REP2, A | 0,036 | 0,029 | 0,025 | 0,0145 | 0,0125 | 0,011 | 0,01 |
|---|---|---|---|---|---|---|---|
| PL, không tone / tone 10 | 100 / 91 | 100 / 83 | 97 / 47 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| RX2, cả hai | 100 | 100 | 100 | 100 | 99 | 84 | 41 |

| FEC, A | 0,05 | 0,04 | 0,034 | 0,029 | 0,02 | 0,018 | 0,016 |
|---|---|---|---|---|---|---|---|
| PL, không tone / tone 10 | 100 / 93 | 100 / 92 | 96 / 87 | 59 / 46 | 0 / 0 | 0 / 0 | 0 / 0 |
| RX2, cả hai | 100 | 100 | 100 | 100 | 100 | 100 | 86 |

Phần tốc độ: RX2 100 % ở cả ba tốc độ, hai loại.

Commit phần code `app rev 4.3: RX2 low-pass (30 kHz tone), test_rx2 auto level`, push `origin/soft`, dừng lại và báo cáo (md5 ELF, kết quả các bài thử, bảng chạy khô).

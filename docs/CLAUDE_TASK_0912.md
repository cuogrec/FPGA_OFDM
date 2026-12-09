# CLAUDE_TASK_0912 – Chốt dữ liệu 09/12, sửa GUI, chuẩn bị test_ho cho hồ lần 2

Repo: `C:\Users\npcuo\Documents\ofdm33`, nhánh `ben`. Trả lời bằng tiếng Việt.
Làm lần lượt 3 việc, **mỗi việc một commit riêng**, xong việc nào báo việc đó (diff tóm tắt + kết quả tự kiểm).
Không đụng RTL/bitstream, không đổi giao thức UART của app rev 3.9.

## Ràng buộc chung
- KHÔNG commit `S.text` có tên/MSSV của người dùng (nếu `run_tx.m` hay file nào đang chứa chuỗi cá nhân thì giữ nguyên trong working tree, chỉ stage phần cần thiết bằng `git add -p` hoặc thay bằng chuỗi mặc định trung tính trong commit).
- KHÔNG đưa email hay thông tin cá nhân vào code, log, commit message.
- Không `git push`, không merge sang `ho-tools`/`main` (người dùng sẽ quyết sau).
- Trước khi commit chạy `git status` và liệt kê file sẽ commit.

---

## Việc 1 – Commit giai đoạn 2 (REP2, rev 3.9) + dữ liệu đo 09/12

1. Kiểm `git status` trên `ben`. Những thay đổi giai đoạn 2 chưa commit (REP2 trong `sw/ofdm33_app.c` rev 3.9, `matlab/run_tx.m` với `S.fec = 'rep2'` / `S.rep2_clip_db`, bộ xen kẽ spread, ben_sim, tài liệu liên quan) → commit:
   `ben: stage 2 – REP2 x2 frequency repetition + erasure Viterbi (app rev 3.9)`
2. Commit riêng dữ liệu đo: `matlab/data/gui_20261209_163859/` (uart.log và các file GUI lưu kèm). Nếu có file > 20 MB thì KHÔNG commit, báo lại tên/kích thước.
   Nếu `matlab/data/runs.csv` thay đổi do GUI ghi thêm thì commit cùng.
3. Thêm file `docs/MEAS_20261209_REP2.md` tóm tắt kết quả (bảng dưới, copy nguyên), commit cùng dữ liệu:
   `data: 2026-12-09 tank REP2 vs FEC amplitude sweep`

Bảng kết quả (bể, không ampli, Focusrite max volume, cả hai cắt đỉnh 7 dB, gain_shift 4, thr 180, nb on, 150 khung/lượt):

| A | rmin | REP2 đúng | REP2 BER kênh | FEC đúng | FEC BER kênh |
|---|---|---|---|---|---|
| 0,9 | 10000 | 150/150 | 3,2e-4 | – | – |
| 0,7 | 2000 | 150/150 | 7,6e-4 | – | – |
| 0,45 | 2000 | 150/150 | 1,9e-2 | 146/150 | 1,4e-2 |
| 0,3 | 1200 | 148/150 | 9,3e-2 | 12/150 | 8,6e-2 |
| 0,2 | 800 | 23/150 | 2,06e-1 | – | – |

Ghi chú cho file md:
- A = 0,2 vẫn phát hiện 150/150 khung → giới hạn là giải mã. Khung REP2 đúng có 197–321 cặp bị xóa / 896, khung hỏng 245–493.
- rmin gating: A = 0,7 ở rmin 10000 chỉ 9/150; A = 0,3 ở rmin 2000 chỉ 1 khung.
- `g` im lặng ở rmin 800: 0 dòng `F` → không bắt nhầm.
- Có ampli + A 0,7–0,9 + cắt đỉnh: méo, BER kênh 21 % → có ampli chỉ dùng A ≤ 0,3, không cắt.

---

## Việc 2 – Sửa `matlab/ofdm33_gui.m`

Ba lỗi đã thấy khi chạy với board rev 3.9:

1. **Nhãn rev sai.** GUI suy rev từ chuỗi help/status của board; board rev 3.9 vẫn hiện "rev 3.8".
   - Thêm luật: nếu help/menu có `REP2` (hoặc dòng `s` có `fec 2`, hoặc dòng tiêu đề có `FEC REP2`) → rev 3.9.
   - Ưu tiên đọc số rev trực tiếp nếu firmware có in (tìm chuỗi `rev x.y` trong banner); chỉ dùng suy luận khi không có.
2. **Preset bể đổi loại khung.** Bấm Preset bể đang ép FEC = 1 (FEC thường) → mất REP2.
   - Preset KHÔNG được thay đổi loại khung (dropdown off/FEC/REP2 giữ nguyên lựa chọn hiện tại).
   - Nếu cần thì tách ra: preset chỉ đặt gain/rmin/agc/nb/thr; loại khung do dropdown quyết định.
3. **rmin của preset.** Preset bể đặt rmin 50000 → chặn hết khung khi không ampli.
   - Preset bể: `rmin = 1000` (đo 09/12: 800 an toàn khi im lặng, 1200–2000 dùng tốt).
   - Nếu có Preset hồ: `rmin` để chế độ auto (dùng lệnh `n` rồi tính √(R_noise·R_signal) nếu GUI đã có logic này) hoặc 1000 nếu chưa có; ghi chú trong tooltip: "Luôn kiểm `g` im lặng tại chỗ".
4. Nhắc trong GUI (tooltip/label cạnh ô rmin): "Sau mỗi lần +/- (gain ×4/÷4) phải đặt lại rmin".

Tự kiểm (không cần board): chạy hàm parse rev trên các chuỗi mẫu lấy từ `matlab/data/gui_20261209_163859/uart.log` (dòng help/status rev 3.9) và từ một log cũ rev 3.8 → in ra rev đúng. Kiểm logic preset bằng cách gọi callback với dropdown đang ở REP2 → sau preset vẫn REP2, rmin = 1000.

Commit: `gui: rev 3.9 detection, presets keep frame type, tank rmin 1000`

---

## Việc 3 – `test_ho` cho chuyến hồ lần 2

File: `matlab/test_ho.m` (và các hàm phụ `lake_*` nếu cần). Đọc kịch bản hiện tại trước, giữ nguyên cấu trúc H1/H2/H3 và định dạng lưu `ho_<date>/`.

1. **`T.h3_modes = {'rep2','fec'}`** (mặc định). H3 chạy lần lượt từng chế độ ở mỗi điểm đo:
   - TX: `S.fec = 'rep2'` + `S.rep2_clip_db = 7`; `S.fec = true` + `S.papr_clip_db = 7`.
   - RX: gửi `e` cho tới khi `s` báo `fec 2` (REP2) hoặc `fec 1` (FEC) – đọc lại `s` để xác nhận, không đếm số lần nhấn mù.
   - Lưu kết quả tách theo mode (tên file/trường có hậu tố `_rep2`, `_fec`), tóm tắt có cột `mode`.
2. **`T.rmin = 'auto'`** (mặc định), vẫn cho phép số cố định:
   - Bước kiểm im lặng tại chỗ (bắt buộc khi auto, mỗi điểm đo hoặc khi đổi gain): đặt rmin ứng viên (bắt đầu 800), chạy `g` im lặng `T.silent_s` giây (mặc định 30 s), đếm dòng `F`.
     - 0 dòng → dùng rmin đó.
     - Có dòng → tăng rmin ×1,5 và lặp (tối đa 4 lần), báo cảnh báo nếu vẫn bắt nhầm.
   - Ghi rmin đã chọn + số dòng `F` khi im lặng vào metadata.
   - Nếu dùng `n` để đo nhiễu thì nhớ `n` tự đặt rmin → phải đặt lại rmin sau đó.
   - Mọi lệnh `+`/`-` trong kịch bản phải kèm đặt lại rmin ngay sau.
3. **Metadata mỗi điểm đo**: khoảng cách (m), độ sâu TX/RX (m), nhiệt độ nước (°C, nhập tay, cho phép để trống), A phát, có/không ampli, gain_shift, rmin, mode. Hỏi nhập qua `input()` đầu mỗi điểm, có giá trị mặc định = điểm trước.
4. Mặc định phát cho hồ không ampli: `S.amp = 0,9` (có cắt đỉnh 7 dB). Nếu `T.amp_used = true` thì `S.amp = 0,3` và tắt cắt đỉnh (`S.papr_clip_db = []`, `S.rep2_clip_db = []`).
5. Tóm tắt cuối (`lake_summary.csv` + in màn hình): mỗi điểm × mode: phát hiện/150, đúng/150, BER kênh, erased trung bình (REP2), rmin, khoảng cách.

Tự kiểm: chạy chế độ khô (`T.dry_run = true` nếu đã có, nếu chưa thì thêm) không cần board/âm thanh – in ra trình tự lệnh UART và tham số TX cho 2 điểm × 2 mode, kiểm trình tự `e`/`s`, rmin, `g` im lặng đúng như trên.

Commit: `test_ho: H3 rep2+fec modes, auto rmin with silent check, lake metadata`

---

## Báo cáo cuối
- Danh sách 3–4 commit (hash + message), file thay đổi.
- Những gì chưa làm được / cần người dùng quyết.
- Nhắc người dùng: chưa push, chưa merge.

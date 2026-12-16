# TEST_REV4 – Buổi đo lại ở bể với bitstream rev 4 (nb_off + ltf_rep)

Mục đích: (1) xác nhận bản mới không làm hỏng gì; (2) đo lại bảng nhiễu băng hẹp cho đúng; (3) xác nhận lặp LTF chạy trên board. Thời gian dự kiến 2,5–3 giờ.

Bố trí như 09/12: bể, đầu dò cách 80 cm, **không ampli**, Focusrite **max volume**, 96 kHz. Board: gain 4 (`+` hai lần từ mặc định 2), **AGC tắt** (`a`), `nb` theo từng bước, `thr` 180.
Nhớ: sau mỗi `+`/`-` phải đặt lại `rmin`. Ghi bằng GUI (mỗi bước một phiên) hoặc Tera Term log.

## 0. Nạp và kiểm tra (10 phút)
1. Nạp `.bit` rev 4 + `.elf` theo `docs/build_rev4/HUONG_DAN_VITIS.md` (SW6 all ON).
2. Tera Term: `h` → thấy `app rev 3.9`; `s` → ghi lại toàn bộ dòng trạng thái.
3. Đặt `a` (AGC tắt), `+` `+` (gain 4), `r` 1200.

## 1. Kiểm tra im lặng (5 phút)
Không phát, `g` 60 s ở `rmin` 1200, nb bật. **Đạt:** 0 dòng `F`.

## 2. Hồi quy (20 phút) – so với 09/12
| Lượt | TX (`run_tx`) | Board | Kỳ vọng (09/12) |
|---|---|---|---|
| 2a | REP2, `S.amp = 0.3`, clip 7 dB, 150 khung | `e` tới `fec 2`, `rmin` 1200 | ≈ 148/150 |
| 2b | FEC, `S.amp = 0.45`, clip 7 dB, 150 khung | `e` tới `fec 1`, `rmin` 2000 | ≈ 146/150 |
**Đạt:** chênh lệch không quá vài khung. Nếu tệ hơn rõ rệt → dừng, quay về bản cũ, báo lại.

## 3. Lặp LTF (30 phút) – `test_ltf.m`
| Lượt | TX `S.ltf_rep` | Board `ltf` | Kỳ vọng |
|---|---|---|---|
| 3a | 0 | 0 | 60/60 |
| 3b | 4 | 4 | ≈ 60/60 (nếu hỏng hết → PL chưa có ltf_rep) |
| 3c | 8 | 8 | ≈ 60/60 |
| 3d | 4 | **0** (cố ý lệch) | hỏng gần hết: chứng minh PL thật sự dùng ltf_rep |
FEC thường, `S.amp = 0.3`, `rmin` 1200. Tùy chọn nếu còn thời gian: lặp 3a/3b khi di chuyển đầu thu ~10 cm/s.

## 4. Nhiễu băng hẹp (60 phút) – `test_nb.m`
Cố định **AGC tắt, gain 4, cùng một `rmin`** cho cả hai cột (để chỉ PL khác nhau). Tone 32 kHz cộng vào tín hiệu phát, mức theo công suất hiệu dụng OFDM; FEC thường, 60 khung mỗi ô.

| Điều kiện | nb bật (`nb_off` = 0) | nb tắt (`nb_off` = 1) |
|---|---|---|
| Không tone | | |
| Tone 0 dB | | |
| Tone +6 dB | | |
| Tone +10 dB | | |
| Chỉ tone +6 dB, 30 s (số lần phát hiện nhầm) | | |
| Im lặng 30 s | | |

`rmin`: chọn một giá trị đặt bằng quy tắc √(R_noise·R_signal) khi **chưa có tone**, ghi lại và giữ nguyên cho toàn bộ bảng.

## 5. (Tùy chọn, 20 phút) Ngưỡng `thr` 150
- Im lặng 60 s với `t` 150, `rmin` 800 → 0 dòng `F`?
- REP2 `S.amp = 0.2`, `rmin` 800: một lượt `thr` 180, một lượt `thr` 150 (150 khung mỗi lượt).

## Sau buổi đo
Nhắn tên các thư mục phiên (`gui_...` hoặc `rev4_...`) để Claude đọc log, cập nhật quyển (bảng nhiễu băng hẹp, tài nguyên/thời gian, câu về lặp LTF trên board), rồi gắn tag `datn-2026-12`.

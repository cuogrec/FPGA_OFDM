# Nhiệm vụ cho Claude Code: giao diện MATLAB `ofdm33_gui.m`

Mục tiêu: một cửa sổ MATLAB thay cho Tera Term khi đo, vừa điều khiển board vừa hiện kết quả trực quan, lưu log tự động. Dùng ở bể và ngoài hồ.

## Ràng buộc

- Viết bằng `uifigure` **dạng code** (`matlab/ofdm33_gui.m` + các hàm phụ), **không** dùng file App Designer `.mlapp` (nhị phân, khó xem diff). MATLAB R2024b, không cần toolbox ngoài Audio Toolbox (chỉ cho phần phát).
- **Không chặn giao diện:** đọc UART bằng `serialport` + `configureCallback(..., "terminator", ...)` hoặc `timer` 50–100 ms; không có vòng `while` chờ trong callback.
- **Tái dùng code sẵn có**, không viết lại: cách gửi lệnh và đọc phản hồi của `rx_log.m` (kể cả lệnh cần nhập số như `r`, `t`, `f`, `d`: gửi phím, chờ dấu nhắc, gửi số + CR), cách đọc dòng `s` của `board_status.m`, phân loại khung của `classify_frames.m`, đọc dòng `M,...` của `read_tone_log.m`, đọc dump của `read_dump_samples.m`, phân tích của `lake_channel.m` / `ofdm_channel_report.m`. Nếu cần, tách hàm phân tích dòng ra file dùng chung để `rx_log` và GUI cùng gọi, nhưng `rx_log` và các script cũ phải chạy như trước.
- Đọc định dạng dòng in trong lệnh `g` (chế độ gọn và chế độ `v`), `s`, `n`, `l`, `m`, `d`, `D` trực tiếp từ `sw/ofdm33_app.c` rev 3.8; không đoán.
- Không sửa app trên board, không sửa RTL. Không commit.

## Bố cục

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ [COM ▼] [Kết nối]  ● đã kết nối   rev 3.8 │ gain 4 │ rmin 50000 │ thr 180 │    │
│ AGC tắt │ FEC bật │ test bật │ nb bật │ ltf 0 │ kênh L │       [Preset bể]     │
├───────────────┬──────────────────────────────────────────────────────────────┤
│ ĐIỀU KHIỂN    │  [Tab: Khung]  [Tab: Tone]  [Tab: Dump/Kênh]  [Tab: Phát]    │
│ [s] [n] [l]   │                                                              │
│ [▶ g] [■ dừng]│   Ô số lớn: Khung đúng 148/150 (98,7 %) │ Mất 2 │ Bắt nhầm 0 │
│ gain [-] 4 [+]│             BER kênh 0,3 % │ Bit sửa TB 4,8 │ CFO 0,23 Hz     │
│ rmin [50000]  │   ┌ CFO theo khung ──────┐ ┌ Bit sửa theo khung ──────┐      │
│        [Đặt]  │   └──────────────────────┘ └──────────────────────────┘      │
│ thr  [180]    │   ┌ Dải trạng thái khung (xanh OK / đỏ CRC sai / xám mất) ┐  │
│ AGC [x] FEC[x]│   └───────────────────────────────────────────────────────┘  │
│ test[x] nb [x]│   Bảng 20 khung gần nhất: giờ │ seq │ CRC │ CFO │ bit sửa │    │
│ ltf [0▼]      │                              │ mức │ văn bản (nếu có)         │
│ kênh [L▼]     │                                                              │
│ dump [16] gói │                                                              │
│ [d UART][D XSCT]                                                             │
│ tag [______]  │                                                              │
├───────────────┴──────────────────────────────────────────────────────────────┤
│ Cửa sổ UART (cuộn, toàn bộ dòng thô)                       [ô gõ lệnh] [Gửi] │
└──────────────────────────────────────────────────────────────────────────────┘
```

### Thanh trạng thái (trên cùng)

- Chọn cổng từ `serialportlist`, nút Kết nối/Ngắt. Khi kết nối: gửi `s`, hiện các trường dưới dạng nhãn có màu (ví dụ AGC bật hiện màu cam để nhắc).
- Nếu cổng bận: báo rõ "Đóng Tera Term rồi thử lại".
- **[Preset bể]:** một nút đưa board về cấu hình chuẩn: `gain` 4, `rmin` 50000, AGC tắt, FEC bật, test bật, `ltf` 0, kênh L (dùng logic của `set_fixed_level` / `board_ensure`), rồi gửi `s` để xác nhận. Giá trị preset đọc từ một struct ở đầu file để dễ sửa.
- Sau mỗi lệnh đổi cấu hình, tự gửi `s` và cập nhật nhãn.

### Cột điều khiển (trái)

- Nút cho các lệnh `s`, `n`, `l`, `g`/dừng, `+`, `-`; ô nhập và nút Đặt cho `rmin`, `thr`; hộp chọn cho AGC (`a`), FEC (`e`), test (`k`), nb (`p`), `ltf` (`f`), kênh (`c`), verbose (`v`). Hộp chọn phản ánh trạng thái thật đọc từ `s`, không phải trạng thái giả định.
- Lưu ý `n` tự đổi `rmin`: sau `n`, hiện hộp hỏi "Đặt lại rmin = <giá trị preset>?".
- Ô `tag` để đặt tên phiên đo (dùng trong tên file log).
- Khi đang chạy `g`, khóa các nút sẽ làm hỏng phiên chạy (trừ nút dừng).

### Tab Khung (khi chạy `g`)

- Ô số lớn: khung đúng / tổng (%), mất, bắt nhầm, BER kênh (khi bật test), bit sửa trung bình và lớn nhất, CFO trung bình và độ lệch chuẩn, mức đỉnh ADC.
- Đồ thị cập nhật mỗi khung: CFO theo khung; bit sửa theo khung; dải màu trạng thái khung theo thời gian (đúng / CRC sai / mất, dựa vào chu kỳ khung như `classify_frames`).
- Bảng 20 khung gần nhất; ở chế độ `v` có thêm văn bản giải được.
- Khi dừng `g`: hiện các bộ đếm app in ra (khung phát hiện, demap, mẫu I2S rơi); nếu I2S rơi > 0 thì tô đỏ.

### Tab Tone (lệnh `m`)

- Nút bắt đầu/dừng theo dõi tone. Đồ thị theo thời gian: mức dBFS, độ lệch tần (Hz), `coh`. Ô số: mức hiện tại, trung bình, độ lệch chuẩn của CFO.
- Cảnh báo bão hòa khi đỉnh > −6 dBFS; gợi ý tăng `gain` khi mức rất thấp.

### Tab Dump / Kênh

- Nút `d` (UART, có thanh tiến trình theo số byte nhận) và `D` + XSCT (dùng `xsct_get_raw`).
- Sau khi có file: tự chạy `lake_channel` (nếu có chirp) và/hoặc `ofdm_channel_report`, rồi vẽ ngay trong tab: |bb| theo thời gian, phổ, |H| theo tần số, PDP (dB) kèm đường CP 4 ms, chòm sao, SNR theo sóng mang. Ô số: SNR, τ_rms, excess20, CFO, số khung CRC đúng.
- Danh sách các dump của phiên, bấm vào để xem lại.

### Tab Phát (chỉ khi phát cùng máy)

- Chọn chế độ: tone (tần số, biên độ, `OutMode` same/left/right/bridge như `TONE_TX_MATLAB_12k.m`), probe (`play_probe_loop`), khung thử / văn bản (như `run_tx`). Nút Phát / Dừng, không chặn giao diện.
- Hiện thiết bị âm thanh đang dùng và driver (ASIO / DirectSound).

### Cửa sổ UART (dưới)

- Hiện mọi dòng thô (giới hạn khoảng 2000 dòng gần nhất để không chậm), ô gõ lệnh tự do để gửi phím bất kỳ.

## Lưu dữ liệu

- Mỗi phiên tạo thư mục `matlab/data/gui_<yyyymmdd_HHMMSS>_<tag>/`: `uart.log` (toàn bộ dòng thô), `frames.csv` (mỗi khung một dòng), `tone.csv`, các file dump và hình phân tích.
- Thêm một dòng vào `matlab/data/runs.csv` cho mỗi lần chạy `g`, `d`, `m`, cùng định dạng `rx_log` đang ghi.
- Đóng cửa sổ: dừng `g` nếu đang chạy, giải phóng cổng COM và thiết bị âm thanh.

## Kiểm thử không cần board

- **Chế độ phát lại:** `ofdm33_gui('replay', 'file.log')` đọc một log Tera Term hoặc `uart.log` cũ và đẩy từng dòng vào bộ phân tích với tốc độ thật hoặc nhanh hơn; giao diện phải hiện y như khi có board. Dùng log thật có sẵn trong `matlab/data` (lần chạy `g`, `m`, `d` ở bể) để kiểm tra.
- Dùng lại board giả đã viết cho `test_ho` (nếu có) để thử các lệnh có dấu nhắc nhập số.

## Báo cáo

Danh sách file thêm/sửa; ảnh chụp giao diện ở chế độ phát lại (lưu PNG bằng `exportapp`); những định dạng dòng đã đọc từ app; các giới hạn còn lại.

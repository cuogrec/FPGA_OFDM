# Hướng 1: dự đoán chất lượng liên kết từ các lần chạy `g`

Thử nghiệm AI đầu tiên của dự án: **dự đoán khung kế tiếp có lỗi hay không**, chỉ dựa vào những gì bộ thu đã thấy ở các khung trước. Nếu dự đoán được, bên phát có thể đổi cấu hình (bật FEC, tăng biên độ, phát lại) trước khi khung hỏng.

Nhánh học thêm, không thuộc đồ án.

## Chạy lại

```powershell
cd C:\Users\npcuo\Documents\ofdm33\ai\link_quality
py -m pip install -r requirements.txt
py build_dataset.py      # matlab\data\*_g_*.csv + .log  ->  frames.csv
py train.py              # huấn luyện, đánh giá  ->  results\
```

## Dữ liệu

Lấy từ `matlab\data`: các lần chạy `g` đã ghi bằng `rx_log` (ngày 10/11 đến 30/11, gồm xô, vị trí mới và bể).

- 122 lần chạy có khung, **12 717 khe khung**: 12 592 khung nhận được, 125 khung bị mất. Khung mất được suy ra từ khoảng cách thời gian giữa hai khung liên tiếp (chu kỳ khoảng 510 ms).
- Đã đối chiếu: số khung OK và số khung CRC sai của từng lần chạy khớp đúng dòng `stopped:` trong log (122/122).
- Nhãn `fail = 1` nếu khung CRC sai hoặc bị mất. Tỉ lệ lỗi chung là 18 %: 11 % với FEC, 60 % không FEC.
- Chỉ **24 lần chạy "lẫn lộn"** (có cả khung tốt lẫn khung lỗi, 5 % < FER < 95 %), tổng 2 334 khe. Các lần chạy còn lại toàn tốt hoặc toàn hỏng.

**Đặc trưng tại khe k** (chỉ dùng các khe trước k): lỗi của 5 khe trước, BER kênh (`raw_err / 1792`) của 5 khe trước, khung mất, CFO và độ dao động CFO, trung bình trượt của lỗi và của BER kênh, cấu hình bộ thu (FEC, gain_shift, rmin, AGC). **Không** dùng biên độ phát, vì bên thu thật không biết giá trị này.

**Cách đánh giá:** chia train/test theo **lần chạy** (GroupKFold, 5 phần), không chia ngẫu nhiên theo khung. Các khung trong cùng một lần chạy rất giống nhau; chia theo khung thì mô hình "nhìn thấy" chính lần chạy đó lúc huấn luyện, và điểm sẽ cao giả tạo.

## Kết quả

Trên **lần chạy lẫn lộn**, là chỗ dự đoán thật sự có ý nghĩa (tỉ lệ lỗi 39 %):

| Phương pháp | Độ chính xác | Độ chính xác cân bằng | AUC | Brier (thấp = tốt) |
|---|---|---|---|---|
| Đoán theo tỉ lệ chung | 0,61 | 0,50 | 0,52 | 0,280 |
| Giống khung trước | 0,76 | 0,75 | 0,75 | 0,237 |
| **Trung bình trượt của lỗi (α = 0,3)** | 0,76 | 0,74 | **0,83** | **0,168** |
| Luật 1 biến: BER kênh khung trước | 0,66 | 0,58 | 0,71 | 0,237 |
| Hồi quy logistic, mọi đặc trưng | 0,76 | 0,74 | 0,82 | 0,177 |
| Gradient boosting, mọi đặc trưng | 0,74 | 0,72 | 0,81 | 0,182 |

Trên toàn bộ dữ liệu, mọi phương pháp (trừ đoán theo tỉ lệ chung) đều đạt khoảng 95 % độ chính xác. Con số này đẹp nhưng dễ gây hiểu nhầm: phần lớn các lần chạy toàn tốt hoặc toàn hỏng, nên chỉ cần đoán "giống khung trước" là đã gần như luôn đúng.

Hình: `results\roc_mixed.png`, `results\feature_importance.png`, `results\example_runs.png`.

## Kết luận

1. **Với dữ liệu hiện có, mô hình học máy không thắng được một baseline đơn giản.** Trung bình trượt của lỗi đạt AUC 0,83; hồi quy logistic dùng mọi đặc trưng đạt 0,82. Bootstrap theo lần chạy cho chênh lệch AUC −0,005, khoảng tin cậy 95 % là [−0,014; +0,006]: hai bên **không khác nhau**. Tầm quan trọng đặc trưng cũng cho thấy mô hình dựa gần như hoàn toàn vào trung bình trượt của lỗi.
2. **Lý do:** trong mỗi lần chạy, kênh gần như đứng yên (xô hoặc bể, biên độ cố định). Thông tin hữu ích nhất chỉ là "liên kết đang tốt hay xấu", và trung bình trượt đã nắm được điều đó. Các đặc trưng khác (BER kênh, CFO) không thêm được thông tin dự báo.
3. **Phát hiện phụ có giá trị: FEC hỏng rất đột ngột quanh BER kênh 5 %.** Xét khung có FEC, xác suất CRC sai theo BER kênh của chính khung đó (`results\fec_threshold.csv`):

   | BER kênh | ≤ 1 % | 1–2 % | 2–4 % | 4–6 % | 6–8 % | > 8 % |
   |---|---|---|---|---|---|---|
   | P(CRC sai) | 0,000 | 0,003 | 0,022 | 0,46 | 0,96 | 1,00 |

   Từ đây có thể định nghĩa một chỉ số **"biên an toàn"** đơn giản, `5 % − BER kênh`, hiển thị ngay trên Ofdm33Monitor (trường `viterbi_fixed` / 1792). Chỉ số này báo trước liên kết sắp hỏng, kể cả khi CRC vẫn đang đúng.
4. **Một quan sát đáng theo dõi:** lần chạy di chuyển đầu dò ngày 30/11 (`A6_dichuyen`) có khung lỗi lặp lại gần tuần hoàn, cứ 3–4 khung (khoảng 1,5–2 s) một lần, có thể theo nhịp tay lắc. Với kiểu kênh biến đổi có quy luật như vậy, mô hình có lịch sử dài hơn có thể thắng baseline. Nhưng hiện chỉ có một lần chạy như thế, chưa đủ để học.

## Để AI thật sự có ích ở hướng này

- **Dữ liệu kênh thay đổi:** đo ở hồ, đầu dò di chuyển, các lần chạy dài vài phút đến vài chục phút thay vì 50 giây. Ofdm33Monitor ghi được `frames.csv` liên tục qua Ethernet, rất hợp cho việc này.
- **Bài toán có ích hơn "khung kế tiếp":** ví dụ dự đoán FER của 10–20 khung tới để chọn tốc độ hoặc FEC, hoặc dùng BER kênh làm đặc trưng chính cho chế độ không FEC.
- **Luôn so với baseline.** Nếu mô hình không thắng trung bình trượt thì trên thực tế nên dùng trung bình trượt: đơn giản hơn, chạy được ngay trên A53.

## File

| File | Việc |
|---|---|
| `build_dataset.py` | đọc CSV và log của từng lần chạy `g`, dựng lưới khe khung, suy ra khung mất, ghi `frames.csv` |
| `train.py` | tạo đặc trưng, chia theo lần chạy, huấn luyện 6 phương pháp, ghi chỉ số và hình vào `results\` |
| `results\metrics.csv` | bảng chỉ số đầy đủ (cả toàn bộ dữ liệu và lần chạy lẫn lộn) |
| `results\fec_threshold.csv` | xác suất CRC sai theo BER kênh (FEC) |

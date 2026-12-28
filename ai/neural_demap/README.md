# Hướng 2: bộ giải ánh xạ mềm bằng AI (thí nghiệm trên mô phỏng)

Câu hỏi: thay bộ giải ánh xạ QPSK **cứng** hiện tại bằng một bộ xuất **LLR** (độ tin cậy của từng bit) rồi đưa vào Viterbi mềm thì lợi bao nhiêu dB? Và một mạng nơ-ron nhỏ có làm tốt hơn công thức cổ điển không?

Nhánh học thêm, không thuộc đồ án. Không sửa file nào trong `sim/mc`, chỉ import lại.

## Chạy lại

```powershell
cd C:\Users\npcuo\Documents\ofdm33\ai\neural_demap
py -m pip install -r requirements.txt
py gen_data.py --set train --n 4000          # khoảng 1 phút với 2 nhân
py gen_data.py --set test --per-point 300    # khoảng 4 phút
py train_eval.py                             # khoảng 1 phút -> results\
```

## Cách làm

**Dữ liệu (`gen_data.py`)** dùng bộ mô phỏng `sim/mc`: payload ngẫu nhiên → FEC → OFDM → kênh → ADC 24 bit → DDC / đồng bộ / FFT bằng `rtl_model` (DDC, đồng bộ, cân bằng, giải ánh xạ khớp từng bit với phần cứng). Mỗi khung lưu đầu ra FFT `Y` (LTF + 16 ký hiệu, 64 sóng mang), 1792 bit kênh đã phát, và bit cứng của chính bộ thu RTL.

- **Tập huấn luyện:** 4000 khung, SNR ngẫu nhiên 2–20 dB, 4 kịch bản kênh: `awgn`; `4tap` (40 ppm); `4tap_fade1` (tia phản xạ dao động 1 Hz); `4tap_1000ppm` (lệch đồng hồ hoặc Doppler khoảng 1,5 m/s).
- **Tập kiểm tra:** lưới SNR 4–20 dB × 5 kịch bản × 300 khung, seed khác hẳn tập huấn luyện. Thêm một kịch bản **chưa từng huấn luyện**: `unseen_fade2_1500ppm` (dao động 2 Hz, −1500 ppm).
- Khung không phát hiện được thì bỏ qua cho cả ba bộ thu, vì bài toán ở đây là giải ánh xạ, không phải đồng bộ.

**Ba bộ thu**, cùng đầu vào `Y`, cùng mã chập K = 7:

| Bộ thu | Mô tả |
|---|---|
| Hiện tại | bit cứng của mô hình RTL (`ofdm_qpsk_demap`: Z·conj(C), C nội suy từ pilot) + Viterbi cứng (= `sw`) |
| LLR cổ điển | **cùng phép tính đó nhưng giữ giá trị mềm**: LLR = Re/Im(Z·conj(C)/\|C\|) + Viterbi mềm. Đã kiểm tra: dấu của LLR cho đúng BER thô của RTL (0,0629 so với 0,0629) |
| MLP | mạng 2 lớp ẩn (64, 32) nhận 14 đặc trưng của từng phần tử tài nguyên (giá trị cân bằng, \|H\|², \|C\|, vị trí ký hiệu và sóng mang, EVM của khung, độ trôi pha pilot, các phần tử lân cận), xuất xác suất 2 bit → LLR → Viterbi mềm |

## Kết quả

SNR (trong băng 4 kHz, cùng định nghĩa với `sim/mc`) cần để đạt FER 10 % / 1 %; **thấp hơn là tốt hơn**:

| Kịch bản | Hiện tại | LLR cổ điển | MLP |
|---|---|---|---|
| awgn | 10,1 / 10,7 | 8,6 / 10,0 | 8,3 / 9,5 |
| 4tap | 12,2 / 12,8 | 9,6 / 10,6 | 9,5 / 10,5 |
| 4tap_fade1 | 13,8 / 18,8 | 10,8 / 12,4 | 10,7 / 12,4 |
| 4tap_1000ppm | 14,0 / 15,7 | 10,2 / 11,7 | 10,0 / 10,7 |
| **chưa thấy:** fade 2 Hz, −1500 ppm | không đạt / không đạt | 15,3 / 19,5 | 15,9 / không đạt |

"Không đạt" nghĩa là FER không xuống tới ngưỡng đó trong dải đến 20 dB. Hình: `results\fer_vs_snr.png`. Số liệu theo từng điểm: `results\fer_ber.csv`.

## Kết luận

1. **Phần lợi lớn nhất đến từ giải mã mềm, không cần AI.** Chỉ giữ giá trị mềm của chính phép tính FPGA đang làm, rồi dùng Viterbi mềm, đã lợi **1,5–3,8 dB** tại FER 10 %, và tới **6 dB** tại FER 1 % với kênh dao động. Đây là cải tiến rõ ràng nhất tìm được.
2. **MLP chỉ thêm rất ít trên các kênh đã thấy:** 0–0,4 dB tại FER 10 %, khoảng 1 dB tại FER 1 % với lệch đồng hồ lớn. Chạy lại với seed khác và mạng lớn hơn (128, 64), kết quả dao động khoảng ±0,3 dB, nên phần lợi nhỏ này nằm sát mức sai số.
3. **MLP kém hơn công thức cổ điển trên kênh chưa thấy** (dao động nhanh hơn, lệch đồng hồ lớn hơn). Mạng học thuộc các kênh huấn luyện chứ không tổng quát hóa được. Muốn MLP có ích thì phải huấn luyện trên kênh giống thật, tức là trên CIR đo ở hồ.
4. Bài học giống hướng 1: **luôn so với baseline cổ điển mạnh nhất.** Nếu chỉ so với hệ thống hiện tại (bit cứng), MLP trông như lợi 2–4 dB; thực ra gần hết phần lợi đó là của giải mã mềm.

**Giới hạn:** toàn bộ là mô phỏng. Mỗi điểm 300 khung, nên giá trị tại FER 1 % chỉ là ước lượng thô. Điểm vẽ ở 10⁻³ trên hình là điểm không có khung lỗi nào. Bộ thu "LLR cổ điển" và "MLP" dùng số thực, không lượng tử hóa như PL.

## Bước tiếp theo

1. **Kiểm tra trên dữ liệu thật mà không cần ra hồ:** các dump `d` trong `matlab\data` là baseband sau FIR, đúng điểm vào của `rtl_model.sync`. Cho chúng qua `sync` → FFT → ba bộ thu → CRC sẽ có FER thật (khoảng 140 khung). Dữ liệu ít, nhưng đủ để xem phần lợi của giải mã mềm có xuất hiện trên kênh thật không.
2. **Sau chuyến đo ở hồ:** đưa các file `*_cir.mat` vào kênh mô phỏng (thay `4tap`), sinh lại dữ liệu, huấn luyện lại MLP. Kiểm tra trên khung OFDM thật (H3) và dump `d` ở hồ.
3. **Nếu muốn đưa giải mã mềm lên phần cứng:** phải sửa PL. Hiện `ofdm_qpsk_demap` chỉ xuất 1 bit cho mỗi chiều; cần xuất giá trị mềm (ví dụ 4 bit mỗi chiều), tăng độ rộng FIFO/DMA, và đổi Viterbi trong `sw` sang metric mềm. Đây là thay đổi lớn, nên làm trên nhánh riêng sau khi bước 1 xác nhận được trên dữ liệu thật.

## File

| File | Việc |
|---|---|
| `common.py` | nối vào `sim/mc`; front-end số thực (H từ LTF, C nội suy pilot như RTL); LLR cổ điển; Viterbi mềm |
| `gen_data.py` | sinh khung mô phỏng → `data\train.npz`, `data\test.npz` |
| `features.py` | 14 đặc trưng cho mỗi phần tử tài nguyên |
| `train_eval.py` | huấn luyện MLP, chạy 3 bộ thu trên tập kiểm tra, vẽ FER theo SNR |

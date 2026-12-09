# Nhiệm vụ cho Claude Code: cải thiện độ bền liên kết (giai đoạn 1 và 2)

Làm trên nhánh mới `ben` tách từ `ho-tools`. Không commit cho đến khi người dùng duyệt. Không push.

## Bối cảnh (số liệu đo thật)

- Khung: N = 128, CP 32, 16 ký hiệu dữ liệu × 56 sóng mang QPSK = 1792 bit kênh/khung, 8 pilot (±4, ±12, ±20, ±28). Khung FEC: 111 byte tin → mã chập K = 7, R = 1/2 (133, 171) → xen kẽ π(k) = 16(k mod 112) + ⌊k/112⌋ → làm trắng PN9 → QPSK. PL xuất **bit cứng**, Viterbi quyết định cứng trên A53.
- Bể (07/12): SNR (EVM) 20–24 dB, **hố pha-đinh −13 đến −20 dB trong băng** (32,4 kHz rồi 33 kHz), SNR các sóng mang trong hố còn 11–15 dB; các khung lỗi tập trung ở đó. Cắt đỉnh 7 dB ở biên độ cao làm SNR giảm khoảng 2 dB (không bị giới hạn bởi nhiễu).
- Hồ 2 m (06/12): SNR trong băng 10–14 dB, gợn |H| 12–16 dB, Bc50 khoảng 750–1090 Hz, tia vang 3,3 / 4,8 / 8,3 ms (hai tia sau vượt CP, khoảng −26 dB); OFDM yếu hơn tone khoảng 8 dB; khung OFDM trong probe không giải được.
- Mô hình kênh đo được: `matlab/data/ho_20261206/*_cir.mat` (tạo lại bằng `lake_channel` nếu thiếu), các dump bể trong `matlab/data/be_20261130/` và các phiên `matlab/data/gui_20261207_*` (dùng |H| từ LTF và PDP).

---

## Giai đoạn 1: mô phỏng so sánh trước khi sửa phần cứng

Viết `matlab/ben_sim.m` (chỉ hàm lõi MATLAB, dùng lại `ofdm_tx_signal`, `ofdm_rx_ref` / mô hình bit-true sẵn có; nếu cần thêm tùy chọn cho `ofdm_rx_ref` thì giữ mặc định như cũ).

**Kênh:**

1. AWGN (đối chứng).
2. Kênh hồ: các CIR trong `ho_20261206/*_cir.mat` (đường trễ có hệ số phức, 8 kHz).
3. Kênh bể có hố: CIR suy từ dump bể ngày 07/12 (hố khoảng 33 kHz, sâu −20 dB), và một biến thể có hố dời ngẫu nhiên trong băng.
4. Tùy chọn biến đổi chậm (ρ theo giây như đo được) cho phần lặp LTF.

Thêm CFO dư nhỏ, SCO 40 ppm, lượng tử int16, cùng mức như phần cứng.

**Các phương án so sánh** (mỗi phương án là một cấu hình bộ phát + bộ thu):

| Mã | Phương án | Tốc độ tin |
|---|---|---|
| B0 | hiện tại: R = 1/2, quyết định cứng | 1 |
| B1 | B0 + cắt đỉnh 7 dB (so ở cùng **biên độ đỉnh**, không cùng công suất) | 1 |
| S0 | R = 1/2, **Viterbi quyết định mềm**, trọng số tự nhiên của D = Z·C* | 1 |
| E1 | B0 + Ĥ làm trơn theo tần số (cửa sổ 3–5 sóng mang) | 1 |
| E2 | B0 + trung bình 2 LTF | khoảng 0,95 |
| R2h | **lặp ×2 theo tần số** (sóng mang k và k + 28), quyết định cứng, ghép kiểu xóa | ½ |
| R2s | lặp ×2 theo tần số, cộng giá trị mềm + Viterbi mềm | ½ |
| C3 | mã R = 1/3 (K = 7, đa thức chuẩn 133/165/171), cứng | ⅔ |

**Giữ nguyên điều chế QPSK** cho mọi phương án (người dùng đã quyết định không chuyển sang BPSK); không mô phỏng và không đề xuất BPSK.

**Kết quả cần có:** đường FER và BER sau giải mã theo SNR trong băng (từ khoảng −2 đến 25 dB) cho từng kênh; bảng "SNR cần để FER ≤ 10% và ≤ 1%" cho từng phương án; độ lợi so với B0 (dB). Lưu hình và bảng vào `matlab/ben_results/`. Viết `matlab/ben_results/README.md` tóm tắt và đề xuất thứ tự triển khai.

**Kiểm chứng mô phỏng:** B0 trên AWGN phải khớp với các số đo mô phỏng RTL đã có (không lỗi từ khoảng 25 dB với kênh 4 tia; ngưỡng giải được khoảng 6–9 dB). R2h trên AWGN phải tốt hơn B0 khoảng 1–3 dB; trên kênh có hố phải tốt hơn rõ rệt hơn.

Dừng lại sau giai đoạn 1, báo cáo bảng kết quả, chờ người dùng chọn phương án trước khi làm giai đoạn 2.

---

## Giai đoạn 2 (sau khi được duyệt): chế độ lặp tần số ×2, không sửa RTL

Mục tiêu: một chế độ khung "bền" chọn được lúc chạy, chỉ sửa **bộ phát MATLAB** và **app A53**; PL và bitstream giữ nguyên.

**Đặc tả đề xuất** (điều chỉnh nếu giai đoạn 1 cho thấy cách khác tốt hơn, nhưng phải nói rõ):

- Khối tin: 55 byte (gồm `seq`, `total`, độ dài, văn bản, CRC-16), cộng đuôi 6 bit 0 → mã R = 1/2 → 896 bit mã.
- Xen kẽ 896 bit (thiết kế bảng xen kẽ mới, ví dụ 8 × 112, sao cho các bit mã liền nhau nằm cách xa nhau cả theo tần số lẫn theo ký hiệu).
- **Lặp:** mỗi bit mã xuất hiện hai lần trong 1792 vị trí bit kênh: một lần ở sóng mang dữ liệu thứ i, một lần ở sóng mang thứ i + 28 (cách nhau khoảng 1,75 kHz, lớn hơn Bc đo được), cùng vị trí I/Q và cùng ký hiệu.
- Làm trắng PN9 áp lên 1792 bit kênh **sau khi lặp** (hai bản sao không còn giống nhau, tránh tăng PAPR).
- **Bộ thu (A53):** giải làm trắng → với mỗi cặp: hai bit giống nhau thì nhận, khác nhau thì đánh dấu xóa → giải xen kẽ → Viterbi cứng có hỗ trợ xóa (độ đo nhánh bỏ qua bit bị xóa) → CRC.
- **Nhận biết loại khung:** thêm loại thứ ba vào cơ chế thử tự động hiện có (không mã / FEC R = 1/2 / lặp ×2), dựa vào CRC; thêm lệnh menu chọn loại thử trước (mở rộng lệnh `e` thành vòng 0 → 1 → 2, hoặc lệnh mới), hiện trong dòng `s` (ví dụ `fec 2`). App lên **rev 3.9**, ghi changelog. Các dòng in kết quả khung giữ đúng định dạng cũ (GUI và `rx_log` đọc được), chỉ thêm thông tin loại khung nếu cần, và cập nhật `app_parse_line` tương ứng.
- **Bộ phát:** `run_tx.m` thêm `S.fec = 'rep2'` (giữ `true`/`false` như cũ); các hàm tạo khung tương ứng; `make_probe` giữ nguyên.
- **Công cụ:** `ofdm_rx_ref` và `ofdm_decode_dma` giải được khung lặp; `ofdm33_gui` hiện đúng loại khung và số bit bị xóa (nếu app in ra).

**Kiểm thử:**

1. MATLAB: tạo khung lặp → kênh có hố + nhiễu → `ofdm_rx_ref` giải đúng; so FER với mô phỏng giai đoạn 1.
2. Mô hình bit-true của phần A53 (C hoặc MATLAB tương đương) cho cùng kết quả với `ofdm_rx_ref` trên cùng bit kênh (bit-exact).
3. Biên dịch app (như lần rev 3.8, không ghi đè workspace Vitis); liệt kê các bước người dùng tự build, nạp và thử ở bể.
4. Khung cũ (không mã, FEC R = 1/2) vẫn giải như trước.

---

## Giai đoạn 3 (chỉ thiết kế, chưa làm)

Viết `docs/ben_soft_design.md`: phương án PL xuất giá trị mềm (Re/Im của D, 4–8 bit, chia tỉ lệ bằng `psh`), định dạng DMA, bit cấu hình chọn cứng/mềm, sửa Viterbi mềm trên A53, ước lượng tài nguyên và rủi ro. Dùng kết quả S0 và R2s của giai đoạn 1 để ước lượng lợi ích.

## Báo cáo sau mỗi giai đoạn

Danh sách file thêm/sửa, bảng kết quả, các chỗ lệch so với đặc tả, các bước người dùng cần làm trên board.

# BEN — giai đoạn 1: mô phỏng so sánh các phương án tăng độ bền liên kết

Ngày 07–08/12/2026, nhánh `ben`. Script: `matlab/ben_sim.m`. Bộ thu dùng `ofdm_rx_ref.m` (bộ thu tham chiếu của FPGA), có thêm vài tùy chọn thử nghiệm; khi để mặc định, kết quả trên 11 dump thật (92 khung) giống bản cũ từng bit.

- Chạy lại toàn bộ: `ben_sim()` mất khoảng 1 giờ nếu chạy song song mỗi kênh một tiến trình. Sau đó gọi `ben_sim('report')`.
- Tự kiểm tra bộ mã hóa/giải mã: `ben_sim('check')`. Kết quả PASS: Viterbi cứng của ben_sim cho cùng kết quả với `ofdm_fec_unframe` khi có 30 bit lỗi.
- Tệp kết quả:

| Tệp | Nội dung |
|---|---|
| `results.md` | Bảng ngưỡng đầy đủ, tự sinh |
| `thresholds.csv` | Bảng ngưỡng dạng CSV |
| `ben_<kênh>_<real\|genie>.png` | Ba đồ thị: FER, BER sau giải mã, thông lượng tương đối |
| `ben_*.mat` | Dữ liệu thô |
| `combo/` | Thêm hai phương án kết hợp S1 = S0 + E1 và R2e = R2s + E1, chỉ chạy với đồng bộ thật |

## Thiết lập

- **Khung:** đúng định dạng của board — QPSK, 16 symbol, 1792 bit kênh, mã K = 7 (133, 171), xen kẽ 16 × 112, làm trắng PN9.
  - Mỗi khung là một lần thử độc lập.
  - Mọi phương án dùng chung một hiện thực kênh và chung mẫu nhiễu.
- **Suy giảm:**
  - CFO dư ngẫu nhiên ±1 Hz; bộ thu tự ước lượng.
  - SCO 40 ppm.
  - Lượng tử int16 với biên độ rms khoảng 45 LSB, như dump thật.
- **SNR:** SNR trong băng 4 kHz của tín hiệu thu, cùng định nghĩa với `sim/mc`.
- **Đồng bộ:**
  - **thật:** Schmidl-Cox của `ofdm_rx_ref`; khung bị mất hoặc lệch quá 40 mẫu được tính là lỗi.
  - **lý tưởng:** biết trước n0 và CFO.
- **Số khung:** 300–1000 khung mỗi điểm SNR trong vùng chuyển tiếp. FER 1 % nên có sai số khoảng ±0,5 dB.
- **Phương án:**

| Mã | Mô tả | Tốc độ tin |
|---|---|---|
| B0 | Như board: R = ½, quyết định cứng | 1 |
| B1 | B0 + cắt đỉnh 7 dB, so ở cùng biên độ đỉnh với B0 | 1 |
| S0 | Viterbi mềm với D = Z·C* | 1 |
| E1 | Làm trơn Ĥ theo tần số, cửa sổ 5 sóng mang | 1 |
| E2 | Trung bình 2 LTF | 18/19 |
| R2h | 55 byte tin, R = ½, xen kẽ 16 × 56, lặp ×2 ở sóng mang i và i + 28 (cách 1750 Hz); cứng, hai bản khác nhau thì coi là xóa | ½ |
| R2s | Như R2h, cộng giá trị mềm của hai bản | ½ |
| C3 | 73 byte tin, R = ⅓ (133, 165, 171), cứng | 0,66 |

- **Kênh:**
  - `awgn`: kênh tham chiếu.
  - `4tap`: kênh 4 tia của `sim/mc`, dùng để đối chiếu.
  - `ho`: 4 lần đo ở hồ ngày 06/12 (P1, cách 2 m).
    - Ripple |H| 10–23 dB.
    - Năng lượng ngoài CP khoảng −18 dB.
    - Trễ tới 28 ms.
  - `ho_var`: như `ho`, thêm biến đổi chậm. 93 % năng lượng cố định, 7 % khuếch tán AR(1), τc = 0,9 s, cho ρ(0,4 s) ≈ 0,975 như số đo.
  - `be`: CIR khớp với |H| đo bằng LTF ở bể ngày 07/12 lúc 19:58. Hố sâu −15 dB so với trung bình (−20 dB so với đỉnh) tại 33,19 kHz.
  - `be_rand`: cùng hình dạng như `be`, hố dịch ngẫu nhiên trong băng.

> **`*_cir.mat` (sửa 08/12/2026).** Trước đây các tap trong `*_cir.mat` là đầu ra bộ lọc phối hợp **chưa khử** đáp ứng hệ đo (tự tương quan chirp × FIR DDC), nên |H| suy ra tụt −25 đến −30 dB ở mép băng. `lake_channel` nay xuất CIR đã khử (`deconv_cir`, nhất quán với `R.H_inst`), và `lake_selftest` có thêm hai phép kiểm tra (|H| từ `_cir.mat` khớp `H_inst` và khớp kênh thật trong băng; ALL PASS). Các file `ho_20261206/*_cir.mat` và `*_lake.mat` đã được tạo lại (bản cũ lưu trong scratchpad). Kênh `ho` của `ben_sim` nay đọc trực tiếp `_cir.mat` mới; các bảng ho/ho_var dưới đây là bản giai đoạn 1 (dựng từ `R.H_inst`, cùng kênh), xem mục "Cập nhật giai đoạn 2" cho bản chạy lại.

## Kiểm chứng

| Kiểm tra | Kết quả |
|---|---|
| B0 / AWGN so với `sim/mc` (mô hình RTL bit-exact) | FER 1 % ở 11,2 dB, `sim/mc` là 11,5 dB. BER thô ở 6 dB là 0,128, `sim/mc` là 0,135. Bắt đầu giải được (FER < 1) từ 7–8 dB. **Khớp.** |
| B0 / 4tap so với `sim/mc` | FER 1 % ở 14,6 dB, `sim/mc` là 15,3 dB. Lệch khoảng 0,7 dB, vì `sim/mc` có thêm đường 96 kHz/DDC. Chấp nhận được. |
| B0 trên kênh hồ, khớp với thực tế? | Kênh `ho`: B0 cần 15–17 dB. Lần đo ở hồ 06/12 có SNR trong băng 10–14 dB và **0 khung CRC đúng**. **Khớp.** |
| R2h / AWGN lợi 1–3 dB so với B0 | +3,3 dB với đồng bộ lý tưởng. Với đồng bộ thật chỉ +1,8 dB vì chạm sàn phát hiện preamble (xem dưới). |
| R2h trên kênh có hố lợi rõ hơn | +5,7 đến +6,8 dB trên `be`/`be_rand`; +5,5 đến +12,6 dB trên `ho`/`ho_var`. **Đúng.** |

## Kết quả chính

Bảng dưới là SNR cần để FER ≤ 1 %, đồng bộ thật. Bảng đầy đủ (FER 10 %, đồng bộ lý tưởng, lợi so với B0) nằm trong `results.md`.

| Phương án | Tốc độ | awgn | 4tap | ho | ho_var | be | be_rand | Cần sửa RTL? |
|---|---|---|---|---|---|---|---|---|
| B0 | 1 | 11,2 | 14,6 | 17,5 | 24,1 | 18,3 | 19,0 | — |
| B1 cắt đỉnh 7 dB | 1 | 9,2 | 12,9 | 14,7 | 24,0 | 16,2 | 17,2 | Không (chỉ TX, `papr_clip_db` đã có) |
| S0 mềm | 1 | 10,0 | 11,3 | 13,0 | 14,6 | 14,1 | 15,6 | Có (FPGA phải xuất D) |
| E1 làm trơn Ĥ | 1 | 9,0 | 12,4 | **> 25** | **> 25** | 14,3 | 16,1 | Có |
| E2 hai LTF | 0,95 | 9,8 | 12,7 | 16,6 | > 25 | 16,3 | 17,4 | Có (+ TX) |
| R2h lặp ×2, cứng | ½ | 8,9 | 10,1 | 10,8 | 11,5 | 12,2 | 12,2 | **Không** (TX + Viterbi A53) |
| R2s lặp ×2, mềm | ½ | 8,9 | 9,2 | 9,2 | 9,5 | 9,2 | 9,4 | Có |
| C3 R = ⅓ | 0,66 | 9,3 | 11,6 | 13,6 | 15,1 | 14,8 | 15,3 | Không (TX + Viterbi A53) |
| S1 = S0 + E1 (combo) | 1 | 8,9 | — | 15,6 | — | 11,2 | 15,7 | Có |
| R2e = R2s + E1 (combo) | ½ | 8,7 | — | 9,1 | — | 9,1 | 9,0 | Có |

Nhận xét:

1. **Lặp ×2 theo tần số là phương án mạnh nhất trên kênh thật.**
   - Hai bản sao cách 1750 Hz, lớn hơn Bc50 khoảng 750–1090 Hz, nên hố |H| hiếm khi trùng cả hai.
   - R2s đưa mọi kênh về khoảng 9,2–9,5 dB, tức sàn phát hiện preamble. So với B0, mức lợi là +8 đến +10 dB trên bể và +8 đến +15 dB trên hồ.
   - R2h, chỉ dùng bit cứng và **không cần sửa RTL**, đã đạt 10,8–12,2 dB, tức +5,5 đến +12 dB.
   - Cái giá: tốc độ tin giảm một nửa (55 byte mỗi khung).
2. **Sàn đồng bộ khoảng 8,4–9 dB.**
   - Với đồng bộ thật, không phương án nào giải được dưới khoảng 8,4 dB vì Schmidl-Cox bỏ lỡ preamble. Pd giảm từ 1 ở 8 dB xuống khoảng 0,2 ở 4 dB, khớp R2 trong `sim/mc`.
   - Với đồng bộ lý tưởng, R2s đạt 7–8,5 dB.
   - Muốn tốt hơn R2 thì phải cải thiện phát hiện khung (preamble dài hơn hoặc lặp, ngưỡng thích nghi), không phải cải thiện FEC.
3. **Viterbi mềm (S0)** lợi +1,2 dB trên AWGN, +3,5 đến +4,5 dB trên hồ và bể, và +9,5 dB trên `ho_var` ở FER 1 %, mà vẫn giữ tốc độ 1. Nhưng FPGA hiện chỉ xuất bit cứng (`ofdm_qpsk_demap`), nên cần thêm đường dữ liệu mềm, ví dụ D lượng tử 3–4 bit.
4. **Cắt đỉnh 7 dB (B1)** lợi khoảng +2 dB gần như miễn phí, vì `ofdm_tx_signal` đã hỗ trợ `papr_clip_db`. Riêng trên `ho_var` ở FER 1 % thì mức lợi gần như 0. Cần xác nhận trên phần cứng rằng bộ khuếch đại và biến tử chịu được công suất trung bình cao hơn khoảng 2 dB ở cùng biên độ đỉnh.
5. **Không nên dùng E1:**
   - Trên hồ, E1 kém hơn B0 khoảng 5 dB và có sàn lỗi khoảng 3 % FER.
   - Nguyên nhân: tiếng vọng dài (tới 28 ms) làm H đổi nhanh theo tần số, nên cửa sổ trung bình 5 sóng mang bị lệch.
   - Phương án kết hợp S1 vì thế cũng kém S0 trên hồ.
   - E1 chỉ có ích ở AWGN và bể. Nếu dùng thì phải thích nghi theo độ trải trễ.
6. **E2** chỉ lợi +1,5 đến +2 dB, kém hơn ở `ho_var` khi FER 1 %, lại cần sửa cả TX lẫn RTL. Ưu tiên thấp.
7. **C3** lợi khoảng +3,5 dB nhưng giảm tốc độ còn 0,66. Nó bị S0 (cùng mức lợi, tốc độ 1) và R2h (lợi nhiều hơn) lấn át, nên không đề xuất.

## Đề xuất thứ tự thực hiện (chờ chọn)

1. **B1: cắt đỉnh 7 dB ở TX.** Chỉ cần đặt `papr_clip_db = 7` trong MATLAB TX, đo lại ở bể với cùng biên độ đỉnh. Lợi khoảng +2 dB, không sửa FPGA/A53.
2. **R2h: chế độ lặp ×2 (giai đoạn 2, rev 3.9).**
   - MATLAB TX: thêm chế độ rep2.
   - A53: gộp hai bản bit cứng (giống → ±1, khác → xóa) rồi đưa vào Viterbi có xóa. Thay đổi trong `fec_decode` nhỏ, cờ chế độ nằm ở header hoặc trường khung.
   - Không sửa RTL.
   - Lợi +5,5 đến +12 dB trên hồ và bể; đây là cách duy nhất trong bảng đưa kênh hồ đo được (10–14 dB) vào vùng giải được.
   - Tốc độ có ích khoảng 830 b/s.
3. **Đường mềm (giai đoạn 3, `docs/ben_soft_design.md`).**
   - FPGA xuất D = Z·C* lượng tử 3–4 bit cho mỗi bit kênh (gấp 3–4 lần lưu lượng DMA hiện tại); A53 chạy Viterbi mềm.
   - Mở ra S0 (+3,5 đến +4,5 dB ở tốc độ đầy đủ) và R2s (thêm khoảng 1,5–3 dB so với R2h, chạm sàn đồng bộ).
4. **Cải thiện phát hiện preamble** nếu cần xuống dưới khoảng 9 dB. Đây là giới hạn tiếp theo, sau khi đã có R2.

Không đề xuất E1 (hại trên hồ), E2 (lợi nhỏ, tốn sửa RTL) và C3 (bị S0 và R2h lấn át).

## Giới hạn của mô phỏng

- Kênh hồ chỉ có 4 lần đo tại một điểm (2 m). Biến đổi theo thời gian là mô hình AR giả định, khớp ρ(0,4 s) chứ không phải phổ Doppler thật.
- Kênh bể dựng từ |H| và pha LTF trung bình của một dump. Hố ngẫu nhiên được tạo bằng cách dịch vòng hình dạng đó.
- Bộ thu là bản float (`ofdm_rx_ref`), không phải mô hình bit-exact. Đối chiếu với `sim/mc` lệch dưới 1 dB.
- Không mô phỏng nhiễu xung hay nhiễu màu. Nhiễu đo ở hồ có phổ không phẳng.


## Cập nhật giai đoạn 2 (08/12/2026)

### Bộ xen kẽ của REP2

Giai đoạn 1 dùng xen kẽ 16 × 56 (`blk16x56`), trong đó bit mã k và k + 7 rơi vào cùng sóng mang. Giai đoạn 2 dùng bảng `spread` (`ofdm_rep2_map.m`, trùng `rep2_init()` trong app):

- j = k mod 28, r = ⌊k/28⌋;
- sóng mang dữ liệu i = 9j mod 28;
- u = (r + 5j) mod 32, symbol s = u mod 16, I/Q q = ⌊u/16⌋;
- bản sao ở sóng mang i + 28.

28 bit mã liên tiếp nằm trên 28 sóng mang khác nhau, 3 bit liên tiếp cách nhau ≥ 9 sóng mang, và 2 bit liên tiếp cách nhau 5 symbol.

SNR cần cho FER ≤ 1 %, đồng bộ thật, 1500 khung mỗi điểm (`r2map_spread/`, `r2map_blk16x56/`):

| Kênh | R2h spread | R2h blk16x56 | R2s spread | R2s blk16x56 |
|---|---|---|---|---|
| awgn | 8,95 | 9,03 | 8,93 | 8,98 |
| ho | 9,97 | 10,39 | 9,18 | 9,28 |
| ho_var | **10,17** | 12,24 | 9,31 | 9,59 |
| be_rand | 11,91 | 12,36 | 9,44 | 9,31 |

`spread` tốt hơn hoặc bằng trên mọi kênh với R2h, lợi nhiều nhất trên `ho_var` (+2,1 dB).

### Cắt đỉnh 7 dB: cùng công suất và cùng biên độ đỉnh (`peak/`)

SNR (dB) cần cho FER ≤ 1 %, đồng bộ thật, 1000 khung mỗi điểm.

- **"Cùng công suất":** SNR tính trên công suất của chính phương án.
- **"Cùng đỉnh":** mỗi phương án được nhân một hệ số cố định sao cho p99 của PAPR bằng nhau, giống `ofdm_tx_signal`, vốn chuẩn hóa đỉnh trên toàn bộ tín hiệu. Mức nhiễu được giữ như của B0p, nên phần công suất trung bình tăng thêm nhờ cắt đỉnh (+3,8 dB) được tính là lợi.
  - p99 PAPR: B0 10,85 dB, R2 11,01 dB, sau khi cắt 7 dB là 7,07 dB.

| Kênh | B0 | B1w (cắt, cùng công suất) | R2h | R2cw (cắt, cùng công suất) | B0p | B1p (cắt, cùng đỉnh) | R2hp | R2cp (cắt, cùng đỉnh) |
|---|---|---|---|---|---|---|---|---|
| ho | 16,7 | 16,7 | 9,96 | 9,91 | 16,8 | 13,2 | 10,0 | **5,95** |
| ho_var | 24,2 | 23,5 | 10,8 | 10,5 | > 25 | 22,0 | 12,1 | **7,2** |
| be | 18,3 | 18,2 | 11,7 | 11,5 | 18,4 | 14,5 | 11,9 | **8,0** |

Kết luận:

- Cắt 7 dB **không làm hỏng** khung: ở cùng công suất, B1w ≈ B0 và R2cw ≈ R2h (lệch ≤ 0,3 dB, có khi tốt hơn).
- Ở cùng biên độ đỉnh, đây là điều kiện thật của bộ khuếch đại và biến tử, cắt 7 dB lợi khoảng +4 dB:
  - B1p hơn B0p 3,7–4,0 dB;
  - R2cp hơn R2hp 4,0–4,9 dB.
- → Mặc định của chế độ rep2: `S.rep2_clip_db = 7` trong `run_tx.m`.
- Mức lợi +2 dB của B1 trong bảng giai đoạn 1 dùng mô hình chuẩn hóa đỉnh theo từng khung. Mô hình hệ số cố định ở đây sát với TX thật hơn.
- Giới hạn: các số này giả định bộ khuếch đại và biến tử chịu được công suất trung bình cao hơn khoảng 3,8 dB ở cùng biên độ đỉnh. Cần kiểm tra ở bể (nhiệt, méo).

### Kênh hồ chạy lại với `_cir.mat` đã khử (`results.md`, `combo/`)

FER 1 %, đồng bộ thật / lý tưởng. Bản chạy lại dùng bộ xen kẽ `spread` cho R2.

| Kênh | B0 | B1 | S0 | E1 | E2 | R2h | R2s | C3 |
|---|---|---|---|---|---|---|---|---|
| ho | 17,4 / 17,0 | 15,4 / 15,2 | 13,0 / 13,0 | > 25 | 16,3 / 17,3 | 9,9 / 9,7 | 9,2 / 7,9 | 13,0 / 13,3 |
| ho_var | 23,5 / 24,7 | > 25 / 24,4 | 14,7 / 15,2 | > 25 | 24,8 / > 25 | 10,7 / 10,7 | 9,5 / 8,0 | 15,2 / 15,2 |

- Combo trên ho, đồng bộ thật: S1 15,6; R2e 9,1.
- Kết luận của giai đoạn 1 không đổi.
- R2h trên hồ cải thiện 0,9 dB (ho) và 0,8 dB (ho_var) nhờ bộ xen kẽ `spread`.

# BEN — giai đoạn 3: thiết kế đường giá trị mềm và cải thiện phát hiện khung

Ngày 08/12/2026, nhánh `ben`. **Đây chỉ là tài liệu thiết kế: chưa sửa RTL, bitstream hay app.**

Tài liệu dựa trên:

- kết quả mô phỏng giai đoạn 1 (`matlab/ben_results/`);
- chế độ REP2 của giai đoạn 2 (app rev 3.9);
- RTL hiện tại: `rtl/ofdm_qpsk_demap.v`, `rtl/ofdm_sync_sc.v`, `tcl/ofdm33_rx_bd.tcl`.

Các con số lợi ích lấy từ `thresholds.csv` của giai đoạn 1. Số của `ho` và `ho_var` là bản chạy lại ngày 08/12 với `_cir.mat` đã khử và bộ xen kẽ `spread` (`ben_results/README.md`, mục "Cập nhật giai đoạn 2").

---

## 0. Tóm tắt

| # | Hạng mục | Sửa gì | Lợi dự kiến | Ưu tiên |
|---|---|---|---|---|
| D0 | Đo lại sàn phát hiện: quét `thr` trên board (lệnh `t`, không cần sửa gì) và trong mô phỏng | không | xác định được bao nhiêu dB đến từ ngưỡng | **làm ngay** |
| S | Đường mềm: PL xuất D = Z·C* 8 bit; A53 chạy Viterbi mềm (S0, R2s) | `ofdm_qpsk_demap` + app rev 4.0 | S0 +3,3 đến +4,5 dB so với B0 ở tốc độ đầy đủ (ho_var +9,5 dB); R2s thêm ~1,5 đến 3 dB so với R2h | 1 |
| D1 | Hạ `thr`, thêm phép thử chất lượng Q sau LTF (hủy khung giả) | `ofdm_qpsk_demap` (Q), `ofdm_sync_sc` (abort) | ước tính 1–3 dB ở sàn phát hiện (cần D0 xác nhận) | 2 |
| D2 | Tương quan với preamble đã biết để xác nhận và tinh chỉnh thời điểm | khối mới bên cạnh `ofdm_sync_sc` | ước tính 2–3 dB ở sàn; thời điểm ổn định hơn khi có vọng dài | 3 |
| D3 | Preamble lặp ×2 (đổi khung TX) | TX + `ofdm_sync_sc` | ước tính +2–3 dB ở sàn, CFO tốt hơn | 4, chỉ khi D1/D2 chưa đủ |

**Kết luận quan trọng rút ra từ giai đoạn 1:**

- **Với R2h (giai đoạn 2), đồng bộ không phải giới hạn.** Ở FER 1 %, đồng bộ thật và đồng bộ lý tưởng lệch ≤ 0,3 dB trên mọi kênh: ho 9,9 so với 9,7; be 12,2 so với 11,9. Riêng AWGN lệch 1 dB.
- **Sàn khoảng 9 dB chỉ chặn khi đã có đường mềm.**
  - R2s có đồng bộ thật dừng ở 8,9–9,5 dB, trong khi với đồng bộ lý tưởng đạt 7,0–8,5 dB.
  - Phần mất do phát hiện là 1–2 dB.
- Vì vậy thứ tự hợp lý là: đường mềm trước, phát hiện khung sau. Riêng D0 làm ngay vì không tốn gì.

---

## 1. Đường giá trị mềm

### 1.1 Hiện trạng

`ofdm_qpsk_demap` tính cho mỗi sóng mang dữ liệu f:

```
C   = nội suy tuyến tính hai pilot kề (đã >>> psh, |C| < 2^13, 16 bit)
dre = Re(Z·C*) = zr·Cr + zi·Ci      (41 bit có dấu)
dim = Im(Z·C*) = zi·Cr − zr·Ci
b0  = dre[40],  b1 = dim[40]        (chỉ lấy dấu)
```

- Z = Y·H* (24 bit), với psh tính theo từng symbol từ |pilot| lớn nhất.
- Mỗi symbol cho 112 bit, mỗi khung 56 word. DMA `dma_bits` nhận 224 byte mỗi khung.
- FIFO `fifo_bits` sâu 1024 word.

Mô phỏng S0/R2s của giai đoạn 1 dùng đúng giá trị D = Z·C* làm giá trị mềm, theo "trọng số tự nhiên" (`ben_sim.m: soft_from_rx`), không chuẩn hóa thêm. Vì thế thiết kế dưới đây xuất đúng `dre`/`dim` đã lượng tử, để kết quả trên board khớp với mô phỏng.

### 1.2 Định dạng giá trị mềm (PL)

**Giá trị.** Mỗi bit kênh được gán:

```
λ = sat8( dre >>> sh ),   sh = psh + SOFT_SH          (bản thiết kế 08/12)
```

> **Sau pha A (19/12/2026), RTL rev 5 dùng công thức 'nrmf'** – xem mục 1.3 "Ổn định thang đo":
> `sh = clamp(2·m_f − psh + SOFT_SH − 24, 0, 47)`, `SOFT_SH = 16` là parameter Verilog.

- `sat8` bão hòa về [−127, +127] (bỏ −128 để đối xứng).
- `SOFT_SH` là hằng số dịch thêm, cấu hình được (mục 1.4).
- Dấu giữ đúng như bit cứng hiện tại: λ < 0 ⇔ bit = 1 (b0 = dre[40]). Như vậy bit cứng chính là bit dấu.
- Quy ước của `ben_sim`: λ > 0 → bit 0, rồi đảo dấu theo PN9 khi khử trắng.

**Vì sao 8 bit chứ không phải 3–4 bit:**

- **Lưu lượng không đáng kể.** Mỗi khung có 1792 giá trị × 8 bit = 1792 byte, tức 448 word, trong 360 ms. Tốc độ khoảng 5 kB/s, nhỏ hơn nhiều so với khả năng DMA.
- **FIFO đủ chỗ.** Một khung cần 448 word, nhỏ hơn 1024 word.
- **Dải động lớn.** D tỉ lệ khoảng |H|⁴: |Z| ∝ |H|², |C| ∝ |H|² của pilot lân cận. Kênh hồ có ripple |H| 10–23 dB, nên dải động của D là 40–90 dB. Với 3–4 bit, ngưỡng bão hòa phải chọn rất kỹ cho từng kênh; với 8 bit cùng một `SOFT_SH` cố định thì có thừa biên.
- **Rút bit để sau.** Nếu sau này cần giảm xuống 4 bit (ví dụ để tiết kiệm RAM khi dùng Ethernet M3), A53 tự rút được: lấy 4 bit trên sau khi đã bão hòa.

**Đóng gói.** Mỗi word 32 bit chứa hai sóng mang dữ liệu liên tiếp theo thứ tự tần số tăng dần, giống hệt thứ tự bit cứng hiện tại:

```
word = { λQ(f2), λI(f2), λQ(f1), λI(f1) }      byte 0 = λI của sóng mang có f nhỏ hơn
```

- Mỗi symbol có 56 sóng mang, tức 28 word. Mỗi khung có 16 symbol, tức 448 word = 1792 byte.
- TLAST ở word cuối, giữ nguyên cơ chế cũ.
- Byte thứ n trong buffer DMA là giá trị mềm của bit kênh n, cùng chỉ số với dòng bit cứng: n = 112·s + 2·i + q.
- Nhờ vậy `rep2_init`, `fec_init` và bộ khử xen kẽ dùng lại được mà không đổi chỉ số.

### 1.3 Sửa `ofdm_qpsk_demap`

**Thay đổi trong state machine:**

- **`S_D` khi `soft_en = 0`:** giữ nguyên như hiện tại (bit cứng, 56 word mỗi khung). Bitstream mới vẫn chạy được app rev 3.9.
- **`S_D` khi `soft_en = 1`:**
  - tính `si = sat8(dre >>> sh)` và `sq = sat8(dim >>> sh)`;
  - ghép vào `word[8*bc +: 8]` với `bc` = 0..3;
  - đẩy word khi đủ 4 byte (2 sóng mang).
  - `bcnt` hiện đếm bit, cần đổi thành đếm byte khi ở chế độ mềm.
- **`S_FLUSH`:** không đổi. Với 56 sóng mang mỗi symbol, chế độ mềm cũng không có word lẻ.

**Phép dịch và bão hòa:**

- `dre >>> sh` là bộ dịch thùng (barrel shifter) 41 bit, `sh` từ 0 đến 31.
- Cách rẻ hơn: dùng hai tầng `>>> psh` (đã có sẵn cho `zar`…) và `>>> SOFT_SH`.
- Ước tính khoảng 2 × 41 × 5 mux ≈ 200–300 LUT, cộng khoảng 20 LUT cho bão hòa.

**Ổn định thang đo trong khung:**

- `psh` hiện tính lại ở mỗi symbol (`S_NEXT`). Nếu |pilot max| vượt ngưỡng lũy thừa 2 giữa hai symbol, thang của λ nhảy **4 lần (12 dB)** chứ không phải 2 lần: Z giữ nguyên nhưng C = nội suy của (Z pilot >>> psh) cũng nhỏ đi 2 lần, nên d = Z·C* nhỏ đi 2 lần, cộng thêm `>>> psh` trong `sh` là 4 lần. (Bản 08/12 ghi nhầm 2 lần / 6 dB.)
- Đề xuất ban đầu: chốt `psh` từ symbol dữ liệu đầu tiên (`psh_frame`).
- **Vấn đề phát hiện ở pha A:** ở mức tín hiệu thật trên board (|bb| 15–60 LSB, eq_ctrl `sh` = 0) |pilot Z| < 2^13 nên `psh` luôn = 0 (m = msb(pmax) = 6–11). Khi đó d tỉ lệ mức⁴ và `sh = psh + SOFT_SH` cố định chỉ hợp với một mức: SOFT_SH tối ưu cho 45 LSB đem dùng ở 15 LSB làm R2 kém float 1,5 dB và S0 không giải được (`matlab/ben_results/soft/README.md`).
- **Công thức dùng trong RTL rev 5 ('nrmf'):**
  ```
  sh = clamp(2·m_f − psh + SOFT_SH − 24, 0, 47),   SOFT_SH = 16 (parameter)
  m_f = msb(max |Z pilot|) chốt ở symbol dữ liệu đầu tiên của khung
  ```
  - `2·m_f` chuẩn hóa d theo pmax² (d ∝ |Z|·|C| ∝ pmax² khi psh = 0), nên thang λ không phụ thuộc mức tín hiệu; `− psh` bù phần C đã bị dịch, nên thang không nhảy khi `psh` đổi giữa các symbol.
  - Khi m ≥ 12 (psh = m − 12, mức cao như `sim/mc`) công thức trùng `2·psh_f − psh + SOFT_SH`, tức đúng ý `psh_frame` của bản thiết kế.
  - C vẫn tính bằng `psh` theo symbol như cũ, nên bit cứng (dấu của d) không đổi trong mọi trường hợp.
  - Mô hình bit-exact: `sim/mc/soft_model.py` (`demap_soft(z, 16, 'nrmf')`), MATLAB `matlab/ofdm_soft_q.m`.
- Chế độ (cứng/mềm) cũng chốt ở symbol dữ liệu đầu của khung: đổi `soft_en` giữa khung chỉ có hiệu lực từ khung sau.
- Ở chế độ cứng, giữ nguyên cách tính cũ. Chỉ dấu của dre được dùng, nên thang đo không ảnh hưởng.
- **Hiện thực (rev 5):** ở chế độ mềm `S_D` chỉ ghi `dre`/`dim` vào thanh ghi 41 bit, trạng thái mới `S_S` dịch + bão hòa + đóng gói ở chu kỳ sau. Đường cứng giữ nguyên từng chu kỳ (khi `soft_en = 0` đầu ra và thời điểm giống hệt rev 4).

**Tài nguyên:**

- Dưới 400 LUT và khoảng 100 FF. Không thêm DSP, vì các phép nhân dre/dim đã có. Không thêm BRAM.
- So với ZU7EV, phần này không đáng kể.
- Đường dài nhất vẫn là phép nhân 24 × 16 hiện có, nên timing không đổi.

**Kiểm thử RTL:**

- **`tb_qpsk_demap`:** thêm chế độ `soft_en`, so sánh từng byte với mô hình MATLAB bit-exact (mục 1.7).
- **`tb_chain`:** chạy cả hai chế độ. Ở chế độ mềm, bit dấu phải trùng 100 % với bit cứng của lần chạy chế độ cứng.

### 1.4 Thanh ghi cấu hình

`gpio_cfg` kênh 1 hiện dùng các bit sau (`ofdm33_app.c: apply_cfg`):

| Bit | Trường |
|---|---|
| 0–3 | gain |
| 4 | ch |
| 5 | sync_en |
| 6 | tap_en |
| **7** | **trống** |
| 8–15 | thr |
| 16–23 | toffs |
| 24–26 | bb_shift |
| 27 | nb_off |
| 28–31 | ltf |

Đề xuất:

- **bit 7 = `soft_en`**: 0 xuất bit cứng (như cũ), 1 xuất mềm 8 bit.
- **`SOFT_SH` (4 bit)**: không còn bit trống trong kênh 1. Lựa chọn:
  - **(a)** dùng 4 bit cao của `gpio_cfg` kênh 2, hiện là `rmin` 32 bit. rmin thực tế ≤ 2^24 (lớn nhất từng dùng là 50000–500000), nên bit 28–31 còn trống. **Đề xuất (a).**
  - **(b)** hằng số trong RTL, xác định bằng mô phỏng (mục 1.7). Đây là phương án dự phòng nếu không muốn đụng `rmin`.
  - **Đã chọn (b)** sau pha A: `parameter SOFT_SH = 16` trong `ofdm_qpsk_demap`. Lý do không dùng (a): app cho rmin tới 0xFFFFFFFF (AGC ×4 mỗi bước) và `runs.csv` có lần chạy với rmin = 2^30, nên `rmin[31:28]` không chắc còn trống. rmin giữ đủ 32 bit.
- **Báo phiên bản (rev 5):** gpio_stat kênh 2 bit 15 (bit cao của số khung demap) bị đảo khi `soft_en = 1`. App mới ghi bit 7 = 0 rồi 1 và so hai lần đọc: chỉ bit 15 khác ⇒ PL có đường mềm. Với `soft_en = 0` thanh ghi như rev 4, app 3.9 không thấy khác biệt. Kiểm qua `got` (224/1792 byte) vẫn là lớp dự phòng.
- **Tương thích:**
  - App cũ ghi bit 7 = 0 và `rmin` < 2^28, nên bitstream mới vẫn xuất bit cứng như cũ.
  - App mới mà gặp bitstream cũ: đọc `I2S_VER` hoặc một thanh ghi phiên bản. Nếu PL không có `soft_en`, DMA trả 224 byte thay vì 1792; app phát hiện qua `got` và tự về chế độ cứng.

### 1.5 A53: app rev 4.0

**Nhận khung:**

- `bits_buf` tăng lên `FRAME_SOFT_BYTES = 1792`, giữ hệ số ×4 như hiện tại.
- Hàm `dma_arm` nhận kích thước theo chế độ.
- Kiểm tra `got == FRAME_BYTES` đổi thành kiểm tra theo chế độ.

**Khử trắng:** dùng cùng bảng `whiten[]`, theo bit: nếu bit n của PN9 là 1 thì `λ[n] = −λ[n]`.

**Bit cứng suy ra:** h[n] = (λ[n] < 0). Toàn bộ đường giải cũ (`frame_try` 0/1/2) chạy được trên h, dùng làm dự phòng và để phát hiện loại khung.

**Viterbi mềm:** dùng chung lưới K = 7 (`fec_o0`, `fec_o1`, `fec_surv`, `fec_u`).

- **Metric nhánh**, dạng tương quan, cực đại hóa (đổi thành cực tiểu hóa bằng cách đảo dấu):
  ```
  bm(o0, o1) = (o0 ? −λa : λa) + (o1 ? −λb : λb)      // int16
  pm cực đại: m0 = pm[s0] + bm(...), m1 = pm[s1] + bm(...), chọn lớn hơn
  ```
- **Tránh tràn:** chuẩn hóa pm bằng cách trừ pm[0] mỗi 64 bước, hoặc dùng int32 (896 bước × 254 < 2^18, nên int32 không tràn và không cần chuẩn hóa).
- **Quy tắc hòa:** giữ nhánh từ s0, giống `fec_decode`, để mô hình MATLAB khớp từng bit.
- **FEC (S0):** 1792 λ khử xen kẽ 16 × 112 → 896 bước.
- **REP2 (R2s):** λk = λ[pos1(k)] + λ[pos2(k)] (int16, cộng hai bản sao, MRC) → 448 bước. Đây là "xóa mềm": hai bản trái dấu thì gần 0.
- **Không mã:** quyết định cứng như cũ.

**Thứ tự thử loại khung:**

- Bản mềm của loại `expect` trước.
- Sau đó lần lượt các loại khác. Mỗi loại thử bản mềm trước, rồi bản cứng nếu bản mềm sai CRC. Viterbi mềm tốt hơn hoặc bằng bản cứng hầu như mọi lúc, nên thử thêm bản cứng chỉ để chắc chắn.
- Nếu thời gian là vấn đề, bỏ bước thử bản cứng.

**Thời gian xử lý:**

- Viterbi cứng hiện tại cần 896 bước × 64 trạng thái ≈ 57 k phép ACS. Bản mềm có số phép tương đương, chỉ thêm phép cộng int16.
- Với -O0, A53 1,2 GHz, ước tính dưới 10 ms mỗi lần giải. Thử tối đa 3 loại × 2 bản là dưới 60 ms, nhỏ hơn chu kỳ khung 410 ms.
- **Cần đo thực tế** bằng XTime trong rev 4.0. Nếu sát giới hạn, bật -O2 cho riêng khối FEC (`__attribute__((optimize("O2")))`).

**Dòng in:**

- Giữ định dạng rev 3.9.
- Thêm cờ chế độ vào dòng `s` (`soft 0|1`) và lệnh mới, ví dụ `o` (soft on/off).
- Khung giải bằng bản mềm in thêm `  soft`.
- `fixed` = số bit cứng (dấu λ) khác với từ mã được mã hóa lại; với REP2 tính trên các bit sau khi cộng.
- `erased` không còn ý nghĩa ở chế độ mềm, nên không in.
- `app_parse_line` và GUI cập nhật tương tự rev 3.9.

### 1.6 MATLAB / TX

- **TX:** không đổi, vì giá trị mềm chỉ là chuyện của bộ thu. Khung FEC và REP2 hiện có giải được bằng cả hai đường.
- **`ofdm_rx_ref`:** thêm `opt.soft = 8` để xuất λ đã lượng tử như PL (mục 1.7). `ofdm_frame_decode` thêm nhánh mềm.
- **`ofdm_decode_dma`:** nhận dump 1792 byte mỗi khung.

### 1.7 Mô hình bit-exact và mô phỏng cần làm trước khi sửa RTL

1. **Mô hình λ bit-exact** trong `sim/mc` (đã có mô hình RTL bit-exact của chuỗi): thêm `dre`/`dim` và `sat8(>>> psh + SOFT_SH)`. Đây là chuẩn cho `tb_qpsk_demap`.
2. **Quét `SOFT_SH`** trên các kênh awgn, be, ho, ho_var, SNR 6–16 dB:
   - đo phân bố |λ| và tỉ lệ bão hòa;
   - chọn `SOFT_SH` sao cho dưới khoảng 1 % giá trị bị bão hòa ở SNR 16 dB trên kênh `be`, và giá trị điển hình ở SNR 8 dB vẫn ≥ 8 LSB.
3. **ben_sim thêm S0q và R2sq** (λ 8 bit, có `psh` theo symbol và theo khung):
   - **Chấp nhận:** lệch ≤ 0,3 dB so với S0/R2s float ở FER 1 %.
   - **Rủi ro:** trọng số |H|⁴ khi lượng tử có thể làm mất các sóng mang yếu (λ về 0). Nếu lệch quá ngưỡng, thử nén biên độ (ví dụ λ = sign·sqrt|D|, tức trọng số |H|²) hoặc chuẩn hóa λ theo |C| bằng dịch theo `msb(|C|)`. Phương án sau rẻ trong PL: khoảng 41 LUT cho bộ tìm msb, sai số ±3 dB.
4. **Kiểm thử bit-exact cho Viterbi mềm C** theo cùng cách với `test_rep2.m`: trích khối `FEC_BEGIN..FEC_END` và so với MATLAB.

### 1.8 Lợi ích ước tính

Số liệu từ `ben_results` (ho/ho_var: bản chạy lại 08/12), SNR cần cho FER ≤ 1 %, đồng bộ thật / đồng bộ lý tưởng:

| Kênh | B0 | S0 (mềm) | R2h (rev 3.9) | R2s (mềm) |
|---|---|---|---|---|
| awgn | 11,2 / 11,1 | 10,0 / 9,8 | 8,9 / 7,9 | 8,9 / 7,0 |
| ho | 17,4 / 17,0 | 13,0 / 13,0 | 9,9 / 9,7 | 9,2 / 7,9 |
| ho_var | 23,5 / 24,7 | 14,7 / 15,2 | 10,7 / 10,7 | 9,5 / 8,0 |
| be | 18,3 / 18,1 | 14,1 / 14,2 | 12,2 / 11,9 | 9,2 / 8,2 |

- **S0** ở tốc độ đầy đủ (106 byte mỗi khung) lợi +3,3 đến +4,5 dB so với B0 trên hồ và bể, và +9,5 dB trên `ho_var`.
  - Tuy vậy S0 vẫn kém R2h 2–3 dB, nên S0 không thay thế được REP2 ở kênh xấu.
  - Hai chế độ bổ sung cho nhau: S0 cho kênh khá, R2s cho kênh xấu.
- **R2s** lợi thêm 1,6 đến 3,0 dB so với R2h với đồng bộ thật. Với đồng bộ lý tưởng, mức lợi là 2,6 đến 3,7 dB.
  - Phần chênh giữa hai trường hợp, 0,9 đến 1,9 dB, chính là phần sàn phát hiện "ăn mất". Đây là động lực cho mục 2.
- **Rủi ro chính:**
  - lượng tử và thang đo (mục 1.7.3);
  - thời gian Viterbi mềm ở -O0 (mục 1.5);
  - phải build lại bitstream, kèm rủi ro timing nhỏ;
  - tương thích hai chiều app/bitstream (mục 1.4);
  - kênh thật có nhiễu xung (tiếng tôm, va đập). Giá trị mềm lớn mà sai dấu sẽ hại hơn bit cứng sai. Giảm nhẹ bằng cách bão hòa ở mức thấp hơn 127 (cấu hình được) hoặc giới hạn λ theo trung vị của khung trên A53.

---

## 2. Cải thiện phát hiện khung

### 2.1 Hiện trạng và chẩn đoán

`ofdm_sync_sc` hoạt động như sau:

- **Metric Schmidl–Cox** trên baseband 8 kHz, L = 64: M = 2|P|/R, ngưỡng `thr`/256.
- **Board:** `thr` = 180 (0,70), rmin chọn theo nhiễu (`rmin_rule`). Có kèm phép loại băng hẹp |P32| < 0,625|P|.
- **Thời điểm:** điểm giữa của plateau trên ngưỡng.
- **Mô phỏng giai đoạn 1** (`ofdm_rx_ref`) dùng `thr` mặc định 150/256 = 0,59. Pd giảm từ 1 ở 8 dB xuống khoảng 0,2 ở 4 dB, và khung lệch quá 40 mẫu được tính là lỗi.

Lý thuyết (tham khảo, cần kiểm chứng):

- Khi không có nhiễu ngoài băng, kỳ vọng của M trên plateau là ρ/(1+ρ), với ρ là SNR của mẫu baseband.
- Tín hiệu chiếm 64/128 sóng mang (4 kHz) trong baseband 8 kHz. Nếu đường DDC để lọt nhiễu ngoài băng ±2 kHz, ρ của metric thấp hơn SNR trong băng tới 3 dB.
  - Ví dụ: SNR trong băng 8 dB → ρ ≈ 5 dB → E[M] ≈ 0,76, chỉ vừa trên ngưỡng 0,70 của board.
  - Phương sai của |P| với L = 64 ở ρ thấp khá lớn, nên khi E[M] chỉ cao hơn ngưỡng vài phần trăm thì khoảng một nửa số preamble bị bỏ lỡ.
- Như vậy ít nhất một phần của "sàn ~9 dB" là do **ngưỡng quá cao so với ρ**, chứ không phải giới hạn cơ bản của Schmidl–Cox.
- Nhiễu thuần (không có tín hiệu) cho M ≈ 2·√L/(2L) ≈ 0,125 với đuôi rất nhanh. Vì vậy hạ `thr` xuống khoảng 0,45 chưa sinh báo động giả do nhiễu Gauss.
- Nguy cơ thật khi hạ ngưỡng nằm ở chỗ khác:
  1. **Plateau dài ra** do vọng: trên hồ, trễ tới 28 ms = 224 mẫu, lớn hơn CP 32 mẫu. Điểm giữa plateau bị kéo lệch, sai thời điểm.
  2. **Tone và nhiễu tuần hoàn** đi qua được bộ lọc nb.
  3. **Bộ thu bận:** sau khi kích hoạt, `ofdm_sync_sc` xuất trọn 18 symbol (360 ms) và không tìm preamble trong thời gian đó. Một báo động giả có thể làm mất khung thật ngay sau nó.

### 2.2 D0: đo trước, không sửa gì

- **Mô phỏng:**
  - thêm vào `ben_sim` một bảng phân tách nguyên nhân khung lỗi ở mỗi SNR: không phát hiện / phát hiện nhưng thời điểm lệch > CP/2 / thời điểm đúng nhưng CRC sai;
  - quét `thr` ∈ {0,40; 0,45; 0,50; 0,59; 0,70};
  - đo phổ nhiễu sau DDC (`sim/mc` có đường 96 kHz → DDC) để biết ρ của metric so với SNR trong băng.
- **Board** (dùng ngay với rev 3.9, chỉ cần lệnh `t`):
  - phát khung REP2 thử nghiệm (`run_tx`: `S.fec = 'rep2'`, `S.mode = 'test'`) ở biên độ thấp sao cho khoảng 50 % khung đúng với `thr` 180;
  - chạy `g` với `thr` = 180, 150, 128, 115;
  - so sánh số khung đúng, số khung CRC sai (báo động giả hoặc lệch thời điểm) và bộ đếm `detected`.
  - Không cần sửa RTL hay app. Nếu `thr` 128 cho nhiều khung đúng hơn mà không tăng khung sai đáng kể, chỉ cần đổi giá trị mặc định.

### 2.3 D1: hạ `thr` kèm phép thử Q

Ý tưởng: cho phép kích hoạt dễ hơn (`thr` thấp), rồi loại kích hoạt giả thật sớm bằng một phép thử rẻ, trước khi bộ thu bị khóa 360 ms.

**Phép thử Q tại symbol dữ liệu đầu tiên**, tính trong `ofdm_qpsk_demap`, nơi đã quét pilot:

```
Q = |Σp Zp| / Σp |Zp|_1          (8 pilot, Zp = Y·H* tại pilot, kỳ vọng cùng pha +1)
```

- **Khung thật:** H ước lượng từ LTF khớp với pilot, nên các Zp gần cùng pha và Q gần 1. Ở ρ = 3 dB, Q vào khoảng 0,8.
- **Kích hoạt giả:** "LTF" là nhiễu hoặc dữ liệu, H là rác, các Zp có pha ngẫu nhiên, nên Q ≈ 1/√8 ≈ 0,35.
- **Ngưỡng `qthr`** cấu hình được, ví dụ 0,6. Có thể dùng |·|₁ (|re| + |im|) thay cho căn bậc hai.
- **Tài nguyên:** hai bộ cộng tích lũy 24 bit, một phép so sánh có nhân với hằng. Dưới 150 LUT.

**Hành động khi Q < `qthr`:**

- **Mức 1** (rẻ, không đổi `ofdm_sync_sc`):
  - demap bỏ khung, không đẩy vào DMA;
  - tăng một bộ đếm `q_reject`, đọc qua `gpio_stat` để app in ra trong dòng dừng `g`.
  - Bộ thu vẫn bận 360 ms nhưng A53 không phải giải khung rác. Mức này chủ yếu cho số liệu thống kê.
- **Mức 2** (lợi thật):
  - demap gửi xung `abort` về `ofdm_sync_sc`; sync quay về trạng thái tìm kiếm.
  - Sync phải tìm lại từ điểm ngay sau preamble giả, không phải từ mẫu hiện tại. Nếu không, preamble thật nằm trong khoảng đó sẽ bị bỏ qua.
  - `ofdm_sync_sc` có bộ đệm mẫu 2^AW = 2048 mẫu (256 ms), lớn hơn độ trễ từ preamble đến cuối symbol dữ liệu 1 (3 × 160 = 480 mẫu cộng độ trễ FFT/EQ), nên tua lại được.
  - Cần một con trỏ đọc riêng cho metric (hiện có hai bản bộ đệm: metric và output) và logic "tua về `n0 + 2L`".
  - Đây là thay đổi RTL lớn nhất của mục 2. Cần thêm testbench `tb_sync_sc` với kích hoạt giả theo sau là khung thật cách 100 ms.

**Lợi ích ước tính:** 1–3 dB ở sàn phát hiện, tùy kết quả D0. Nếu D0 cho thấy chỉ cần hạ `thr` mà không tăng báo động giả, thì D1 mức 1 là đủ.

### 2.4 D2: tương quan với preamble đã biết

**Ý tưởng:** preamble Schmidl–Cox là QPSK trên các sóng mang chẵn với bit cố định (`P.sc_bits`), nên dạng sóng s[n] (128 mẫu sau CP) đã biết. Bộ lọc phối hợp

```
C(d) = Σ_{n<128} r[d+n]·s*[n]       metric  Mx = |C|² / (Σ|r|² · Σ|s|²)
```

lợi hơn Schmidl–Cox ở ρ thấp vì hai lẽ:

- dùng mẫu sạch thay cho nửa tín hiệu có nhiễu;
- tích lũy kết hợp cả 128 mẫu chứ không chỉ 64.

Lý thuyết cho khoảng 2–3 dB ở vùng ρ = 0–5 dB.

**Nhược điểm:**

- **Nhạy với CFO:** độ quay pha trong 16 ms là 2π·Δf·0,016. Ở Δf = 10 Hz, quay 1 rad, mất khoảng 0,7 dB.
  - Giảm nhẹ: chia s thành 2 nửa 64 mẫu và cộng |C₁|² + |C₂|² không kết hợp. Cách này chịu được tới khoảng 20 Hz.
  - CFO đo được ở bể và hồ là ±0,1–2 Hz.
- **Tốn hơn SC:** mỗi mẫu cần 128 phép nhân phức. Tuy vậy, ở 8 kHz và đồng hồ 100 MHz có 12 500 chu kỳ cho mỗi mẫu.
  - Một DSP48 dùng chung thời gian là đủ, hoặc lượng tử s về ±1 ± j để chỉ cần bộ cộng.
  - Bộ nhớ: dùng lại bộ đệm mẫu của `ofdm_sync_sc`.
  - Mẫu s[n] nằm trong ROM 128 × 2 bit, dạng dấu, mất khoảng 0,5–1 dB so với mẫu đầy đủ, hoặc 128 × 16 bit trong một BRAM18.

**Cách dùng đề xuất:** dùng D2 làm bước xác nhận và tinh chỉnh, không thay SC.

1. SC với `thr` thấp (D1) đưa ra ứng viên d₀ và CFO φ.
2. Tính C(d) trên cửa sổ d₀ ± 64 với r đã quay −φ, để loại ảnh hưởng của CFO.
3. **Xác nhận:** Mx(d̂) ≥ `xthr`, nếu không thì abort như D1 mức 2.
4. **Thời điểm:** chọn d̂ là đường đến **đầu tiên** có |C|² ≥ 0,5·max, thay cho điểm giữa plateau. Trên kênh vọng dài, cách này ổn định hơn và giảm ISI do FFT đặt muộn.

**Tài nguyên:** khoảng 1 DSP, 1 BRAM18, 300–500 LUT, cộng một state machine điều khiển.

**Lợi ích ước tính:**

- 2–3 dB ở sàn phát hiện, chồng thêm lên D1 nếu D1 chưa hết phần do ngưỡng.
- Thời điểm tốt hơn trên hồ. Phần này chưa lượng hóa được; cần đo bằng `ben_sim` với phép phân tách nguyên nhân của D0.

**Mô hình:** thêm `opt.xcorr` vào `ofdm_rx_ref`, chạy trên `ben_sim` trước khi viết RTL.

### 2.5 D3: preamble lặp ×2

- **TX:** phát hai symbol preamble Schmidl–Cox liền nhau, có thể bỏ CP giữa hai symbol. Khung dài thêm 160 mẫu (20 ms, +5,6 %).
- **RX:** cộng P của hai lần lặp (L hiệu dụng 128) hoặc dùng lag 128. ρ của metric tăng khoảng 3 dB (khoảng 2 dB ở ρ thấp do phần nhiễu × nhiễu). Ước lượng CFO cũng tốt hơn.
- **Chi phí:**
  - đổi định dạng khung, cần một loại khung mới hoặc bit cấu hình;
  - `ofdm_sync_sc` phải bỏ qua symbol thứ hai;
  - khung cũ (1 preamble) vẫn được phát hiện nếu sync chấp nhận cả hai.
  - Thay đổi đụng tới cả TX, sync, `P.frame_syms`, `make_probe` và các công cụ đo.
- **Kết luận:** chỉ làm nếu sau D0–D2 sàn vẫn cao hơn mục tiêu. D1 và D2 không đổi khung và giữ tương thích hoàn toàn.

### 2.6 Lộ trình phát hiện khung

1. **D0** (ngay, chỉ mô phỏng và lệnh `t`): biết sàn do ngưỡng chiếm bao nhiêu và nguyên nhân khung lỗi.
2. Đổi `thr` mặc định nếu D0 cho thấy có lợi. Chỉ cần sửa một hằng số trong app.
3. **D1 mức 1** (Q, bộ đếm `q_reject`), làm cùng đợt bitstream với đường mềm (mục 1). Chung một lần build.
4. **D2 xác nhận và thời điểm, kèm D1 mức 2 (abort):** đợt bitstream sau, có mô hình trong `ofdm_rx_ref` trước.
5. **D3** chỉ khi cần.

---

## 3. Kế hoạch triển khai chung

| Bước | Nội dung | Sửa | Kiểm thử |
|---|---|---|---|
| 3a | D0 trên mô phỏng và board; quét `SOFT_SH` và S0q/R2sq | `ben_sim`, `ofdm_rx_ref` (opt.soft, opt.thr) | bảng ngưỡng mới |
| 3b | RTL: `soft_en` (bit 7), `SOFT_SH` (rmin[31:28]), `psh_frame`, Q và `q_reject` | `ofdm_qpsk_demap`, `gpio_stat` | `tb_qpsk_demap` bit-exact so với `sim/mc`; `tb_chain` hai chế độ |
| 3c | App rev 4.0: nhận 1792 byte, Viterbi mềm FEC/REP2, lệnh `o`, in `soft`, `q_reject` | `ofdm33_app.c`, `app_parse_line`, GUI | bit-exact C/MATLAB như `test_rep2`; đo thời gian giải |
| 3d | Bể: so sánh cứng/mềm ở cùng biên độ, quét thr | — | FER theo biên độ |
| 3e | D2 + abort | `ofdm_sync_sc` + khối xcorr | `tb_sync_sc` với kích hoạt giả |

**Rủi ro tổng hợp:**

1. Lượng tử và thang λ (mục 1.7).
2. Thời gian Viterbi mềm trên A53 ở -O0.
3. Tương thích app/bitstream: bit 7 = 0 mặc định; app tự nhận biết qua kích thước DMA.
4. Logic tua lại bộ đệm của abort (D1 mức 2), là phần RTL khó nhất.
5. Nhiễu xung trên kênh thật làm hại giá trị mềm.
6. Lợi ích của D1/D2 mới chỉ là ước tính lý thuyết, D0 phải xác nhận trước khi đầu tư RTL.

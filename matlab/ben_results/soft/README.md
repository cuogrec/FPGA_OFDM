# Giai đoạn 3, pha A: giá trị mềm 8 bit (S0q, R2sq)

Ngày 18–19/12/2026, nhánh `soft` (từ tag `datn-2026-12`). Theo `docs/CLAUDE_TASK_SOFT.md` (bản 18/12), pha A, và `docs/ben_soft_design.md` mục 1.
Chưa sửa RTL, bitstream hay app.

## File

| File | Nội dung |
|---|---|
| `sim/mc/soft_model.py` | Mô hình bit-exact λ của `ofdm_qpsk_demap` khi `soft_en = 1` (4 biến thể của phép dịch, xem dưới), đóng gói word/TLAST. Chuẩn cho `tb_qpsk_demap` ở pha B. |
| `sim/mc/soft_selftest.py` | Tự kiểm: 21 khung (mức ADC −6 dBFS và mức như board, \|bb\| 6–55 LSB) × 4 biến thể × SOFT_SH 8/12/16/20. Ghi `results/soft_selftest.txt` và `results/soft_vectors.mat`. |
| `matlab/ofdm_soft_q.m` | Bản MATLAB của cùng chuỗi eq_ctrl → cmpy → demap → λ từ đầu ra FFT nguyên. `ofdm_soft_q('check')` so với `soft_vectors.mat`. |
| `matlab/ben_sim.m` | Thêm phương án S0q/R2sq (và biến thể `f`, `d`, `k<k>`, `_s<SOFT_SH>`), nhiễu xung (`opt.impulse`), `ben_sim('lamstats')`, `ben_sim('dumps')`, `ben_sim('softreport')`. Các phương án cũ không đổi (`ben_sim('check')` PASS). |
| `matlab/soft_phaseA.m` | Đúng các lần chạy cho ra số liệu ở đây. |
| `ls_<kênh>/lamstats.csv` | Phân bố \|λ\| theo kênh, mức tín hiệu, SNR, biến thể, SOFT_SH. |
| `ben_*_real.mat`, `results_soft.md`, `thresholds_soft.csv` | FER và bảng ngưỡng. Vòng 1 (không hậu tố), vòng 2 (`_r2`), vòng 3 (`_fin`, nhiều khung hơn, dùng cho kết luận). |
| `dumps_soft.csv` | Dump I/Q thật 06–07/12 giải bằng cứng / mềm float / mềm 8 bit. |
| `run_*.log`, `lamstats_*.log` | Log MATLAB của từng lần chạy. |

## Kiểm chứng mô hình

- `soft_selftest.py`: **PASS** trên 37 632 bit kênh. Bit dấu λ trùng 100 % bit cứng của `ref_model.demap_model`. Byte n của word mềm đúng là λ[n] (n = 112·s + 2·i + q). Đúng 448 word mỗi khung, TLAST chỉ ở word cuối. Bit cứng không đổi.
- `ofdm_soft_q('check')`: **PASS**, 336/336 tổ hợp (khung × biến thể × SOFT_SH) trùng từng byte với Python. `LTF_BITS` của RTL trùng `P.ltf`.
- Trong `ben_sim`, đầu ra FFT nguyên được dựng như `sim/mc`: cắt ±8191, quay CORDIC làm tròn xuống, FFT không chia rồi làm tròn. FFT/CORDIC là xấp xỉ (lệch IP ≤ 1 LSB); từ eq_ctrl trở đi là bit-exact.

## Phát hiện chính: công thức 1.2 của thiết kế phụ thuộc mức tín hiệu

Thiết kế 1.2 dùng `sh = psh + SOFT_SH`, với psh = max(m − 12, 0) và m = msb(max |Z pilot|).

- psh chỉ chuẩn hóa thang khi |Z pilot| ≥ 2^13.
- Ở mức tín hiệu thật trên board, eq_ctrl có sh = 0, m chỉ 7–11, nên psh = 0 suốt:
  - dump bể 07/12: \|bb\| rms 30–44 LSB, m ≈ 11;
  - dump hồ 06/12: \|bb\| rms 18–21 LSB, m 7–8.
- Khi psh = 0, D = Z·C* tăng theo mức⁴. SOFT_SH cố định chỉ đúng cho một mức tín hiệu. Ví dụ ở 8 dB, kênh ho (`lamstats`, biến thể 'sym', SOFT_SH 15):

| \|bb\| rms | λ trung vị |
|---|---|
| 15 LSB | 1 |
| 45 LSB | 8 |
| 135 LSB | 73 |

- Cũng biến thể 'sym', đặt SOFT_SH tối ưu cho 45 LSB (`R2sqd`, `S0qd`) rồi chạy ở 15 LSB (`ben_be_lsb15_real`): R2 kém R2s float 1,5 dB (10,7 so với 9,2 dB); S0 không giải được (> 25 dB).

**Đề xuất: chuẩn hóa theo m, chốt theo khung ('nrmf').**

```
sh = max(0, 2*m_f - psh + SS - 24)      m_f = m của symbol dữ liệu đầu khung, psh vẫn theo symbol (C không đổi)
```

- Khi m ≥ 12, công thức này chính là `psh + SS` của thiết kế. Khi m < 12, nó tiếp tục chuẩn hóa: λ ∝ D / pmax².
- Bảng `lamstats` gần như không đổi giữa 15, 45 và 135 LSB.
- Trong RTL chỉ thêm một thanh ghi m_f 5 bit, bộ cộng/trừ và kẹp ≥ 0. m đã có sẵn (`msb(pmax)`).
- C vẫn tính bằng psh theo symbol, nên bit dấu luôn trùng chế độ cứng, kể cả khi pilot thay đổi trong khung.

**Lệch nhỏ trong tài liệu thiết kế (mục 1.3):** khi psh nhảy 1 giữa hai symbol, thang λ nhảy 4 lần (12 dB), không phải 2 lần, vì C cũng bị dịch psh. Biến thể 'frame' bù đúng phần này: `sh = 2*psh_f − psh + SS`.

## Chọn SOFT_SH

Tiêu chí của nhiệm vụ: dưới 1 % bão hòa ở 16 dB trên kênh be, và λ điển hình ở 8 dB ≥ 8 LSB. **Với λ tuyến tính theo D thì không đạt được đồng thời trên be.** Ở be, 'nrmf', 45 LSB:

| SOFT_SH | Bão hòa ở 16 dB | Trung vị ở 8 dB |
|---|---|---|
| 15 | 27 % | 11 |
| 18 | 2 % | 1 |
| 19 | 0 % | 1 |

Lý do: dải động của D trên kênh có hố khoảng |H|⁴, đúng rủi ro đã nêu ở 1.7.3. Vì vậy tôi chọn SOFT_SH theo tiêu chí quyết định là FER (lệch ≤ 0,3 dB so với float).

- SOFT_SH lớn (18–20) làm λ của sóng mang yếu về 0. Hỏng nhiều nhất là S0, vì không có bản lặp để bù: S0q_s20 không đạt FER 1 % trên be, ho, ho_var.
- SOFT_SH nhỏ (14–16) làm bão hòa sóng mang mạnh. Việc này gần như vô hại, vì các bit đó vốn tin cậy, và còn tự đóng vai trò kẹp nhiễu xung.
- **Chọn: biến thể 'nrmf', SOFT_SH = 16.** Ở mức này λ bão hòa 20–75 % ở 16 dB, trung vị ở 8 dB là 5 (be) đến 108 (awgn).
- Không chọn phương án nén λ = sign·√|D| hay chuẩn hóa theo msb(|C|): bản tuyến tính đã đạt ≤ 0,3 dB ở mức tín hiệu như board.

**Giá trị mặc định cho app và mã hóa thanh ghi.** SS = 16 không vừa 4 bit (0–15). Đề xuất cho pha B: hằng số trong RTL là 20 thay cho 24, tức `sh = max(0, 2*m_f − psh + SOFT_SH − 20)`.

- Trường 4 bit SOFT_SH = SS − 4 cho dải SS từ 4 đến 19, phủ hết vùng hữu ích 12–20.
- **Mặc định cho app: SOFT_SH = 12** (tương đương SS 16 trong bảng).

## Kết quả FER (vòng 3, đồng bộ thật)

SNR cần cho FER ≤ 1 % (dB). Mỗi điểm SNR 400–1000 khung; mọi phương án dùng chung kênh và nhiễu, nên độ chênh giữa các cột chính xác hơn nhiều so với giá trị tuyệt đối (±0,5 dB). \|bb\| rms 45 LSB trừ dòng cuối. R2sq = 'nrmf' SOFT_SH 16; S0q tương tự.

| Kênh | R2h (rev 3.9) | R2s float | **R2sq** | R2sq − R2s | S0 float | **S0q** | S0q − S0 |
|---|---|---|---|---|---|---|---|
| awgn | 8,95 | 8,85 | 8,81 | −0,04 | 9,80 | 9,96 | +0,16 |
| be | 11,83 | 9,28 | 9,26 | −0,02 | 14,33 | 14,37 | +0,04 |
| ho | 9,96 | 9,20 | 9,18 | −0,02 | 13,08 | 13,23 | +0,15 |
| ho_var | 10,37 | 9,47 | 9,46 | −0,01 | 15,00 | 14,63 | −0,37 |
| be, \|bb\| 15 LSB | 11,94 | 9,28 | 9,16 | −0,12 | 14,31 | 14,69 | +0,38 |

- **R2sq:** đạt trên mọi kênh, không mất gì so với float. Lợi so với R2h là 0,1 dB (awgn), 0,8 dB (ho), 0,9 dB (ho_var), **2,6 dB (be)**.
- **S0q:** đạt ở 45 LSB (≤ 0,16 dB). Ở 15 LSB lệch 0,38 dB, hơi quá ngưỡng 0,3 dB.
  - Phần lệch này gần như không đổi khi đổi SOFT_SH: 14 / 15 / 16 cho 14,70 / 14,70 / 14,69.
  - Vì vậy nó đến từ lượng tử trước bộ demap ở mức thấp (eq_ctrl sh = 0, phép cắt `>> 9` của cmpy), chứ không đến từ định dạng λ.
  - REP2 không bị ảnh hưởng.
- **SOFT_SH 15 so với 16:** R2 như nhau (±0,1 dB). S0q_s15 kém hơn trên awgn (+0,50 dB), nên chọn 16.
- **Cần `psh_frame` (m_f chốt theo khung):** với S0 thì có. Cùng SOFT_SH 16, vòng 2:

| Kênh | 'nrm' theo symbol | 'nrmf' theo khung |
|---|---|---|
| ho | 14,09 | 13,63 |
| ho_var | 14,50 | 14,00 |
| awgn (vòng 1, SOFT_SH 18) | 10,4 | 9,9 |

  Với R2 thì không khác (≤ 0,05 dB). Lý do: pmax của từng symbol dao động theo nhiễu, nên chuẩn hóa theo từng symbol làm lệch trọng số giữa các symbol.
- Bảng đầy đủ (vòng 1–3, mọi biến thể, FER 10 %): `results_soft.md`.

## Nhiễu xung (mục 4)

- Kịch bản: 1–3 xung mỗi khung, mỗi xung 2–6 ms, nhiễu Gauss phức 10–20 dB trên nền nhiễu, cộng vào băng gốc trước lượng tử.
- Ở FER 1 %, mọi phương án đều > 18 dB trên be, nên so ở FER 10 % (dB) và ở FER 1 % trên ho (vòng 2).

| | R2h | R2s float | R2sq SS 15 | R2sq kẹp k3 | k4 | k6 |
|---|---|---|---|---|---|---|
| be xung, FER 10 % (vòng 3) | 14,39 | 13,98 | 13,11 | — | 13,03 | — |
| be xung, FER 10 % (vòng 2) | 14,14 | 13,72 | 12,69 | 12,69 | 12,66 | 12,66 |
| ho xung, FER 1 % (vòng 2) | > 18 | 17,46 | 18,00 | 17,61 | 17,61 | 18,00 |
| be xung, FER 1 % (vòng 1, SS 18) | > 25 | > 25 | > 25 | 16,8 | 16,8 | 16,9 |

- Mềm 8 bit vẫn hơn cứng khi có xung: R2sq lợi 1,3 dB so với R2h trên be ở FER 10 %. Bão hòa 8 bit còn làm R2sq tốt hơn cả R2s float (λ float của xung không bị chặn).
- Kẹp theo trung vị (λ ≤ k·median|λ| của khung, chạy trên A53):
  - ở SOFT_SH 15–16, lợi 0–0,4 dB (bão hòa 8 bit đã kẹp phần lớn);
  - ở SOFT_SH 18 (bão hòa ít) thì là chênh lệch giữa "không giải được" và 16,8 dB;
  - **khi không có xung không mất gì**: vòng 3, R2sqk4 so với R2sq: awgn 8,85 = 8,85; be 9,07 so với 9,19; ho, ho_var bằng nhau.
- **Kết luận: bật mặc định, k = 4.** Không tốn gì và chắn được trường hợp SOFT_SH lớn hoặc xung mạnh. Nên để cấu hình được (k = 0 thì tắt).

## Dữ liệu thật (mục 5)

- Các phiên 09/12 (`gui_20261209_*`) chỉ có `frames.csv` và `uart.log`, **không có dump I/Q**, nên không so được R2h với R2sq trên dữ liệu REP2 thật.
- Thay vào đó, tôi chạy 10 dump I/Q có sẵn qua đường mềm (`dumps_soft.csv`, khung FEC, không có khung REP2):
  - **bể 07/12** (4 dump, 50 khung, \|bb\| 30–44 LSB): B0, S0, S0q, S0qf đều giải đúng 50/50 khung (SNR cao, không phân biệt được);
  - **hồ 06/12** (6 dump, 5 khung phát hiện được, \|bb\| 18–21 LSB): B0 đúng 0/5. S0 float, S0q và S0qf (SOFT_SH 15, 'nrm' / 'nrmf') đều đúng 1/5. Bản 'sym' của thiết kế (S0qd) đúng 0/5.
- Đây là bằng chứng nhỏ, một khung, nhưng cùng chiều với mô phỏng.
- Số liệu này cũng xác nhận mức \|bb\| 18–44 LSB và m 7–11 dùng ở trên.

## Ghi chú cho pha B

- **`rmin[31:28]` không chắc còn trống.**
  - `rmin_sat()` của app cho phép tới 0xFFFFFFFF; AGC nhân rmin ×4 theo mỗi bước gain.
  - `runs.csv` có một lần chạy 09/11 với rmin = 2^30.
  - Nếu dùng `rmin[31:28]` cho SOFT_SH thì `ofdm_sync_sc` phải so với `rmin[27:0]`, và app rev 3.9 đặt rmin ≥ 2^28 sẽ đổi ngưỡng. Cần kiểm trước khi chốt phương án (a) của 1.4, hoặc dùng phương án (b): hằng số SOFT_SH = 12 trong RTL.
- Phép dịch ở 'nrmf' cần dải 0–47 và kẹp ≥ 0 (`soft_model.py` kẹp ở 47). Ở mức như board (m 7–11, psh 0), SOFT_SH 16 cho sh = 2·m_f − 8 ≈ 6–14.

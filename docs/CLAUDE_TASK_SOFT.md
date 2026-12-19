# CLAUDE_TASK_SOFT – Giai đoạn 3: đường giá trị mềm + Viterbi mềm (app rev 4.0)

Repo: `C:\Users\npcuo\Documents\ofdm33`. Trả lời bằng tiếng Việt.
Tạo nhánh mới **`soft`** từ tag **`datn-2026-12`** (main đã gồm `ben`, `xsim2` và bitstream rev 4 có `nb_off` + `ltf_rep`). Commit theo từng pha, **không push, không merge** cho tới khi người dùng duyệt.

> **Cập nhật 18/12/2026 (sau khi nộp quyển):** kế hoạch viết ngày 09/12 trên nền `ben`. Từ đó đến nay đã thêm bitstream **rev 4** (`nb_off` bit 27, `ltf` bits [31:28] của gpio_cfg kênh 1) và app rev 3.9 trên `C:\vitis_ws3` (platform `ofdm33_plat_r4`). Bản rev 4 + app 3.9 là bản **demo khi bảo vệ – tuyệt đối không ghi đè** (bit/xsa/platform/workspace). Bản mới đặt tên **rev 5**, workspace Vitis mới (ví dụ `C:\vitis_ws5`). Mọi chỗ dưới đây nhắc `C:\vitis_ws2` hiểu là "không đụng `C:\vitis_ws2` và `C:\vitis_ws3`".
> Trước khi làm pha B: kiểm lại gpio_cfg kênh 1 – bit 7 vẫn trống – và cách `rmin` (kênh 2) nối vào `ofdm_sync_sc` sau rev 4.

## Quyết định sau pha A (người dùng duyệt 19/12/2026)

Các quyết định dưới đây **thay cho** chỗ tương ứng trong các pha B–D bên dưới (chỗ nào mâu thuẫn thì theo mục này):

1. **Công thức λ: 'nrmf'** như pha A: `λ = sat8(d >>> sh)`, `sh = max(0, 2·m_f − psh + SOFT_SH − 24)` (kẹp trên 47), `m_f` = msb(max |Z pilot|) chốt ở symbol dữ liệu đầu khung; C vẫn dùng `psh` theo symbol (bit cứng không đổi). `docs/ben_soft_design.md` mục 1.3 sửa cho khớp (thang λ nhảy 4 lần khi `psh` đổi; công thức nrmf).
2. **SOFT_SH: phương án (b)** – tham số Verilog `SOFT_SH = 16` trong `ofdm_qpsk_demap` (parameter, không đưa ra thanh ghi). **Không dùng `rmin[31:28]`**; `rmin` giữ đủ 32 bit, không sửa đường nối `rmin → ofdm_sync_sc`. Bỏ trong app các lệnh/trường SOFT_SH (`ssh`, lệnh `k`) ở pha C.
3. **`soft_en` = gpio_cfg kênh 1 bit 7** (đã kiểm: bit 7 vẫn trống trên main sau rev 4; app 3.9 luôn ghi 0). `soft_en = 0`: hành vi giống hệt rev 4, bit-exact.
4. **Báo phiên bản:** thêm cách cho app nhận biết PL có soft (bit hằng trong `gpio_stat` hoặc thanh ghi sẵn có), ghi rõ đã dùng gì. → Pha B dùng: **bit 15 của gpio_stat kênh 2 (số khung demap) bị đảo khi `soft_en = 1`** (chỉ có ở bitstream rev 5). App 4.0 ghi bit 7 = 0 rồi 1, đọc gpio_stat kênh 2 sau mỗi lần ghi: nếu chỉ bit 15 khác nhau thì PL có soft; khi soft bật, số khung demap = `(ch2 ^ 0x8000) & 0xFFFF`. Với `soft_en = 0` (app 3.9) thanh ghi y như rev 4.
5. **D1 (phép thử Q / `q_reject`): KHÔNG làm** lần này.
6. **Testbench:** `tb_qpsk_demap` so từng byte với `sim/mc/results/soft_vectors.mat`, gồm cả hai mức |bb| 45 và 15 LSB. `tb_chain` chạy cả hai chế độ; bit dấu ở chế độ mềm trùng 100 % bit cứng. Toàn bộ testbench cũ phải PASS.
7. **Build bitstream rev 5** ra thư mục riêng; không ghi đè `vivado/ofdm33_rx` của rev 4, `C:\vitis_ws2`, `C:\vitis_ws3`. Báo tài nguyên (LUT/FF/DSP/BRAM) và WNS so với rev 4 (LUT 11 889, FF 12 537, BRAM 22, DSP 49, WNS 2,752 ns).
8. Sau khi commit pha B: `git push origin soft` (chỉ nhánh soft, không merge, không đụng main hay tag `datn-2026-12`).

Tài liệu thiết kế gốc: **`docs/ben_soft_design.md`** mục 1 (đường mềm). Làm đúng theo đó, chỗ nào lệch phải nói rõ lý do.
Phạm vi lần này: **chỉ mục 1 (S0/R2s)**. Mục 2 (D1 abort, D2 xcorr, D3) **chưa làm**. Riêng D1 mức 1 (phép thử Q + bộ đếm `q_reject`, không abort) là **tùy chọn** ở pha B – chỉ làm nếu không làm phức tạp thêm timing/kiểm thử; nếu làm thì mặc định tắt và tách commit.

## Vì sao làm (số đo thật 09/12, `docs/MEAS_20261209_REP2.md`)
- REP2 cứng (rev 3.9) ở bể không ampli: A = 0,3 → 148/150 đúng (BER kênh 9,3 %); A = 0,2 → 23/150 (BER kênh 20,6 %).
- Ở A = 0,2 vẫn phát hiện đủ 150/150 khung → giới hạn là **giải mã**, không phải phát hiện. Khung đúng có 197–321 cặp bị xóa / 896, khung hỏng 245–493.
- Mô phỏng (`ben_results`): R2s lợi thêm 1,6–3,0 dB so với R2h (đồng bộ thật); S0 lợi 3,3–4,5 dB so với B0. Mục tiêu: A = 0,2 lên mức ≥ 90 % khung đúng.

## Ràng buộc chung
- **Tương thích hai chiều bắt buộc:**
  - Bitstream mới + app rev 3.9: `soft_en = 0` (bit 7 = 0; ~~rmin < 2^28~~ – sau pha A rmin không bị đụng) → xuất bit cứng y như cũ, 224 byte/khung.
  - App rev 4.0 + bitstream cũ: app phát hiện qua số byte DMA nhận được (`got`) hoặc thanh ghi phiên bản, tự về chế độ cứng, in cảnh báo một lần.
- Không đổi khung TX, không đổi `run_tx.m` (giá trị mềm chỉ là chuyện bộ thu). Không commit `matlab/run_tx.m` (đang có sửa riêng của người dùng).
- Không ghi đè workspace Vitis `C:\vitis_ws2`, `C:\vitis_ws3` hay bitstream/platform rev 4 đang dùng. Build ra thư mục riêng; người dùng tự copy/nạp.
- Dòng in UART giữ định dạng rev 3.9 (GUI, `rx_log`, `test_ho` đọc được); chỉ thêm trường/tag như mô tả dưới.
- Mỗi pha xong: **dừng, báo cáo**, chờ người dùng duyệt rồi mới sang pha sau.

---

## Pha A – Mô phỏng và mô hình bit-exact (chưa đụng RTL/app)

1. **Mô hình λ bit-exact** trong `sim/mc` (đã có mô hình bit-exact của chuỗi): thêm `dre`/`dim` 41 bit và `λ = sat8(d >>> (psh + SOFT_SH))`, bão hòa [−127, +127], dấu như bit cứng (λ < 0 ⇔ bit 1). Có hai biến thể `psh` theo symbol và `psh_frame` (chốt từ symbol dữ liệu đầu tiên của khung).
2. **Quét `SOFT_SH`** trên awgn, be, ho, ho_var, SNR 6–16 dB: phân bố |λ|, tỉ lệ bão hòa. Chọn `SOFT_SH` sao cho < 1 % bão hòa ở 16 dB kênh be và giá trị điển hình ở 8 dB ≥ 8 LSB. Báo giá trị đề xuất + giá trị mặc định cho app.
3. **`ben_sim` thêm S0q và R2sq** (λ 8 bit, cả `psh` theo symbol lẫn `psh_frame`). Chấp nhận: lệch ≤ 0,3 dB so với S0/R2s float ở FER 1 %. Nếu lệch quá: thử λ = sign·√|D| hoặc chuẩn hóa theo `msb(|C|)` như thiết kế mục 1.7.3, báo phương án chọn.
4. **Nhiễu xung:** thêm vào `ben_sim` một kịch bản xung (ví dụ 1–3 xung/khung, mỗi xung vài ms, biên độ 10–20 dB trên nền) để so R2h vs R2sq. Thử thêm kẹp λ trên A53 theo trung vị |λ| của khung (λ ≤ k·median, k ∈ {3, 4, 6}); báo có nên bật mặc định hay không.
5. **Kiểm với dữ liệu thật 09/12:** không có giá trị mềm trên board nên chỉ kiểm được bit cứng; nếu có dump `raw.bin`/`dump` (I/Q sau DDC) trong các phiên `gui_2026120*` thì chạy qua mô hình bit-exact để lấy λ, giải R2h vs R2sq, so số khung đúng. Không có thì ghi rõ.

Kết quả lưu `matlab/ben_results/soft/` + `README.md`. Commit: `soft: phase A – bit-exact lambda model, SOFT_SH sweep, S0q/R2sq sim`.
**Dừng, báo cáo bảng: SNR cần cho FER ≤ 1 % của R2h / R2s float / R2sq / S0q trên từng kênh, SOFT_SH chọn, có cần psh_frame không, kết luận kẹp xung.**

---

## Pha B – RTL `ofdm_qpsk_demap` + testbench + bitstream

Theo `ben_soft_design.md` mục 1.2–1.4:

1. **Cấu hình:** `gpio_cfg` kênh 1 bit 7 = `soft_en`; ~~`SOFT_SH` 4 bit = `rmin[31:28]` (gpio_cfg kênh 2). `ofdm_sync_sc` phải dùng `rmin[27:0]` (kiểm và sửa chỗ nối nếu đang dùng đủ 32 bit).~~ → sau pha A: `SOFT_SH` là parameter Verilog (= 16), rmin giữ 32 bit (mục "Quyết định sau pha A", 2).
2. **Demap:** `soft_en = 0` giữ nguyên hoàn toàn. `soft_en = 1`: λI/λQ 8 bit, đóng gói `{λQ(f2), λI(f2), λQ(f1), λI(f1)}`, 28 word/symbol, 448 word/khung, TLAST ở word cuối. Chỉ số byte n = 112·s + 2·i + q trùng chỉ số bit cứng. `psh_frame` ở chế độ mềm (nếu pha A kết luận cần).
3. **Phiên bản:** thêm cách cho app biết PL có `soft_en` (ví dụ một bit/hằng trong `gpio_stat` hoặc thanh ghi phiên bản sẵn có). Ghi rõ đã dùng gì.
4. **Testbench:**
   - `tb_qpsk_demap`: chế độ mềm so từng byte với mô hình bit-exact pha A.
   - `tb_chain`: chạy cả hai chế độ; bit dấu chế độ mềm phải trùng 100 % bit cứng chế độ cứng.
   - Chạy lại toàn bộ testbench cũ, phải pass như trước.
5. **(Tùy chọn) D1 mức 1:** Q = |Σ Zp| / Σ |Zp|₁ trên 8 pilot ở symbol dữ liệu đầu; `qthr` cấu hình; Q < qthr thì bỏ khung khỏi DMA và tăng `q_reject` (đọc qua `gpio_stat`). Mặc định **tắt** (`qthr = 0`). Commit riêng.
6. **Build bitstream** bằng Vivado batch nếu có sẵn trên máy (tcl hiện có `tcl/ofdm33_rx_bd.tcl`), ra thư mục mới (ví dụ `build_soft/`), không ghi đè bitstream đang dùng. Báo utilization (LUT/FF/DSP/BRAM) và WNS. Nếu không chạy được Vivado batch: dừng ở testbench, liệt kê từng bước để người dùng tự build, export XSA và cập nhật platform.

Commit: `soft: phase B – demap soft_en 8-bit lambda output, tb bit-exact` (+ `soft: optional Q test / q_reject` nếu làm).
**Dừng, báo cáo:** kết quả testbench, tài nguyên/timing, đường dẫn bitstream/XSA, các bước người dùng phải làm trong Vitis.

---

## Pha C – App rev 4.0 (A53)

Theo `ben_soft_design.md` mục 1.5, sửa `sw/ofdm33_app.c`:

1. **Nhận khung:** `FRAME_SOFT_BYTES = 1792`, `bits_buf` đủ chỗ (giữ hệ số ×4), `dma_arm` theo chế độ, kiểm `got` theo chế độ. App mới + bitstream cũ → tự về cứng (mục ràng buộc).
2. **Khử trắng mềm:** bit PN9 = 1 thì λ[n] = −λ[n]. Bit cứng h[n] = (λ[n] < 0) để chạy lại toàn bộ đường cũ (`frame_try` 0/1/2) làm dự phòng.
3. **Viterbi mềm** dùng chung lưới K = 7 hiện có: metric tương quan cực đại hóa, pm int32 (không cần chuẩn hóa), quy tắc hòa giữ nhánh từ s0 như `fec_decode`.
   - FEC (S0): 1792 λ khử xen kẽ → 896 bước.
   - REP2 (R2s): λk = λ[pos1] + λ[pos2] (int16, MRC) → 448 bước.
   - Không mã: quyết định cứng như cũ.
   - Kẹp xung theo trung vị (nếu pha A khuyên): cấu hình được, mặc định theo kết luận pha A.
4. **Thứ tự thử:** mềm của loại `expect` trước → các loại khác (mềm trước, cứng nếu mềm sai CRC). Có cờ biên dịch để bỏ bước thử cứng nếu thiếu thời gian.
5. **Thời gian:** đo bằng XTime mỗi lần giải và tổng mỗi khung; in trong dòng dừng `g` (trung bình/lớn nhất, ms). Nếu tổng > 100 ms thì bật `__attribute__((optimize("O2")))` cho riêng khối FEC.
6. **Lệnh và dòng in:**
   - Lệnh mới `o`: soft on/off (bật/tắt `soft_en`); `s` thêm `soft 0|1`. → **rev 4.0 dùng phím `S`** (`o` đã là toffs từ rev 2, giữ nguyên) và `K` = bật/tắt kẹp; `s` in `soft 0|1  clamp 0|1  pl 5|4`. (Sau pha A: **bỏ** `ssh <SOFT_SH>` và lệnh đặt `SOFT_SH` `k <0..15>` – SOFT_SH là hằng trong RTL; lệnh `r` ghi rmin đủ 32 bit như rev 3.9.)
   - Mặc định sau khi nạp: **soft 1** nếu PL hỗ trợ (phát hiện bằng bit 15 gpio_stat kênh 2, mục "Quyết định sau pha A", 4).
   - Dòng `F` giữ 9 trường như rev 3.9. Ở chế độ mềm REP2, trường 9 = số λk sau cộng có |λk| ≤ 2 (độ tin thấp, tương đương "xóa mềm") – ghi rõ định nghĩa trong changelog. `fixed` = số bit dấu khác từ mã mã hóa lại.
   - Khung giải bằng đường mềm thêm tag `  soft`; giải bằng dự phòng cứng thêm `  hard`.
   - Dòng dừng `g` thêm: số khung giải bằng mềm / cứng, thời gian giải, `q_reject` (nếu có).
   - Help/banner in `app rev 4.0`.
7. **Kiểm thử bit-exact C/MATLAB** (→ `matlab/test_soft_dec.m` + mô hình `ofdm_soft_decode.m`, kết quả `docs/build_rev5/test_soft_dec.txt`) như `test_rep2.m`: trích khối Viterbi mềm (`FEC_BEGIN..FEC_END`), so với MATLAB trên λ từ mô hình pha A cho cả S0 và R2s, nhiều SNR; phải trùng từng bit.
8. Biên dịch app (như lần rev 3.8/3.9, ra ELF riêng, không ghi đè `C:\vitis_ws2`). Ghi changelog rev 4.0.

Commit: `app rev 4.0: soft Viterbi (S0, R2s), soft_en command, decode timing`.
**Dừng, báo cáo:** kết quả bit-exact, ước tính/đo thời gian, các bước người dùng copy source/ELF và nạp.

---

## Pha D – Công cụ MATLAB

1. `app_parse_line`, `app_rev_detect` (nhận `app rev 4.0`, `soft 1`), `ofdm33_gui` (hiện chế độ soft, tag soft/hard, thời gian giải; nút/ô bật soft – không có ô SOFT_SH sau pha A; preset không đổi soft/loại khung).
2. `rx_log`, `test_ho`: đọc được dòng rev 4.0; `test_ho` thêm `T.soft = true` và ghi chế độ vào metadata/`h3_summary.csv`; H3 có thể chạy `T.h3_modes = {'rep2','fec'}` với soft bật.
3. `ofdm_decode_dma` nhận dump 1792 byte/khung; `ofdm_rx_ref` thêm `opt.soft = 8`.
4. Chạy lại log rev 3.9 qua GUI/parser: vẫn đúng như trước (không hồi quy).

Commit: `tools: rev 4.0 soft mode in parser, GUI, test_ho, decode_dma`.

> **Đã làm (19/12):**
> - Kiểm thử tự động `matlab/test_soft_tools.m`: parser/rev trên log rev 4.0 tổng hợp, `ofdm_decode_dma` 1792/224 byte, `ofdm_rx_ref` `opt.soft`, phát lại GUI cho log 4.0 và 3.9 – tất cả PASS.
> - Hồi quy:
>   - parser cũ so với mới trên 229 file log `data/` (1,37 triệu dòng): 0 dòng khác;
>   - GUI cũ so với mới trên 8 `uart.log` của `data/gui_*`: `frames.csv` và bộ đếm giống hệt.
> - `test_ho` chạy khô với soft: PASS. Nếu `h3_summary.csv` đã có header cũ thì ghi sang `h3_summary_v2.csv`.
> - Mô hình FFT lượng tử tách thành `ofdm_fftq.m`, dùng chung cho `ben_sim` và `ofdm_rx_ref` (`test_soft_dec` cho kết quả trùng từng dòng sau khi tách).
> - Kế hoạch bể: `docs/TEST_SOFT.md` + `matlab/test_soft.m`, có `T.dry_run`.

---

## Kế hoạch thử ở bể (viết vào `docs/TEST_SOFT.md` để người dùng làm)
- Cùng cấu hình 09/12 và 17/12: không ampli, Focusrite max, cắt đỉnh 7 dB, gain 4, thr 180, nb bật, ltf 0, 150 khung/lượt. Lưu ý 17/12 tín hiệu mạnh hơn 09/12 khoảng 3,5 dB (REP2 A = 0,2 khi đó đã 150/150, BER kênh 9 %) → **mở rộng dải biên độ xuống thấp hơn** để thấy vách của cả cứng và mềm.
- REP2: A = 0,2 / 0,15 / 0,12 / 0,1 / 0,08, mỗi mức chạy `soft 0` rồi `soft 1` liền nhau (cùng rmin; đặt rmin ≈ √(Rn·Rs) đo bằng `n`/`l` đầu buổi, giảm theo biên độ, không dưới mức đã kiểm im lặng). FEC: A = 0,3 / 0,2 / 0,15 với `soft 0` / `soft 1`.
- Viết thêm `matlab/test_soft.m` (theo mẫu test_ltf.m / test_nb.m) chạy tự động: gửi lệnh soft qua UART, phát, lưu csv/log mỗi lượt và bảng tổng `SOFT_results_*.txt`.
- Mỗi rmin mới kiểm `g` im lặng 30 s.
- Bảng kết quả mẫu: A, rmin, chế độ, soft, phát hiện, đúng, BER kênh, thời gian giải.
- Tiêu chí đạt: ở biên độ mà REP2 cứng chỉ còn ≤ 20 % khung đúng, REP2 soft đạt ≥ 90 %; ước lượng lợi (dB) = chênh biên độ để đạt cùng 90 % khung đúng; không hồi quy ở biên độ lớn; thời gian giải lớn nhất < 200 ms; `soft 0` trên bitstream rev 5 cho kết quả như rev 4.

## Báo cáo cuối mỗi pha
Danh sách file thêm/sửa, commit hash, bảng kết quả, chỗ lệch so với thiết kế, việc người dùng phải làm (build/nạp/thử). Nhắc: chưa push, chưa merge.

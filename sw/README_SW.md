# Ứng dụng PS (Vitis 2024.2, bare-metal)

`ofdm33_app.c` chỉ dùng truy cập thanh ghi trực tiếp (`Xil_In32/Out32`), không cần driver ID. Vì vậy chạy được cả với Vitis cũ lẫn Vitis Unified (SDT).

## Tạo project (Vitis Unified IDE 2024.2)
1. **File → New Component → Platform**: chọn `vivado/ofdm33_rx.xsa`, OS `standalone`, processor `psu_cortexa53_0`, giữ tick *Generate boot artifacts*. Bấm **Build**.
2. **File → New Component → Application**: tên `ofdm33_app`, chọn platform vừa tạo. Copy `ofdm33_app.c` vào thư mục `src/` và xóa file mẫu nếu có.
3. Link thư viện toán: mở `src/UserConfig.cmake`, thêm `m` vào `USER_LINK_LIBRARIES` (hoặc dùng mục *Libraries* trong Settings). Bấm Build.
   - Nếu `printf` không in được số thực, thêm linker flag `-u _printf_float`.
4. ZCU104: gạt **SW6 về JTAG** (cả 4 công tắc ON). Cắm micro-USB J164 (JTAG + UART), cấp nguồn.
5. **Run → Run (Launch Hardware)**: Vitis tự chạy psu_init, nạp bitstream và chạy app.
6. Mở terminal 115200 8N1 trên cổng COM UART0 của ZCU104. FT4232 tạo nhiều cổng COM, thường là cổng UART thứ nhất.

Lúc khởi động app in ra địa chỉ các khối và thanh ghi I2S. Kiểm tra `ctrl` có **bit3 = 1** (32-bit LRCLK) và `tim 2`.

## Lệnh
| Phím | Chức năng |
|---|---|
| `h` / `s` | trợ giúp / trạng thái (bộ đếm khung, I2S drop, CFO, thiết lập) |
| `n` | đo nhiễu (không phát gì) và tự đặt `rmin` = 8 × R_noise. `+`/`-` tự nhân/chia `rmin` cho 4 |
| `l` | đo mức khi phát tone 33 kHz: mức ADC (dBFS, ±3 dB), lệch tần số (Hz, ppm). Mức tone = mức đỉnh OFDM với cùng `S.amp`; nên ở −10 … −2 dBFS |
| `d` | bắt baseband thô N × 4096 mẫu, in `RAW_BEGIN…RAW_END` (MATLAB: `read_uart_dump.m`), hoặc dùng XSCT `mrd -bin` |
| `g` | chạy bộ thu: xả khung cũ trong FIFO, bật bộ phát hiện, in từng khung `[OK]/[BAD]`, ghép văn bản; phím bất kỳ để dừng (in bộ đếm của lần chạy) |
| `+` `-` | gain_shift |
| `t` `o` `b` `r` `c` | ngưỡng thr, toffs, bb_shift, rmin, kênh ADC L/R |
| `S` `K` | (rev 4.0) quyết định mềm bật/tắt (cần bitstream rev 5), kẹp λ theo trung vị bật/tắt |
| `R` `C` | (từ rev 4.1) bộ thu thứ hai RX2 bật/tắt, cộng các lần phát lại của khung văn bản hỏng bật/tắt |

## Khởi tạo I2S Receiver (PG308)
`0x08 = 0` → `0x30 = 1` (kênh 0/1) → `0x20 = 2` (SCLK = MCLK / (2·2) = 6.144 MHz = 64 fs) → `0x08 = 1`.

## Thay đổi bản 30/10/2026
- `n`/`l`/`d` không còn trả về gói cũ của lần đo trước (xả gói `axis_tap_pkt` đang dở, thêm khoảng 0,8 s mỗi lệnh).
- Bộ phát hiện khung (`sync_en`) chỉ bật trong `g`; đầu lệnh `g` xả FIFO bit nên không in khung cũ và vòng đệm đồng bộ không bị tràn khi ở menu.
- `rmin` tự đổi theo `gain_shift`, kẹp trong 32 bit. Khung có độ dài DMA sai được báo `[BAD]`.

## Đo đạc (bản 08/11/2026)

- Lệnh `k`: bật/tắt chế độ khung thử. MATLAB phát `run_tx.m` với `S.mode = 'test'` (nội dung biết trước, xem `matlab/ofdm_test_payloads.m`). Khi bật, `g` in mỗi khung một dòng `F,t_ms,seq,crc_ok,cfo_hz,bit_err,bytes` và khi dừng in tổng số bit lỗi / BER.
- Ở chế độ thường, dòng `[OK ]`/`[BAD]` có thêm thời điểm `t ... ms`.
- `matlab/rx_log.m` điều khiển app qua COM6 thay cho Tera Term và lưu CSV/log vào `data/`:
  `rx_log('k')`, `rx_log('g','N',200,'tag','2m','dist_m',2)`, `rx_log('d','npkt',16,'tag','2m')`, `rx_log('m','secs',120)`.
- `matlab/ofdm_channel_report.m` phân tích file dump: đáp ứng tần số, SNR theo sóng mang, trễ đa đường so với CP, độ biến đổi kênh.

## FEC (bản 09/11/2026)

- Lệnh `e`: bật/tắt giải mã FEC. MATLAB phát với `S.fec = true` trong `run_tx.m` (chế độ `text` hoặc `test`).
- Mã chập K = 7, tỉ lệ 1/2 (133/171 bát phân), xen kẽ khối 16 × 112, giải Viterbi quyết định cứng trên Cortex-A53. Mỗi khung mang 111 byte tin (106 byte văn bản).
- Ở chế độ khung thử, dòng `F` có thêm cột `raw_err` = số bit kênh đã được sửa; khi dừng in thêm BER kênh trước FEC.
- MATLAB: `ofdm_fec_frame.m`, `ofdm_fec_unframe.m`, `ofdm_fec_payloads.m`; `ofdm_channel_report.m` tự nhận khung FEC trong file dump.

## Tự động mức và tự nhận FEC (bản 3, 12/11/2026)

Mặc định sau khi nạp: `gain_shift 2`, `thr 180`, `fec 1`, `agc 1`. Dòng chào in `rev 3` kèm ngày giờ build.

- Lệnh `a`: bật/tắt tự động mức. Khi bật, trong lúc chạy `g` app lấy liên tục các gói baseband thô 4096 mẫu (0,512 s) và từ mỗi gói:
  - **AGC**: có từ 8 mẫu sát mức bão hòa (|bb| ≥ 1800) thì giảm `gain_shift` 2 bậc ngay; có từ 8 mẫu trên 0,40 toàn thang (820), hoặc hệ số đỉnh của khung dưới 2,2, trong 2 gói liên tiếp thì giảm 1 bậc; có khung mà đỉnh dưới 0,15 toàn thang (307) trong 2 gói thì tăng 1 hoặc 2 bậc (tối đa 6). Khi im lặng thì giữ nguyên. Thay đổi được áp dụng ngay sau khi nhận xong một khung (trong khoảng nghỉ).
  - **rmin**: Rn = cửa sổ 128 mẫu yên nhất, Rs = cửa sổ ở phân vị 75. Có khung: `rmin = max(√(Rn·Rs), Rs/32, min(16·Rn, Rs/6))`; im lặng: `rmin = 6·Rs`; không bao giờ dưới 1500.
- Gõ tay `+`, `-`, `r` hoặc `n` thì tự động mức tắt (script cũ `test_a1.m`, `test_a1b.m`, `test_s2.m` vì thế chạy như trước). Gõ `a` để bật lại.
- **Tự nhận FEC**: mỗi khung được thử CRC theo kiểu `e` đang chọn trước, sai thì thử kiểu còn lại. Quên gõ `e` không còn làm hỏng khung; `e` chỉ quyết định kiểu thử trước.
- Dòng bắt đầu bằng `#` là thông tin (`# AGC gain_shift 4 to 2 ...`, `# rmin ...`, `# CLIP ...`); `rx_log.m` bỏ qua các dòng này.
- Khi dừng `g` có thêm dòng `level: last peak ..., max ... of 2048, crest ... | gain_shift ..., rmin ..., auto on, N gain change(s)`.
- Khi tự động mức tắt mà tín hiệu bão hòa, app in `# CLIP: input saturates ...` (tối đa 5 giây một lần).
- Kiểm bằng `matlab/test_agc.m`: quét biên độ 0,9 → 0,003 rồi nhảy lại 0,9 mà không gửi lệnh gain hay rmin nào.

### Bản 3.1 (12/11/2026, sau lần đo `test_agc.m` đầu tiên)

- Ngưỡng coi là có khung hạ từ Rs ≥ 4·Rn xuống Rs ≥ 2·Rn; luật "im lặng" chỉ được dùng khi đã 2 giây không có khung đúng. Trước đó ở biên độ 0,003 rmin bị nhảy lên mức im lặng và làm mất khung.
- rmin tăng khi mục tiêu lớn gấp 2, giảm ngay khi mục tiêu nhỏ hơn 1,3 lần.
- Bão hòa nặng (hệ số đỉnh dưới 1,6) thì hạ 4 bậc một lần thay vì 2.
- Dòng chào in `rev 3.1`.

### Bản 3.2 (12/11/2026, sau lần đo thứ hai)

- Ở tín hiệu yếu, rmin được giữ cao hơn: thành phần thứ ba đổi từ `min(4·Rn, Rs/2)` thành `min(16·Rn, Rs/6)`. Lần đo bản 3.1 có 4 khung bắt nhầm ở biên độ 0,005 khi rmin tụt xuống cỡ Rs/8 đến Rs/16; tín hiệu mạnh không đổi (vẫn Rs/32).
- Chưa đo trên board. Bắt nhầm ở mức rất yếu cần sửa tận gốc trong `ofdm_sync_sc` (khoảng chờ sau mỗi khung), thuộc chặng 3.

### Bản 3.3 (12/11/2026, chặng 3 việc 1)

- Lệnh `p`: bật/tắt chống nhiễu bằng hẹp trong bộ dò khung (gpio_cfg bit 27 = nb_off). Mặc định bật. Cần bitstream rev 2 (`rtl/ofdm_sync_sc.v` có cổng `nb_off`); với bitstream cũ lệnh không có tác dụng.
- Dòng trạng thái thêm `nb 1` / `nb 0`.

### Bản 3.4 (12/11/2026)

- Khi chống nhiễu bằng hẹp BẬT (`nb 1`), luật rmin lúc gói đo trông như im lặng (Rs < 2·Rn) đổi từ `6·Rs` thành `1,1·Rn`: tone hoặc DC trong khoảng nghỉ đã bị bitstream rev 2 chặn, nên rmin không cần cao nữa. Luật cũ chặn luôn khung thật khi có tone mạnh hơn OFDM hoặc khi tín hiệu rất yếu. Với bitstream cũ, gõ `p` để `nb 0` (giữ luật cũ).

## rev 3.5 (12/11/2026)
- Lệnh `f`: lặp LTF, nhập 0 / 4 / 8 (gpio_cfg bit 31:28, cần bitstream rev 3). Bộ phát phải đặt cùng giá trị (`S.ltf_rep`). Dòng status thêm `ltf N`.

## rev 3.6 (14/11/2026)
- Hiển thị gọn trong `g` (mặc định): mỗi khung một dòng ngắn, không in đoạn chữ; ẩn các dòng `#` (AGC, rmin), vẫn giữ cảnh báo CLIP; bản tin ghép xong in một lần giữa hai đường kẻ; lần phát lặp lại giống hệt chỉ in `>>> message repeated (k), same as above`. Lệnh `v` bật lại hiển thị đầy đủ như cũ. Status thêm `verbose N`.
- AGC: khi im lặng, gain chỉ được tăng chậm (gain < 2) nếu khung gần nhất sau khi tăng vẫn dưới 0,40 toàn thang. Bản cũ tăng gain trong khoảng nghỉ giữa hai lần phát nên khung đầu của lần phát sau bị gần bão hòa (14/11: đỉnh 1719–1801/2048, sửa 60–68 bit, 1 khung BAD).

## rev 3.7 (30/11/2026)
- Sửa lỗi tự đặt `rmin` (chỉ phần AGC). Lần đo trong bể: một gói bị nhận nhầm là "có khung" làm `rmin` tụt từ 160778 xuống 1500 (mức sàn) chỉ trong một gói, trong khi nhiễu nền thật khoảng 3700–4345. Kết quả là bắt nhầm hàng loạt (khung BAD, sửa khoảng 220–230 bit) và bắt nhầm chen vào làm mất khung thật.
  - Chỉ coi gói là **có khung** khi `Rs ≥ 8·Rn` (trước là `2·Rn`). Ngưỡng này cũng dùng cho AGC tăng gain, nên ở tín hiệu rất yếu (Rs < 8·Rn) AGC sẽ không tăng gain nữa.
  - `rmin` **giảm** tối đa 4 lần mỗi gói (0,512 s). Tăng thì giữ luật cũ (khi mục tiêu lớn gấp 2).
  - `rmin` không bao giờ dưới **4·Rn** của gói gần nhất (Rn = cửa sổ 128 mẫu yên nhất), ngoài sàn 1500. Mức sàn này được kiểm ở mọi gói khi tự động mức bật, kể cả lúc luật "im lặng" chưa được dùng. Luật im lặng `1,1·Rn` (nb 1) vì thế thực tế thành `4·Rn`.
- Dòng `# rmin ...` (chế độ `v`) in thêm lý do (`frame` / `silence` / `noise floor`) và Rn, Rs của gói.
- Dòng chào in `rev 3.7`. Không đổi RTL hay bitstream.

## rev 4.0 (19/12/2026, nhánh `soft`)
Cần bitstream rev 5 (`build_soft/ofdm33_rx_rev5.bit`, xsa cùng thư mục) cho chế độ mềm; chạy được trên bitstream rev 4, khi đó chỉ có quyết định cứng. Workspace riêng `C:\vitis_ws5` (platform `ofdm33_plat_r5`): tạo bằng `docs/build_rev5/mk_ws5.py`, build lại sau khi sửa source bằng `docs/build_rev5/build_app_ws5.py`. Quy trình đo ở bể: `docs/TEST_SOFT.md`.
- **Quyết định mềm** (`soft_en` = gpio_cfg bit 7): PL gửi 1792 byte/khung, mỗi bit kênh một λ 8 bit (λ < 0 ⇔ bit 1). FEC: Viterbi mềm trên 1792 λ đã khử xen kẽ (S0). REP2: cộng λ của hai bản sao rồi Viterbi mềm (R2s). Khung không mã: quyết định cứng. Trước Viterbi, |λ| được kẹp ở 4 × trung vị của khung (chống nhiễu xung, mặc định bật, lệnh `K`). Nếu không loại nào đúng CRC thì giải lại các loại có mã bằng bộ giải cứng 3.9 trên bit dấu (dự phòng cứng).
- **Nhận biết PL**: khi `soft_en` = 1, bitstream rev 5 đảo bit 15 của bộ đếm khung demap (gpio_stat kênh 2). Lúc khởi động app ghi bit 7 = 0 rồi 1 và so sánh. Mặc định `soft 1` nếu PL hỗ trợ. Trên PL rev 4: in một dòng `# PL without soft output ...`, lệnh `S` trả lời `soft mode: PL khong ho tro ...`. Mọi chỗ đọc bộ đếm demap chỉ lấy bit [14:0].
- **Lệnh mới**: `S` bật/tắt mềm, `K` bật/tắt kẹp. Phím `o` vẫn là toffs như cũ. Dòng `s` thêm `soft 0|1  clamp 0|1  pl 5|4` (`pl 5` = PL có ngõ ra mềm).
- **DMA** luôn chờ 1792 byte; độ dài nhận được (224 hay 1792) cho biết khung cứng hay mềm. Vì vậy khung đầu tiên sau khi đổi chế độ vẫn giải đúng, dù PL chốt chế độ nào ở đầu khung.
- **Dòng in**:
  - Khung cứng (224 byte) in y như 3.9.
  - Khung mềm (1792 byte) thêm tag `  soft` (giải bằng Viterbi mềm) hoặc `  hard` (khung không mã hoặc dự phòng cứng) ở cuối dòng.
  - Với khung mềm, `fixed` (trường 8 của dòng `F`) là số bit kênh có dấu khác từ mã mã hoá lại từ byte tin đã giải. Đây chính là số bit kênh sai; với REP2 đếm cả hai bản sao.
  - Với REP2, `erased` (trường 9) là số bit mã có |λ1 + λ2| ≤ 2 ("xoá mềm").
  - Đầu `g` in thêm `SOFT ON (...)`. Dòng dừng thêm `| soft <n>, hard <n> | decode avg <ms> ms, max <ms> ms` (số khung giải đúng bằng mềm / bằng cứng trong các khung mềm; thời gian giải mỗi khung đo bằng XTime).
- **Kiểm thử**: `matlab/test_soft_dec.m` so `frame_decode_soft()` (dịch trên PC từ khối `FEC_BEGIN..FEC_END`, `sw/tools/soft_decode_host.c`) với mô hình MATLAB `ofdm_soft_decode.m` trên λ của mô hình pha A. `test_rep2.m` vẫn kiểm bộ giải cứng.

## rev 4.1 (22/12/2026, nhánh `soft`)
Thêm **bộ thu thứ hai (RX2)** chạy trên A53 (`docs/CLAUDE_TASK_RX2.md`). Chạy được trên bitstream rev 5 và rev 4; không đổi TX, định dạng khung, RTL hay bitstream. Quy trình đo: `docs/TEST_RX2.md`.
- **RX2** tự tìm khung và giải lại từ baseband thô mà lệnh `g` vốn đã nhận qua `dma_raw` (trước chỉ dùng để đo mức). Ước lượng kênh được làm trơn, pha bám chung cả 8 pilot qua nhiều ký hiệu. Chỉ xử lý khung FEC / REP2 với `ltf 0`. Khối `RX2_BEGIN … RX2_END` chép nguyên văn từ `docs/rx2/rx2_block.c`: không sửa trong app. Đường PL giữ nguyên và luôn được phục vụ trước.
- **Lệnh mới**: `R` bật/tắt RX2, `C` bật/tắt cộng các lần phát lại của khung văn bản hỏng (cả hai mặc định bật). Dòng `s` thêm `rx2 0|1  comb 0|1`.
- **Dòng in** (các dòng cũ không đổi):
  - Văn bản: khung chỉ RX2 giải được in `[OK ] … bytes 0  fixed <bit kênh sai>` với tag `  rx2` (hoặc `  rx2 x<n>` khi cộng n lần phát), và được ghép vào cùng bản tin. Khung PL đã giải đúng không in lại.
  - Test: mỗi khung RX2 một dòng `X,t_ms,seq,ok,cfo_hz,bit_err,M,chan_err,snr_db,type,how,ncomb,ms`; khung hỏng có seq, bit_err, chan_err = −1. Dòng `X` ra chậm hơn dòng `F` tới khoảng 1 s.
  - Dòng dừng thêm `rx2: <n> frames, <ok> OK (<a> missed by the PL path, <c> by combining) | packet avg <x> ms, max <y> ms | overrun <o>`.
- **Baseband thô trong `g`**: vòng đệm 8 gói (4096 mẫu/gói). RX2 chậm quá 7 gói thì bỏ các gói cũ và bắt đầu lại từ gói mới nhất (`overrun`).
- **Mặc định mới**: `gain_shift 7`, `rmin 10500` (số đo 22/12: gain 7 lợi khoảng 7 dB so với gain 4). AGC được dùng tới gain 7 và tự về 7 sau 60 s không có khung.
- **Lệnh `n`** đo 4 gói và lấy trung vị, nên một tiếng gõ ngắn không còn kéo `rmin` lên; in thêm `# noise per packet: …`, và `# noise is not steady` khi các gói lệch nhau nhiều.
- Các bộ giải mã luôn được dịch `-O2`, kể cả trong bản build `-O0`; không còn cờ biên dịch nào phải đặt.
- **Kiểm thử không cần board**: `matlab/test_app_sim.m` chạy nguyên app trên bộ giả lập `sw/tools/app_sim` (19 bài; rev 4.2: 21, rev 4.3: 22, rev 4.4: 23); `matlab/test_rx2_host.m` so RX2 với `docs/rx2/expected.txt` trên các dump đã ghi; `matlab/test_rx2_tools.m` kiểm phần đọc log. `matlab/rx2_offline.m` giải lại một file thô trên PC. In UART của một lượt như ở bể: `app_sim -run akr6000~eg test rep2 0.0125 150` (cách dùng ghi ở đầu `app_sim.c`).

## rev 4.2 (23/12/2026, nhánh `soft`)
Chỉ thay khối RX2 (`docs/CLAUDE_TASK_RX2B.md`); lệnh, dòng in và đường PL y hệt rev 4.1, nên chỉ phân biệt được bằng dòng chào.
- RX2 dò lệch tần **±48 Hz** (trước ±12 Hz), tức chịu được khoảng cách thay đổi tới **±2,2 m/s** (22 Hz mỗi m/s ở 33 kHz). App 4.1 không thấy khung nào từ khoảng 1,5 m/s.
- Bộ lọc phối hợp chia 8 đoạn 40 mẫu (trước 4 đoạn 80 mẫu), 25 mức lệch tần cách nhau 4 Hz; bỏ qua phần dò lệch tần ở những vị trí chắc chắn dưới ngưỡng, nên thời gian tính trên PC không tăng.
- **Kiểm thử**: thêm hai bài `fast` (+2 m/s) và `away` (−2 m/s) trong `app_sim`; app 4.1 trượt cả hai. `app_sim -run … <seed> <v>` nhận thêm tốc độ (m/s). `test_rx2.m` có thêm phần đo tốc độ.

## rev 4.3 (25/12/2026, nhánh `soft`)
Chỉ thay khối RX2 (`docs/CLAUDE_TASK_RX2C.md`); lệnh, dòng in và đường PL y hệt rev 4.1 và 4.2, nên chỉ phân biệt được bằng dòng chào.
- RX2 **lọc thông thấp** baseband thô trước khi tìm khung (25 hệ số, giữ 31–35 kHz, −50 dB từ ±3 kHz quanh sóng mang). Lý do: tone nhiễu 30 kHz ở bể ngày 24/12 làm app 4.2 mất mọi khung yếu, vì bộ lọc phối hợp chia cho năng lượng của cả băng 8 kHz (`docs/MEAS_20261224_RX2.md`).
- Ngưỡng bộ lọc phối hợp 0,09 → 0,11. `t_ms` của khung RX2 trễ hơn 1,5 ms (12 mẫu).
- Đường PL **không** được lọc: tone 30 kHz vẫn làm PL mất khung và bắt nhầm.
- **Kiểm thử**: thêm bài `tone30` trong `app_sim` (app 4.2 trượt); `app_sim -run … <seed> <v> <tone>` nhận thêm biên độ tone (LSB ở gain 7). `test_rx2.m` tự chỉnh mức phát theo SNR đo được.

## rev 4.4 (28/12/2026, nhánh `soft`)
Thay khối RX2 (bản 4) và số bước giải trong `rxq_step()` (`docs/CLAUDE_TASK_RX2D.md`); lệnh, dòng in và đường PL y hệt rev 4.1–4.3, nên chỉ phân biệt được bằng dòng chào.
- **Bám kênh khi đầu dò chuyển động**: chỉ chạy khi mọi bước cũ đều sai CRC. Kênh được bám theo từng ký hiệu (tối đa 24 tap, bộ lọc Kalman), lặp tối đa 8 vòng với bộ giải max-log-MAP. Cột `how` của dòng `X`: 6 là lượt đầu, 7–14 là các vòng. Cách làm và số liệu mô phỏng: mục cuối của `docs/rx2/SIM_RX2.md`.
- **Kiểm sau CRC chặt hơn**, cho mọi bước của RX2: khung test phải đúng dãy byte biết trước; khung văn bản phải là UTF-8 không có ký tự điều khiển, phần đệm bằng 0. Văn bản có ký tự điều khiển khác tab / xuống dòng sẽ bị RX2 loại (đường PL không kiểm).
- **Thời gian và bộ nhớ**: một lần `rx2_next` có thể tới khoảng 150 ms (ước lượng, chưa đo trên board). `.text` 157 720 → 168 776 byte, `.bss` 2,32 → 2,73 MB; stack vẫn 8 KB (`_STACK_SIZE = 0x2000`).
- **Kiểm thử**: thêm bài `track` trong `app_sim` (app 4.3 trượt: 5/36 khung); `app_sim -run … <tone> <a2> <dop> <d2>` nhận thêm tia thứ hai. `test_rx2.m` có thêm phần di chuyển đầu thu thật. `rx2_offline` và `rx2_host` mặc định 7 bước; `nstep 6` cho kết quả của app 4.3.
- **Công cụ mới** `sw/tools/rx2_mc.c`: mô phỏng Monte Carlo của RX2 trên PC (cách dịch và cách dùng ở đầu file). Trên Windows, nếu CPU có AVX-512 thì MinGW báo lỗi `invalid register for .seh_savexmm`: thêm `-mno-avx512f` sau `-march=native`.

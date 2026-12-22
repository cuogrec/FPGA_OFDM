# CLAUDE_TASK_RX2 – Bộ thu thứ hai trên A53 (RX2), gain mặc định 7 (app rev 4.1)

Repo: `C:\Users\npcuo\Documents\ofdm33`, nhánh **`soft`**. Trả lời bằng tiếng Việt.
Làm lần lượt pha A, B, C. **Xong mỗi pha thì dừng, báo cáo**, chờ người dùng duyệt.

Trạng thái: pha A xong (9ab44fb), pha B xong (994326d), đều đã duyệt. Bản này viết lại pha C.

## 1. Vì sao làm

Số đo ở bể 22/12 (`docs/MEAS_20261222_SOFT.md`): đổi gain 4 lên 7 lợi khoảng 7 dB; quyết định mềm chỉ thêm 1,2–1,8 dB.
Mô phỏng bằng mô hình bit-exact cho thấy chỗ hụt lớn nhất còn lại nằm ở **ước lượng kênh và bám pha trong PL**:

- H chỉ lấy từ 1 ký hiệu LTF, không làm trơn, nên nhiễu của H bằng nhiễu của dữ liệu.
- Pha của mỗi sóng mang chỉ nội suy từ 2 pilot cạnh nó, của đúng ký hiệu đó.

| REP2, kênh bể (mô phỏng, 90 % khung đúng, không tính phát hiện khung) | SNR cần |
|---|---|
| như PL (giải mềm) | 5,8 dB |
| chỉ thay ước lượng kênh | 2,8 dB |
| chỉ thay bám pha (chung 8 pilot, làm trơn 7 ký hiệu) | 3,7 dB |
| thay cả hai | 0,0 dB |

A53 đã nhận sẵn toàn bộ baseband thô qua `axis_tap_pkt` → `dma_raw` trong lệnh `g` (đang chỉ dùng để đo mức).
RX2 dùng chính luồng này để tự tìm khung và giải lại. **Không đổi TX, định dạng khung, RTL hay bitstream.**

SNR trong băng 4 kHz cần cho 90 % khung đúng (dB; PL gồm cả phát hiện khung ở thr 180):

| Kênh | REP2: PL cứng / PL mềm / RX2 / RX2 gộp 2 lần phát | FEC: PL cứng / PL mềm / RX2 / RX2 gộp 2 lần phát |
|---|---|---|
| bể 30/11 | 7,7 / 6,6 / **0,0** / −2,3 | 12,6 / 9,6 / **3,9** / 1,2 |
| hai tia (hố sâu) | > 8 / 7,0 / **0,8** / −1,0 | > 14 / 11,6 / **5,0** / 2,8 |
| hồ 06/12 | > 8 / 7,0 / **0,8** / −1,3 | > 14 / 11,8 / **5,8** / 3,8 |
| AWGN | 6,9 / 6,2 / **0,2** / −2,4 | 10,8 / 9,0 / **3,1** / 1,0 |

Trên dữ liệu thô đã ghi thật (rx2_host, từng khung một, không gộp):

| Dữ liệu | PL + app 4.0 | RX2 |
|---|---|---|
| hồ 06/12 (8 khung) | 2 đúng (giải cứng: 0) | **5 đúng**; cả 4 lần đo đều có ít nhất 1 khung đúng |
| bể 30/11 và 07/12 (111 khung) | 111 đúng | 111 đúng |
| xô 12–18/11 (63 khung) | 56 đúng | 56 đúng (7 khung hỏng là lượt di chuyển 12/11) |

## 2. Ràng buộc

- Chỉ làm trên nhánh `soft`. **Không đụng** `main`, tag `datn-2026-12`, `C:\vitis_ws2`, `C:\vitis_ws3`, bitstream rev 4. Bản demo bảo vệ là rev 4 + app 3.9.
- Không sửa RTL, bitstream, TX (`run_tx.m`, `ofdm_*_payloads.m`, `ofdm_build_frame.m`).
- `docs/rx2/rx2_block.c` là bản mẫu đã kiểm trên dữ liệu thật và trên aarch64. **Chép nguyên văn, không viết lại thuật toán.** Thấy lỗi thì báo, đừng tự đổi hằng số.
- App 4.1 phải chạy được trên bitstream rev 4 (khi đó đường PL giải cứng, RX2 vẫn chạy).
- Dòng in cũ giữ nguyên định dạng; chỉ thêm dòng và trường như mô tả.
- Không commit `matlab/run_tx.m` nếu chỉ khác cài đặt. Không đụng hai thư mục chưa commit trong `ai/`.
- Mỗi pha: commit rồi `git push origin soft` (chỉ nhánh `soft`).

## 3. File kèm theo

| File trong `docs/rx2/` | Nội dung |
|---|---|
| `rx2_block.c` | khối `RX2_BEGIN … RX2_END` để chép vào app |
| `rx2_host.c` | chương trình PC chạy khối này trên file thô (`.bin` của lệnh `D`, hoặc `.txt` của lệnh `d`) |
| `text_rep2_x3.bin` | tín hiệu tổng hợp: 5 khung văn bản REP2 × 3 lần phát ở SNR −2 dB, để kiểm phần gộp |
| `expected.txt` | kết quả phải ra khi chạy `rx2_host` trên file trên và trên 27 dump trong `matlab/data` |
| `SIM_RX2.md` | cách mô phỏng, bảng kết quả đầy đủ, giới hạn |
| `app41_proto.diff` (mới, chưa commit) | bản thử app 4.1 so với app 4.0, không gồm khối RX2. Đã qua 19/19 bài của bo giả lập. Dùng làm tham khảo; đưa vào app thì viết theo phong cách của repo (chú thích, changelog) |

`sw/tools/app_sim/` (mới, chưa commit): bo giả lập, dịch và chạy nguyên `sw/ofdm33_app.c` trên PC (mục B8).

---

## Pha A – Công cụ PC và hồi quy (không cần bo)

1. Chép `rx2_host.c` vào `sw/tools/`. Viết `matlab/test_rx2_host.m` theo mẫu `test_soft_dec.m`:
   - trích `crc16()` + khối `FEC_BEGIN..FEC_END` của `sw/ofdm33_app.c` thành `fec_block.inc`;
   - `rx2_block.inc`: lấy từ khối `RX2_BEGIN..RX2_END` của app nếu đã có, chưa có thì lấy từ `docs/rx2/rx2_block.c`;
   - dịch bằng gcc như `test_soft_dec.m`, chạy mọi dòng `== <file> <type> <comb>` trong `expected.txt` và so sánh theo dung sai ghi ở đầu file.
2. Viết `matlab/rx2_offline.m`: `R = rx2_offline(file, type, comb)` gọi `rx2_host`, trả bảng khung và in tóm tắt. Dùng để giải lại file thô ghi ở bể.

**Đạt khi:** trùng 100 % `expected.txt`. Riêng `text_rep2_x3.bin`: `comb 0` đúng 0/15 khung, `comb 1` đúng 5 khung (đủ seq 0–4).
Commit: `rx2: host build of the second receiver, regression on recorded dumps` (gồm cả `docs/CLAUDE_TASK_RX2.md`, `docs/rx2/`, `docs/MEAS_20261222_SOFT.md`).

---

## Pha B – App rev 4.1 (`sw/ofdm33_app.c`)

### B1. Đưa khối RX2 vào app
- Đặt nguyên khối ngay sau khối FEC (sau `#pragma GCC pop_options` của `FEC_O2`), trước `cmd_run`.
- Bọc khối RX2 bằng `#pragma GCC push_options` / `optimize ("O2")` / `pop_options`, **luôn bật**. Đồng thời đổi khối FEC sang luôn dịch `-O2` (bỏ điều kiện `FEC_O2`), vì RX2 gọi `sv_decode` nhiều lần cho một khung. Toàn số nguyên nên kết quả không đổi.
- `main()`: gọi `rx2_init()` sau `rep2_init()`; in một dòng `# rx2: init <ms> ms`.

### B2. Luồng thô trong `cmd_run`
- Hiện `dma_raw` nạp lại đúng vùng đang đọc. Đổi thành vòng 8 ô (8 × 4096 mẫu) trong `raw_buf`: gói xong thì nạp DMA ngay vào ô kế tiếp, rồi mới xử lý ô vừa xong. `level_analyze` chạy ngay như cũ.
- `rx2_push` một ô **chỉ khi RX2 đã làm hết ô trước** (`rx2_next` đã trả −1). Ô chưa tới lượt nằm chờ trong vòng (một chỉ số ghi, một chỉ số đọc). Nếu DMA sắp ghi đè ô chưa đọc: `rx2_reset()`, đếm `overrun`, in số này ở dòng dừng.
- Đầu `g`: `rx2_reset()`. Mốc thời gian: `n` = số gói đã xong kể từ lần `rx2_reset()` gần nhất (gói đầu tiên sẽ đẩy vào RX2 là 1). Khi gói thứ `n` xong, tính `e = (now_ms() − t0) − 512·n`; gói đầu `rx2_t0 = e`, các gói sau `rx2_t0 = min(e, rx2_t0 + 1)`. Cách này bỏ được độ trễ của vòng lặp và bám được độ lệch giữa xung ADC và xung A53. Khung bắt đầu ở mẫu `start` kết thúc lúc `rx2_t0 + (start + 2880) / 8` ms.
- DMA thô lỗi và phải reset (mất mẫu): gọi `rx2_reset()`, bỏ các ô đang chờ và lấy lại mốc thời gian. Tràn vòng cũng vậy, nhưng giữ ô vừa xong làm gói đầu tiên.
- RX2 chỉ chạy khi `ltf 0`. `ltf` khác 0 thì bỏ qua RX2 và in một dòng `#` ở đầu `g`.

### B3. Gọi RX2
- Sau mỗi `rx2_push`: đặt cờ `rx2_more = 1`. Trong vòng lặp, chỉ khi **cả hai DMA đều chưa có gì để đọc** (bit: `r == 0`; thô: `dma_done(DMA_RAW) == 0`) mới gọi `rx2_next()`, **một lần mỗi vòng**, tới khi trả −1 thì xóa cờ. Như vậy khung của PL luôn được đọc trước, và gói thô không bị mất trong FIFO khi RX2 chạy chậm.
- Chú ý: đoạn `if (r == 0) { if (!pend || …) continue; }` hiện nhảy qua phần sau. Phải đặt lời gọi RX2 vào nhánh `r == 0`, trước `continue`.
- Tham số: `t = S.fec` nếu là 1 hoặc 2, `S.fec = 0` thì `t = 2`; `t2 = 3 − t`; `nstep = 6`; `comb = S.comb` ở chế độ văn bản, **luôn 0 ở chế độ thử `k`** (khung thử chỉ khác nhau byte `seq` nên rất giống nhau, gộp sẽ trộn nhầm).

### B4. Ghép kết quả PL và RX2
- Nhớ 8 khung PL gần nhất: thời điểm `tf`, CRC đúng hay sai, `seq`.
- Khung RX2 đúng được coi là **trùng** nếu có khung PL đúng, cùng `seq`, với `tf_PL − tf_RX2` trong khoảng −60…+250 ms (hai khung cách nhau ít nhất 380 ms nên không nhầm).
- Tách đoạn ghép văn bản (`have[]`, `seg[]`, `message complete/repeated`) thành một hàm, dùng chung cho PL và RX2.
- Chế độ văn bản: khung RX2 đúng và không trùng thì in một dòng như khung thường rồi đưa vào hàm ghép:
  `[OK ] t <ms> ms seq <s>/<n> len <len> CFO <cfo> Hz bytes 0  fixed <chan_err>[  (FEC frame)]  rx2[ x<ncomb>]`
  (`x<ncomb>` chỉ in khi gộp từ 2 lần phát). Khung trùng: không in. Khung RX2 sai: chỉ in khi `verbose`, bắt đầu bằng `# rx2 `.
- Chế độ thử: dòng `F` của PL giữ nguyên. Mỗi khung RX2 tìm được, dù đúng hay sai, in thêm một dòng:
  `X,t_ms,seq,ok,cfo_hz,bit_err,M,chan_err,snr_db,type,how,ncomb,ms`
  (khung sai: `seq`, `bit_err`, `chan_err` = −1; `ms` = thời gian xử lý khung). In dòng tiêu đề này ở đầu `g` như dòng `F,t_ms,…`.
- Khung RX2 đúng cũng cập nhật `ok_t` (luật "im lặng" của AGC).
- Khi dừng `g` in thêm: `rx2: <n> frames, <ok> OK (<only> missed by the PL path, <c> by combining) | packet avg <a> ms, max <b> ms | overrun <o>`, trong đó thời gian là tổng RX2 (`rx2_push` + mọi `rx2_next`) cho mỗi gói 512 ms.

### B5. Gain mặc định 7 và tự động mức
- Lý do: ở mặc định của app 4.0 (gain 2) và không có NE5532, tín hiệu A dưới 0,35 không bao giờ làm AGC tăng gain, nên không thu được gì nếu không chỉnh tay (thấy trên bo giả lập).
- Mặc định sau khi nạp: `gain_shift 7`, `rmin 10500`; các mục khác giữ nguyên (`thr 180`, `agc 1`, `fec 1`, `soft` theo PL).
- `AGC_GAIN_MAX` 6 → 7, `AGC_GAIN_IDLE` 2 → 7: khi im lặng, gain tăng dần 1 bậc mỗi 10 s cho tới 7.
- Ở chế độ tự động, `rmin` luôn ≥ 4 lần nhiễu (luật rev 3.7) nên PL chỉ bắt đủ khung khi SNR từ khoảng 8 dB trở lên. RX2 không phụ thuộc `rmin`. Đây là bình thường, giữ nguyên luật.
- Giữ điều kiện của rev 3.6 (không tăng nếu khung gần nhất sẽ vượt `LVL_HI`), nhưng bỏ điều kiện này sau 60 s im lặng liên tục. Nếu không, sau một lần phát mạnh gain sẽ không bao giờ về lại 7.
- Cơ sở: nhiễu làm tròn của DDC ≈ 200 (đơn vị R), nhiễu thật ≈ 2900 ở gain 7 và giảm 4 lần mỗi bậc; ở gain 5 hai phần bằng nhau, từ gain 4 trở xuống nhiễu làm tròn lấn át. Mức tín hiệu: |bb| đo được 151 ở A 0,20, gain 7, nên A 0,9 cho đỉnh khoảng 680 / 2048 = 0,33 toàn thang, còn dưới `LVL_HI` (0,40). Nếu ở chỗ khác tín hiệu mạnh hơn thì AGC tự giảm như cũ.

### B6. Lệnh `n` không bị một đợt nhiễu ngắn đánh lừa
Lượt 4 ngày 22/12, `n` rơi đúng một đợt nhiễu: `R_noise` 14109 thay vì khoảng 3100, kéo `rmin` lên gấp 2 và làm mất khung.
- Đo 4 gói (2 s). `R_noise` = **trung vị** của tổng |bb|² trên các cửa sổ 128 mẫu, bước 64. `rms = sqrt(R_noise / 128)`; `peak` = lớn nhất của 4 gói.
- Giữ nguyên dòng `Noise: rms … R_noise … -> rmin = … (8x)`. Thêm dòng `# noise per packet: R <a> <b> <c> <d>`. Nếu gói lớn nhất gấp quá 2 lần gói nhỏ nhất, thêm `# noise is not steady`.

### B7. Lệnh, trạng thái
- `R` bật/tắt RX2 (mặc định bật), `C` bật/tắt gộp các lần phát (mặc định bật). Kiểm lại hai phím này còn trống.
- Dòng `s` thêm `  rx2 0|1  comb 0|1` ở cuối; đầu `g` in `RX2 ON (…)`. Cập nhật `h`, banner `app rev 4.1`, changelog đầu file.

### B8. Kiểm
- `matlab/test_rx2_host.m` chạy lại với khối lấy **từ app**: vẫn trùng 100 % `expected.txt` và khối vẫn nguyên văn.
- `test_soft_dec.m`, `test_rep2.m` vẫn PASS.
- **Bo giả lập** (`sw/tools/app_sim/`): thanh ghi, DMA, UART, đồng hồ, chuỗi PL (trùng từng byte với mô hình bit-exact trên 162 khung ghi thật) và tín hiệu trong nước đều là phần mềm; app chạy nguyên bản. Viết `matlab/test_app_sim.m` (dùng lại `find_cc` của `rx2_host_build.m`):
  1. tạo `app_patched.c` từ `sw/ofdm33_app.c` bằng ba phép thay ghi ở đầu `app_sim.c`; phép nào không thay được đúng 1 chỗ thì báo lỗi;
  2. dịch bằng lệnh gcc ghi ở đầu `app_sim.c`, file tạm để ngoài repo;
  3. chạy `app_sim` không tham số (khoảng 10–20 giây). Mã thoát 0 = 19/19 bài đạt. `app_sim -v weak` in ra toàn bộ UART của bài `weak`.
  App 4.0 chỉ đạt 3/19. Nếu cho rằng một bài thử sai thì báo lại, không tự sửa bài thử.
- Dịch không cảnh báo mới; báo kích thước `.text`/`.bss` và `_STACK_SIZE` trong `lscript.ld` (bản thử: `cmd_run` tới `sv_decode` dùng khoảng 2,5 KB stack; `.bss` tăng khoảng 1 MB; mảng lớn đều `static`).
- Build vào `C:\vitis_ws5` bằng `docs/build_rev5/build_app_ws5.py`, chép ELF ra `build_soft/ofdm33_app_rev41.elf` (giữ `ofdm33_app_rev40.elf`).

Commit: `app rev 4.1: second receiver on A53 (RX2), default gain 7, robust noise measurement` (gồm cả `sw/tools/app_sim/`, `docs/rx2/app41_proto.diff` và bản sửa của tài liệu này).

---

## Pha C – Công cụ MATLAB, kịch bản đo, tài liệu

**Log mẫu không cần bo.** `app_sim.c` bản mới (chưa commit) có thêm `app_sim -run <phím> test|text fec|rep2 <A> <n> [gap_ms] [seed]`: in ra đúng UART của app 4.1 khi thu ở bể với biên độ phát A. Dùng nó để thử parser, `rx_log` và chạy khô `test_rx2.m`. Ví dụ: `app_sim -run akr6000~eg test rep2 0.0125 150`.

1. **Đọc log.** `app_parse_line`, `rx_log`, `app_rev_detect`, `board_status` nhận dòng `X`, thẻ `rx2 [x<n>]`, dòng dừng `rx2: …`, các dòng `RX2 …`, trường `rx2`, `comb`.
   - Tách phần đọc UART của lệnh `g` trong `rx_log` thành một hàm riêng (chuỗi UART → `rows`, `xrows`, `summary`), để chạy khô dùng chung.
   - `rx_log('g')` trả thêm `out.xrows` (đủ cột của dòng `X`) và lưu `<tên lượt>_x.csv`. Dòng `X` cũng đặt lại bộ đếm `idle`; `N` vẫn chỉ đếm dòng `F`. Khung RX2 ở chế độ văn bản (`bytes 0`) không cộng vào số khung của PL.
   - `rx2_offline`: đổi mặc định `comb` từ 1 sang 0; sửa dòng trợ giúp `rx_log('D')` thành `rx_log('d', 'xsct', true)`.
2. **GUI.** `ofdm33_gui` hiện thẻ `rx2` và có hai nút bật/tắt RX2, gộp. Phát lại log 3.9 và 4.0 không đổi.
3. **`matlab/test_rx2.m`** theo khung của `test_soft.m`:
   - Mỗi biên độ chỉ **một** lượt `g`: PL (`soft 1`) và RX2 giải cùng các khung đó, nên so theo cặp.
   - Mặc định: `T.gain = 7`, `T.thr = 180`, `T.rmin = 6000` (chỉ ảnh hưởng PL), AGC tắt, clip 7 dB, khoảng nghỉ 150 ms, 150 khung.
   - `T.rep2_amps = [0.029 0.025 0.022 0.016 0.0125 0.011 0.01 0.009]`, `T.fec_amps = [0.04 0.034 0.029 0.022 0.018 0.016 0.014]`.
   - Dừng `g` theo **thời gian**, không theo số dòng `F` (đặt `N` lớn).
   - Đếm theo ô nhịp dựng từ dòng `X`: ô `k` ở `t0 + k·T`, dòng `X` thuộc ô nếu lệch không quá 15 ms. Số khung phát = từ ô đầu tới ô cuối có dòng `X`. **Không tính các khung sau dòng `X` cuối**, vì RX2 ra chậm hơn PL tới khoảng 1 s. Dòng `F` thuộc ô nếu `t_F − t_ô` trong −60…+250 ms; ngoài mọi ô là bắt nhầm.
   - Mỗi lượt ghi: phát, PL thấy/đúng, RX2 thấy/đúng, số khung PL đúng mà RX2 sai, BER kênh và SNR trung vị theo RX2, thời gian lớn nhất mỗi gói, `overrun`.
   - Bảng `RX2_results_<ngày giờ>.txt/.csv`, A90 của PL và RX2 (nội suy như `test_soft.m`), độ lợi theo dB.
   - `T.rec = true`: ghi thêm 3 file thô 32,8 s bằng lệnh `D` + XSCT: im lặng, REP2 ở A 0,0125, FEC ở A 0,018, để giải lại bằng `rx2_offline`.
   - `T.dry_run = true`: thay bo và âm thanh bằng `app_sim -run`, mỗi biên độ một lần gọi.
4. **Tài liệu.** `docs/TEST_RX2.md` (các bước đo theo mục 4), mục rev 4.1 trong `sw/README_SW.md`, `docs/NHAT_KY_PHAT_TRIEN.md`; bỏ chỗ nhắc `FEC_O2` trong `README_SW.md` và `TEST_SOFT.md`.

**Đạt khi:** `test_soft_tools.m` và các bài phát lại log cũ vẫn PASS; `test_app_sim` vẫn 19/19; chạy khô `test_rx2` ra số gần bảng dưới (lệch vài %), và PL đúng mà RX2 sai = 0.

Số khung đúng (%), cả app 4.1 trên bo giả lập, 600 khung mỗi mức. Cột PL khớp số đo 22/12 (REP2 A 0,025 / 0,022: đo được 91 / 76 %).

| REP2, A | PL mềm | RX2 | | FEC, A | PL mềm | RX2 |
|---|---|---|---|---|---|---|
| 0,029 | 100 | 100 | | 0,04 | 100 | 100 |
| 0,025 | 98 | 100 | | 0,034 | 96 | 100 |
| 0,022 | 73 | 100 | | 0,029 | 59 | 100 |
| 0,016 | 0 | 100 | | 0,022 | 0 | 100 |
| 0,0125 | 0 | 99 | | 0,018 | 0 | 100 |
| 0,011 | 0 | 84 | | 0,016 | 0 | 84 |
| 0,01 | 0 | 42 | | 0,014 | 0 | 17 |
| 0,009 | 0 | 4 | | | | |

Commit: `tools: rev 4.1 parser, test_rx2, docs`.

---

## 4. Đo ở bể (người dùng làm, khoảng 30 phút)

1. Nạp từ `C:\vitis_ws5`. Bấm `s`: `gain_shift 7`, `soft 1`, `pl 5`, `rx2 1`, `comb 1`, banner `app rev 4.1`.
2. Văn bản ở A 0,9 và A 0,045: nhận đủ bản tin, không cần chỉnh `rmin`.
3. Chạy `test_rx2.m`.
4. Văn bản REP2, `S.repeat = 3`, ở A 0,02 → 0,0125 → 0,01 → 0,008: ghi mức thấp nhất còn đủ bản tin, có và không có gộp (`C`).

Dự kiến, quy từ mô phỏng theo số đo 22/12 (kênh và nhiễu như hôm đó):

| | PL mềm | RX2 (dự kiến) |
|---|---|---|
| REP2, 90 % khung đúng | A ≈ 0,024 (đã đo) | A ≈ 0,011 |
| FEC, 90 % khung đúng | A ≈ 0,034 (đã đo) | A ≈ 0,018 |
| Văn bản REP2 phát 3 lần, nhận đủ | A ≈ 0,022 (mô phỏng) | A ≈ 0,008 (có gộp) |
| Văn bản FEC phát 3 lần, nhận đủ | A ≈ 0,03 (mô phỏng) | A ≈ 0,011 (có gộp) |

Hai dòng văn bản: chạy cả app trên bo giả lập, 8 lượt mỗi mức; cột PL mềm là app 4.0 đã chỉnh tay gain 7, rmin 6000.

**Đạt khi:** RX2 không kém PL ở mọi biên độ; lợi ≥ 4 dB ở mức 90 % khung đúng cho cả REP2 và FEC; thời gian RX2 lớn nhất mỗi gói < 300 ms; `I2S drops 0`.

## 5. Báo cáo cuối mỗi pha

File thêm/sửa, commit, kết quả kiểm, chỗ lệch so với tài liệu này, việc người dùng phải làm.

# Nhiệm vụ cho Claude Code: công cụ đo kênh ngoài hồ

Đọc hết file này trước khi sửa. Quy trình đo ngoài hiện trường nằm ở `TEST_HO.md` (cùng thư mục gốc repo); các tên file, tên hàm và tùy chọn dưới đây phải giữ **đúng như đặc tả** vì `TEST_HO.md` dựa vào chúng. Nếu buộc phải đổi, sửa luôn `TEST_HO.md` và ghi rõ trong báo cáo.

## Bối cảnh

- Sắp mang hệ thống ra hồ để **đo kênh**, không nhằm giải mã. Không có khuếch đại phát (Focusrite cấp thẳng cho BII-7511H), không có máy thu nào khác ngoài FPGA, không có oscilloscope.
- Máy thu duy nhất là băng gốc phức 8 kHz trên ZCU104 (DDC 33 kHz, FIR phẳng ±2 kHz, −6,7 dB ở ±4 kHz). Dữ liệu lấy bằng lệnh `d` của app (tối đa 16 gói × 4096 mẫu = 8,2 s, in chữ qua UART, khoảng 4,5 s mỗi gói) hoặc qua XSCT `mrd -bin`.
- Ý tưởng: dùng tín hiệu biên độ không đổi (tone, chirp) để tận dụng biên độ đỉnh và độ lợi xử lý; OFDM chỉ giải được ở cự ly ngắn.
- Hạ tầng sẵn có cần dùng lại, không viết lại: `ofdm_params.m`, `ofdm_tx_signal.m`, `ofdm_fec_payloads.m`, `ofdm_rx_ref.m`, `ofdm_channel_report.m`, `rx_log.m` (điều khiển board qua UART, ghi `data/runs.csv`), `read_uart_dump.m` (đọc cả `.txt` lẫn `.bin`), `read_tone_log.m`, `test_vitri.m` (mẫu kịch bản tự động: `do_frames`, `set_fixed_level`, `ensure`, `board_status`, `find_device`, phát bằng `audioplayer(y, P.fs, 24, devid)`).

## Ràng buộc

- **Không sửa RTL, không cần bitstream mới.** Chỉ sửa MATLAB, app `sw/ofdm33_app.c`, thêm script XSCT.
- MATLAB chỉ dùng hàm lõi, **không** Signal Processing Toolbox (không `xcorr`, `pwelch`, `findpeaks`, `tukeywin`, `chirp`). Mã phải chạy được trên **Octave** để tự kiểm tra.
- App: lệnh `d` giữ **nguyên hành vi và giao thức** (rx_log và các test cũ dựa vào nó). Tăng số hiệu bản lên **rev 3.8** và ghi vào phần changelog đầu file.
- Không commit; cuối cùng liệt kê file đã thêm/sửa.

---

## Nhiệm vụ 1. `matlab/make_probe.m`: tạo vòng thăm dò

```matlab
[y, meta] = make_probe(P, opt)     % P = ofdm_params(); opt: struct, mọi trường có mặc định
```

Một vòng dài **4,000 s** ở 96 kHz (384 000 mẫu), lặp được liền nhau:

| Đoạn | Bắt đầu (s) | Dài (s) | Nội dung |
|---|---|---|---|
| im lặng | 0,00 | 0,50 | 0 |
| tone | 0,50 | 0,50 | sin 33 kHz |
| chirp × 6 | 1,00 + 0,40·i (i = 0…5) | 0,10 mỗi chirp, nghỉ 0,30 | LFM lên 31→35 kHz |
| OFDM | 3,40 | 0,36 | 1 khung thử có FEC (`ofdm_fec_payloads('test', 1, P)`, seq 0), như khung lệnh `k` của board giải được |
| im lặng | 3,76 | 0,24 | 0 |

- Tone và chirp có biên độ đỉnh `opt.amp` (mặc định 0,9), vuốt hai đầu bằng cửa sổ cos 5 ms (tự viết, không dùng `tukeywin`).
- Đoạn OFDM: tạo bằng `ofdm_tx_signal`, chuẩn hóa đỉnh về `opt.amp`, tùy chọn `opt.clip_db` (mặc định `Inf`) cắt đỉnh như `S.papr_clip_db`.
- `meta` (đồng thời lưu `probe_meta.mat` cạnh `probe.wav` khi `opt.save = true`, mặc định true):
  - mốc thời gian từng đoạn theo giây và theo mẫu băng gốc 8 kHz;
  - `chirp_bb`: chirp tham chiếu **băng gốc phức 8 kHz** (800 mẫu, f từ −2000 đến +2000 Hz, cùng cửa sổ), dùng cho lọc phối hợp;
  - bit và ký hiệu QPSK đã biết của khung OFDM (để tính SNR có biết dữ liệu);
  - `opt` đầy đủ, `P`, ngày tạo.
- Ghi `probe.wav` 96 kHz, 24 bit.

**Tự kiểm tra:** đổi `y` xuống băng gốc bằng mô hình DDC có sẵn trong repo (hoặc trộn với e^(−j2π·33k·t) + lọc + hạ mẫu 12), lọc phối hợp với `chirp_bb` phải ra 6 đỉnh cách nhau đúng 3200 mẫu; `ofdm_rx_ref` giải được khung OFDM của probe.

## Nhiệm vụ 2. `run_tx.m`: thêm `S.mode = 'probe'`

- Gọi `make_probe` với `S.amp`, `S.papr_clip_db`; phát lặp `S.loop` lần (`Inf` = liên tục, Ctrl+C để dừng) qua đường phát hiện có.
- Phát lặp không được có khoảng hở đáng kể giữa các vòng (nối nhiều vòng thành một buffer, hoặc dùng `StopFcn` của `audioplayer` để phát lại). Ghi chú cách làm trong comment.
- Thêm vào chú thích `S.mode` ở đầu file. Các chế độ cũ không đổi.

## Nhiệm vụ 3. `matlab/lake_channel.m`: phân tích một file dump

```matlab
R = lake_channel(file, opt)
%   file : dump của rx_log ('*_dump.txt', có RAW_BEGIN...RAW_END) hoặc raw.bin (XSCT)
%   opt  : .meta (struct hoặc đường dẫn probe_meta.mat; mặc định probe_meta.mat trong matlab/)
%          .gain (gain_shift lúc chụp, để quy về dBFS; mặc định đọc từ dòng tương ứng của data/runs.csv nếu có, không thì NaN)
%          .tag .dist_m .depth_tx_m .depth_rx_m .water_m .temp_c .note
%          .plot (true) .save (true) .summary_csv (data/lake_summary.csv)
```

Đọc mẫu bằng logic của `read_uart_dump` (tách thành hàm đọc dùng chung, không vẽ). Quy về dBFS ADC theo đúng công thức của app: `adc = |bb| / (4096 · 2^gain · FIR_GAIN)`, `FIR_GAIN = 0,5` (ghi chú: hệ số chưa kiểm chứng, chỉ tin chênh lệch).

Các bước:

1. **Lọc phối hợp chirp** bằng FFT (tự viết tương quan). Thử cả `chirp_bb` và `conj(chirp_bb)`, giữ chiều cho đỉnh lớn hơn và in ra chiều nào (để xác nhận quy ước dấu của DDC).
2. **Tìm chirp:**
   - SNR đủ cao: các đỉnh vượt ngưỡng (theo mức nền của chính đầu ra tương quan, ví dụ trung vị × hệ số), cách nhau ≥ 0,3 s.
   - **Chế độ SNR thấp:** cộng không kết hợp |đầu ra tương quan| theo lưới 0,40 s và lưới 4,00 s (biết trước cấu trúc vòng) để tìm pha của vòng, rồi lấy cửa sổ quanh các vị trí suy ra kể cả khi từng đỉnh không vượt ngưỡng.
3. **Đáp ứng xung:** với mỗi chirp lấy cửa sổ từ −2 ms đến +40 ms quanh đỉnh mạnh nhất (giới hạn bởi khoảng nghỉ 300 ms); chuẩn hóa; căn theo tia mạnh nhất. Xuất `R.cir` (ma trận phức, `fs = 8000`, trục trễ), PDP trung bình, và PDP trung bình kết hợp (cộng phức sau khi bù pha tia chính) để thấy tia yếu ở SNR thấp.
4. **Đại lượng trải trễ** từ PDP (chỉ lấy tap trên mức nhiễu + 6 dB, dải động tối đa 30 dB): trễ trung bình, `tau_rms_ms`, `excess10_ms`, `excess20_ms` (tap cuối trên −10/−20 dB so với đỉnh), số tia đáng kể. So với CP 4 ms.
5. **Đáp ứng tần số và băng thông kết hợp:** H(f) = FFT của CIR trong ±2 kHz (bù đáp ứng FIR nếu có sẵn hệ số hoặc dùng bảng hiệu chỉnh như `read_tone_log`); `ripple_db`; `bc50_hz`, `bc90_hz` từ tự tương quan theo tần số.
6. **Biến đổi theo thời gian:** hệ số tương quan `rho` giữa các CIR liên tiếp (cách 0,4 s) và giữa các vòng (cách 4 s); độ lệch pha tia chính giữa các chirp.
7. **Tone (đoạn 0,5 s mỗi vòng):** tần số (FFT có đệm 0 + nội suy parabol) theo khối 0,1 s → `cfo_mean_hz`, `cfo_std_hz`; độ dao động biên độ `amp_std_db`; mức `tone_dbfs`.
8. **SNR:**
   - `snr_inband_db`: công suất trong ±2 kHz của đoạn chirp/tone so với đoạn im lặng (che phổ bằng FFT);
   - `snr_corr_db`: SNR của đỉnh tương quan (đỉnh so với nền của đầu ra tương quan), và SNR đầu vào suy ra = `snr_corr_db − 10·log10(B·T)` với B·T = 400;
   - khi hai cách cùng dùng được thì in cả hai để đối chiếu.
9. **Khung OFDM:** chạy `ofdm_rx_ref` trên tín hiệu; nếu tìm thấy khung: CRC, CFO, SNR theo EVM **có biết dữ liệu** (so với ký hiệu trong `meta`), |H| từ LTF; vẽ chồng |H_LTF| với |H_chirp| (kiểm tra hai phép đo khớp nhau). Không tìm thấy thì ghi `ofdm_found = 0`, không báo lỗi.
10. **Nhiễu:** phổ công suất đoạn im lặng (trung bình FFT có cửa sổ Hann, tự viết), mức nhiễu trong băng `noise_dbfs`.
11. **Kiểm tra liên tục giữa các gói:** dump gồm các gói 4096 mẫu nạp DMA lần lượt; tại các biên `k·4096` nằm trong đoạn tone, kiểm tra pha tone có nhảy bất thường không và cảnh báo nếu có (`gap_warn`).

Đầu ra:

- `R` gồm mọi đại lượng trên (tên trường như đã nêu), cộng metadata từ `opt`.
- Nếu `opt.save`: `<file gốc>_lake.mat` (gồm `R`, CIR, PDP, H) và `<file gốc>_cir.mat` chứa **mô hình kênh để mô phỏng**: các tap phức của PDP trung bình (trễ theo mẫu 8 kHz, công suất, pha) và một bộ CIR tức thời.
- Nếu `opt.plot`: một hình nhiều ô (|bb| theo thời gian có đánh dấu đoạn; đầu ra tương quan; PDP dB; |H| chirp và LTF; CFO tone theo thời gian; phổ nhiễu), lưu PNG cạnh file.
- Thêm một dòng vào `opt.summary_csv` (tạo header nếu chưa có): thời gian, tag, file, dist_m, depth_tx_m, depth_rx_m, water_m, temp_c, gain, tone_dbfs, noise_dbfs, snr_inband_db, snr_corr_db, n_chirp, tau_rms_ms, excess10_ms, excess20_ms, bc50_hz, bc90_hz, ripple_db, rho_04s, rho_4s, cfo_mean_hz, cfo_std_hz, amp_std_db, ofdm_found, ofdm_crc_ok, ofdm_snr_db, gap_warn, note.
- In tóm tắt 6–8 dòng dễ đọc ngoài hiện trường, kèm cảnh báo: bão hòa (đỉnh > −3 dBFS), quá yếu (không thấy chirp kể cả ở chế độ SNR thấp), `excess20_ms` > 4 (vượt CP).

## Nhiệm vụ 4. `matlab/lake_selftest.m`: kiểm tra bằng dữ liệu tổng hợp

Tạo băng gốc 8 kHz từ `make_probe` (qua mô hình DDC), cho qua kênh tap trễ: 0 dB @ 0, −6 dB @ 0,5 ms, −12 dB @ 1,5 ms, −18 dB @ 3,0 ms (pha ngẫu nhiên), CFO 1,5 Hz, biến động pha chậm, cộng nhiễu ở SNR trong băng **+20, 0, −10, −20 dB**, lượng tử int16 như phần cứng, ghi ra cả `.bin` và file chữ giả dạng dump UART. Chạy `lake_channel` và kiểm:

| Mục | Điều kiện đạt |
|---|---|
| Trễ các tap | sai ≤ 1 mẫu (125 µs) ở +20 và 0 dB |
| `tau_rms_ms` | sai ≤ 15 % ở +20 và 0 dB |
| `snr_inband_db` | sai ≤ 2 dB ở +20 và 0 dB |
| Phát hiện chirp | đủ ở +20, 0, −10 dB; chế độ SNR thấp tìm được pha vòng ở −20 dB |
| CFO từ tone | sai ≤ 0,1 Hz ở +20 và 0 dB |
| Khung OFDM | giải được ở +20 dB |

In bảng PASS/FAIL. Chạy trên Octave và báo kết quả.

## Nhiệm vụ 5. `matlab/lake_summary.m`: tổng hợp theo cự ly

```matlab
S = lake_summary(csv, opt)    % mặc định data/lake_summary.csv; opt.tag_filter (regexp, ví dụ '^ho_')
```

Vẽ theo `dist_m` (trục log): `tone_dbfs` kèm đường khớp `a − 10·n·log10(R)` và in hệ số n; `noise_dbfs`; SNR (cả hai cách); `tau_rms_ms`, `excess20_ms` kèm đường CP 4 ms; `bc50_hz`; `cfo_std_hz`; `rho_04s`; tỉ lệ khung OFDM. Gộp nhiều dump cùng điểm bằng trung vị. Lưu PNG và bảng tổng hợp `.csv`. Ước lượng cự ly tối đa cho OFDM (SNR ≥ 9 dB) và cho chirp từ đường khớp, in kèm cảnh báo ngoại suy.

## Nhiệm vụ 6. App `sw/ofdm33_app.c` rev 3.8 và lấy dữ liệu qua XSCT

1. `RAW_NPKT_MAX` 16 → **64** (bộ đệm 1 MB). Kiểm tra linker script: `.bss` đủ chỗ trong DDR, không đụng heap/stack; các chỗ khác dùng `raw_buf` không bị ảnh hưởng.
2. Thêm lệnh **`D`**: hỏi số gói giống `d` (mặc định 16), chụp bằng `raw_capture`, **không in mẫu**, chỉ in một dòng máy đọc được:
   `RAWMEM 0x<địa chỉ> <số từ 32 bit>` rồi dòng hướng dẫn lệnh XSCT. Thêm vào menu help. `d` giữ nguyên.
3. `sw/tools/get_raw.tcl`: `xsct get_raw.tcl <addr> <nwords> <out.bin>`: kết nối hw_server, chọn target phù hợp để **đọc bộ nhớ khi app vẫn chạy** (thử target APU/PSU, dùng `mrd -force -bin -file` nếu cần), ghi file. Ghi rõ lệnh nào đã kiểm chứng được.
4. `matlab/xsct_get_raw.m`: tìm `xsct` (đường dẫn cài Vitis 2024.2 trên máy này; cho phép ghi đè bằng tùy chọn), gọi script tcl, trả về đường dẫn `.bin` và thời gian tải.
5. `rx_log.m`: thêm tùy chọn `'xsct', false`. Khi `rx_log('d', ..., 'xsct', true)`: gửi `D`, đọc dòng `RAWMEM`, gọi `xsct_get_raw`, lưu `<base>_raw.bin`, rồi xử lý như nhánh `d` hiện có (phân tích, ghi `runs.csv`). Phải **đóng/không giữ** những gì gây xung đột giữa UART và JTAG. Mặc định `false` để mọi script cũ chạy như trước.
6. Thêm tùy chọn `'analyze_lake', false` cho nhánh `d` của `rx_log`: nếu true, gọi `lake_channel` thay cho (hoặc cùng với) `ofdm_channel_report`, truyền `gain` lấy từ status.
7. **Kiểm chứng trên bo** (nếu bo đang cắm; nếu không, viết rõ các bước để người dùng tự làm): chạy `D` 64 gói, tải bằng XSCT, đo thời gian, kiểm tra số mẫu và đọc lại bằng `read_uart_dump`. So sánh tốc độ với `d` 16 gói qua UART.

## Nhiệm vụ 7. `matlab/test_ho.m`: kịch bản tại mỗi điểm đo

Viết theo phong cách `test_vitri.m` (khối THIẾT LẬP ở đầu, tái dùng các hàm phụ của nó; có thể chuyển các hàm phụ dùng chung ra file riêng nếu gọn hơn).

Thiết lập (giá trị mặc định):

```matlab
T.port = 'COM6';  T.device = 'Scarlett';
T.tag = 'ho_P1_1m';  T.dist_m = 1;  T.depth_tx_m = NaN;  T.depth_rx_m = NaN;
T.water_m = NaN;  T.temp_c = NaN;  T.mount = 'coc';  T.note = '';
T.dir = fullfile('data', ['ho_' datestr(now, 'yyyymmdd')]);
T.tx_local = true;       % true: laptop này phát qua Focusrite; false: hiện lời nhắc cho bên phát, chờ Enter
T.steps = {'H0', 'H1', 'H2', 'H3'};
T.gain = 4;  T.rmin = 50000;    % AGC tắt, mức cố định
T.amp_tone = 0.9;  T.amp_probe = 0.9;  T.amp_ofdm = 0.9;  T.clip_db = 7;
T.tone_s = 30;  T.npkt = 16;  T.ndump = 2;  T.use_xsct = false;
T.frames = 60;  T.silence_s = 10;
```

Các bước:

- **Chuẩn bị:** `board_status`; bảo đảm AGC tắt, FEC bật (`e`), chế độ test bật (`k`), `ltf` = 0; `set_fixed_level(T.gain, T.rmin)`.
- **H0 nhiễu:** không phát; `rx_log('n')` để in mức nhiễu (lệnh `n` tự đặt `rmin`, nên **đặt lại `T.rmin`** ngay sau đó); `rx_log('d', 'npkt', 4, 'analyze', false)` ghi đoạn im lặng; tính `noise_dbfs`.
- **H1 tone:** phát tone `T.amp_tone` trong `T.tone_s + 10` s; `rx_log('m', 'secs', T.tone_s)`; tóm tắt mức, CFO trung bình và độ lệch, `coh`. Cảnh báo nếu đỉnh > −6 dBFS (giảm biên độ hoặc `gain`) hoặc nếu mức tone thấp mà nhiễu chỉ vài LSB (gợi ý tăng `gain`).
- **H2 probe:** phát vòng thăm dò liên tục; `T.ndump` lần `rx_log('d', 'npkt', T.npkt, 'xsct', T.use_xsct, 'analyze', false)`; gọi `lake_channel` cho từng file với metadata điểm đo; dừng phát.
- **H3 OFDM:** như `do_frames` của `test_vitri` (khung thử có FEC, `T.amp_ofdm`, cắt đỉnh `T.clip_db`), `rx_log('g', 'N', T.frames)`; tỉ lệ khung đúng, mất, bắt nhầm, bit sửa trung bình.
- **Kết thúc:** in bảng tóm tắt điểm đo (mức tone, nhiễu, SNR, τ_rms, excess20 so với CP, CFO std, OFDM %), lưu `<T.dir>/<T.tag>_summary.txt` và một dòng vào `<T.dir>/ho_points.csv`; in thời gian đã dùng.
- Khi `T.tx_local = false`: trước mỗi bước in rõ lời nhắc cho bên phát (ví dụ "BÁO BÊN PHÁT: bật run_tx S.mode='probe', S.amp=0.9, S.loop=Inf") và chờ Enter; khi xong in "BÁO BÊN PHÁT: dừng".
- Bỏ qua được từng bước qua `T.steps`. Lỗi ở một bước không làm dừng cả kịch bản (try/catch, ghi lỗi vào tóm tắt).

## Thứ tự làm và báo cáo

1. Nhiệm vụ 1 → 4 (tự kiểm tra trên Octave), 3 có thể làm song song với 1.
2. Nhiệm vụ 5.
3. Nhiệm vụ 6 (cần build lại app trong Vitis; nếu không tự build được thì để người dùng build).
4. Nhiệm vụ 7.
5. Chạy thử `lake_channel` trên một dump thật cũ trong `matlab/data` (ví dụ dump ở bể ngày 30/11 nếu có) để chắc chắn đọc được file thật; báo các số đo ra (dù dump đó không chứa chirp, phần OFDM/nhiễu vẫn phải chạy).

Báo cáo cuối: danh sách file thêm/sửa; bảng PASS/FAIL của `lake_selftest`; kết quả kiểm chứng XSCT (hoặc các bước người dùng cần làm); thời gian ước tính cho một điểm đo với `T.npkt = 16, T.ndump = 2` qua UART và qua XSCT; mọi chỗ lệch so với đặc tả.

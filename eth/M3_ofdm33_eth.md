# M3: app `ofdm33_eth` (rev 4.0-eth): bộ thu OFDM + lwIP, gói trạng thái lên PC

Nhánh `eth-lwip`. Bộ thu giữ nguyên logic rev 3.7 (`sw/ofdm33_app.c` **không đổi**, vẫn build như cũ trong `C:\vitis_ws2`); app mới là `sw/ofdm33_eth_app.c` + `sw/net.c` + `sw/uart_io.c`. Không sửa PL, dùng GEM3 trong PS (`XPAR_XEMACPS_0_BASEADDR = 0xFF0E0000`, ngắt 63).

## File

| File | Nội dung |
|---|---|
| `sw/ofdm33_eth_app.c` | rev 3.7 chuyển sang superloop không chặn; `g` là máy trạng thái (`g_start / g_step / g_body / g_stop`); dấu nhắc số là bộ đệm dòng; gói trạng thái + payload mỗi khung, gói log mỗi giây; đo `loop_max_us` |
| `sw/net.c`, `sw/net.h` | toàn bộ lwIP: TCP server cổng 5000, 1 client, bộ đệm vòng 64 KB, header 24 byte + `status_t` 24 byte (`_Static_assert`), nhịp timer, kiểm tra link không chặn |
| `sw/uart_io.c`, `sw/uart_io.h` | bộ đệm UART TX 64 KB; link với `-Wl,--wrap=outbyte` nên **mọi** byte ra UART (printf, xil_printf của BSP/lwIP) đi qua một hàng đợi |
| `eth/vitis/create_ofdm33_eth.py`, `run_create_ofdm33_eth.bat` | tạo/cập nhật app component `ofdm33_eth` trong `ofdm33_eth_ws` |
| `eth/tools/compare_uart_logs.py` | so log UART rev 3.7 và bản mới (kiểm tra hồi quy) |

## Thay đổi BSP (platform `zcu104_eth_plat`)

| Tham số | Cũ | Mới | Vì sao |
|---|---|---|---|
| `xiltimer: XILTIMER_tick_timer` | `None` | `psu_ttc_0` | Với `None`, `XTimer_SetHandler()` không làm gì: cờ `TcpFastTmrFlag/TcpSlowTmrFlag` không bao giờ bật (cả trong `echo_test`), lwIP không có `tcp_slowtmr` (không truyền lại, không đóng kết nối chết) |

Script đổi tham số này rồi build lại platform. `echo_test` cũng hưởng (giờ mới có nhịp timer thật). Nếu vì lý do gì không đổi được, `net.c` tự phát hiện (không có tick nào sau 500 ms) và chuyển sang tạo nhịp từ `XTime` trong vòng lặp chính; lệnh `s` in `tick TTC` hoặc `tick XTime (poll)`.

Thiết lập app (trong `UserConfig.cmake` / `lscript.ld`, do script ghi): nguồn 3 file `.c`; thư viện `lwip220`, `m`; `-Wl,--wrap=outbyte`; `-O0` (giống bản build rev 3.7, để phép tính dấu phẩy động của AGC/rmin cho cùng kết quả); stack 128 KB, heap 64 KB.

## Build và chạy

1. **Đóng Vitis IDE** (script và IDE không được cùng mở workspace).
2. Nháy đúp `eth\vitis\run_create_ofdm33_eth.bat` (hoặc `C:\Xilinx2\Vitis\2024.2\bin\vitis.bat -s eth\vitis\create_ofdm33_eth.py`). Log ở `eth\vitis\create_ofdm33_eth.log`, cuối log phải có `ELF: ...ofdm33_eth.elf  (OK)`.
   Sửa nguồn trong `sw\` xong thì chạy lại script (nó chép đè nguồn vào workspace rồi build).
3. Mở Vitis IDE → workspace `C:\Users\npcuo\Documents\ofdm33_eth_ws` → chọn `ofdm33_eth` → **Run** (JTAG, nạp bitstream như rev 3.7).
4. Tera Term 115200. Dòng chào: `OFDM33 RX app rev 4.0-eth (rev 3.7 + Ethernet M3, ...)`, rồi `Ethernet: 192.168.1.10 TCP port 5000 (one client)`, menu, status (có thêm dòng `# net: ...`).
5. PC: card mạng 192.168.1.x/24 (không phải .10), mở Ofdm33Monitor, kết nối `192.168.1.10:5000`.

## Khác biệt nhìn thấy so với rev 3.7

- Trong `g`: `?` in **một** dòng `# g: ...` (khung OK/lỗi, frame_no, I2S drops, gain, rmin, mạng, loop_max_us, uart_dropped) và **chạy tiếp**. Mọi phím khác dừng `g` như cũ. Không dùng `s` vì `rx_log.m` luôn gửi `s` đầu tiên và `test_vitri.m` (dòng 216) dựa vào việc `s` dừng một `g` còn chạy dở.
- Dòng `stopped:` có thêm ` | uart_dropped N loop_max_us N` ở **cuối** (regex của `rx_log.m` không neo cuối dòng nên vẫn đọc được), sau đó là dòng `# net: ...`.
- `s` in thêm dòng `# net: ...`. `h` thêm 2 dòng.
- Dòng mỗi khung, dòng tổng kết, `>>> message ...`, dấu nhắc: giữ nguyên từng ký tự.
- Mạng: khi link đổi trạng thái có dòng `# eth: link down` / `# eth: link up (1000 Mbps)`.

## Gói gửi lên PC (Phụ lục A, version 1)

- Mỗi khung: **type 3** (`status_t`) rồi ngay sau là **type 2** (khung đã giải: 111 byte nếu FEC, 224 byte nếu không mã hóa, gồm cả seq/len/CRC), cho **mọi** khung kể cả CRC sai.
- Mỗi giây: **type 4** `alive uptime=12s frames=34 loop_max_us=850` (`frames` = số khung `g` đã xử lý từ lúc khởi động; `loop_max_us` = vòng lặp dài nhất trong giây vừa qua).
- `status_t`: mọi trường đều có giá trị thật:
  `frame_no` = bộ đếm sync 16 bit của `gpio_stat`, mở rộng 32 bit, bằng 0 lúc khởi động, xử lý tràn 16 bit và cả khi bộ đếm PL bị reset (đọc mỗi vòng lặp; bước nhảy > 1024 coi là reset → cộng giá trị mới); `i2s_dropped` tương tự (ngưỡng 16384); `net_dropped` = số gói bỏ từ lúc khởi động; `cfo_phase`, `crc_ok`, `gain_shift`, `rmin` như dòng UART; `viterbi_fixed` = số bit kênh đã sửa (0 với khung không mã hóa).
- `sample_counter` của loại 2/3/4: `XTime` quy ra mẫu 8 kHz (`current_sample_counter()` trong `net.c`, có ghi chú **TODO-M4**: đổi thành cùng bộ đếm mẫu của `dma_raw`).
- `seq`: mọi loại chung một bộ đếm, tăng cả khi gói bị bỏ.
- Khi PC kết nối: phần còn trong bộ đệm vòng bị bỏ, PC nhận dữ liệu mới từ ranh giới gói (nên `seq` đầu tiên PC thấy thường không phải 0). Kết nối mới **thay** kết nối cũ (sau khi rút cáp, kết nối cũ có thể treo vài phút vì lwIP không bật keepalive; nếu từ chối kết nối mới thì PC không vào lại được).

## Checklist kiểm tra trên bo

Chuẩn bị: một lần phát cố định, ví dụ `run_tx.m` với `S.mode = 'test'`, `S.fec = true`, `S.test_frames = 100`, `S.repeat = 1` (tín hiệu tất định: chạy lại với cùng `S` cho đúng cùng một file WAV). Đường cáp (như `test_wire.m`) cho kết quả ổn định nhất.

**A. Hồi quy so với rev 3.7 (không mở app PC)**

1. Nạp **rev 3.7** (`sw/ofdm33_app.c` vào `C:\vitis_ws2\ofdm33_app\src`, build, Run). Lưu ý: workspace đó hiện còn nguồn rev 3.6.
2. MATLAB: `out37 = rx_log('g', 'N', 100, 'secs', 120, 'idle', 15, 'tag', 'reg_rev37');` rồi phát.
3. Nạp **ofdm33_eth**, không mở Ofdm33Monitor (có thể cắm hoặc rút cáp mạng).
4. MATLAB: `outE = rx_log('g', 'N', 100, 'secs', 120, 'idle', 15, 'tag', 'reg_eth');` rồi phát **cùng** tín hiệu.
5. So:
   ```
   python eth\tools\compare_uart_logs.py matlab\data\<...>_g_reg_rev37.log matlab\data\<...>_g_reg_eth.log
   ```
   Phải `PASS`: cùng số khung, từng khung cùng seq / crc_ok / bytes / bit_err / raw_err, định dạng dòng khớp rev 3.7 trên cả dòng, `stopped:` cùng OK / CRC errors / detected / demapped, **I2S drops 0**, **uart_dropped 0**. CFO, `fixed`, khoảng cách thời gian giữa khung so trong ngưỡng (`--cfo-tol 0.5`, `--fixed-tol 10`, `--dt-tol 20`): hai lần phát không bao giờ cho CFO giống hệt, nên chỉ cần lệch nhỏ.
   - [ ] 100/100 khung, `I2S drops 0`, như rev 3.7
   - [ ] `loop_max_us` trên dòng `stopped:` ở mức vài ms trở xuống (ghi lại con số)

**B. Có app PC**

- [ ] Ofdm33Monitor kết nối `192.168.1.10:5000`: thấy gói `alive` mỗi giây cả khi chưa phát.
- [ ] Chạy `g`, phát 100 khung: mỗi khung một điểm CFO, `seq` liên tục (không báo hở), CFO / CRC / `fixed` / gain / rmin khớp dòng UART cùng khung. Mỗi khung có gói payload ngay sau gói trạng thái.
- [ ] Dòng `stopped:` vẫn `I2S drops 0`; dòng `# net:` có `dropped 0` (nếu PC kết nối suốt).

**C. Mất kết nối**

- [ ] Đang `g`: đóng Ofdm33Monitor rồi mở lại → bộ thu không lỡ khung nào (so số khung với số phát), app vào lại được.
- [ ] Đang `g`: rút cáp mạng 10 s rồi cắm lại → UART có `# eth: link down`, `# eth: link up (1000 Mbps)`; bộ thu không lỡ khung; app PC tự kết nối lại (kết nối mới thay kết nối cũ).
- [ ] Lặp lại vài lần; `? ` trong `g` cho thấy `loop_max_us` không nhảy lên hàng trăm ms lúc rút/cắm.

**D. UART khi đang chạy**

- [ ] Trong `g` gõ `?` → in ngay một dòng `# g: ...`, `g` chạy tiếp.
- [ ] Gõ phím khác (vd `x`) → dừng ngay như rev 3.7, có dòng `stopped:`, rồi `> `.
- [ ] Ở menu: `r` → dấu nhắc `rmin [..]:`, gõ số + Enter (backspace dùng được); trong lúc đang gõ, Ofdm33Monitor vẫn nhận `alive`.
- [ ] `rx_log('s')`, `rx_log('g', ...)`, `rx_log('d', ...)` chạy như với rev 3.7.

## Những chỗ chưa chắc

- Chưa chạy script Vitis và chưa chạy trên bo: chỉ mới biên dịch + link thử bằng `aarch64-none-elf-gcc` với thư viện BSP của `zcu104_eth_plat` (sạch, không cảnh báo; kiểm tra disassembly: 0 lời gọi `outbyte` gốc).
- Tên template `empty_application` và việc `XILTIMER_tick_timer = psu_ttc_0` được chấp nhận phải xem trong log script.
- `link_check()` đọc thanh ghi `PHYSTS` (0x11) của TI DP83867 (PHY của ZCU104) để báo tốc độ. Nếu link lên lại ở tốc độ khác lúc khởi động (vd đổi sang switch 100 Mbps) thì phải khởi động lại app (cố ý không cấu hình lại GEM/clock trong vòng lặp vì hàm của BSP chặn vài giây).
- `n`, `l`, `m`, `d` vẫn chặn như rev 3.7 (chỉ chèn `net_idle()` vào vòng chờ), nên `loop_max` không đo trong lúc chạy chúng. `d` dài (hàng chục giây UART): gói mạng vẫn chạy nhưng bộ đệm UART lúc đó ở chế độ chờ (không mất byte).
- Bộ đếm `frame_no` / `i2s_dropped` phát hiện reset PL theo bước nhảy; nếu PL có thể rơi > 16384 mẫu I2S giữa hai lần đọc (vòng lặp > vài trăm ms) thì sẽ đếm nhầm. Bình thường vòng lặp chỉ vài ms.

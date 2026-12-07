# Prompt cho Claude Code: firmware ZCU104 gửi dữ liệu qua Ethernet (M3 rồi M4)

Dán phần dưới đây cho Claude Code, chạy trong thư mục `C:\Users\npcuo\Documents\ofdm33`. Làm **M3 trước**, chạy thử trên bo đạt tiêu chí rồi mới làm M4 (phần cuối prompt). M1 đã xong: template lwIP Echo Server chạy được trên bo, `ping 192.168.1.10` có trả lời.

---

## Prompt M3

Bối cảnh: repo `ofdm33` là bộ thu OFDM thủy âm trên ZCU104 (bare-metal A53, Vitis 2024.2). App hiện tại là `sw/ofdm33_app.c` (rev 3.7), menu qua UART. Lộ trình chi tiết nằm trong `eth/ofdm33_ethernet_lwip.md`, đọc mục M3 và Phụ lục A trước khi sửa. Phía PC đã có app `pc/Ofdm33Monitor` (C#) và bo giả `pc/Ofdm33Monitor/tools/fake_board.py`: định dạng gói phải khớp byte-đúng-byte với bo giả.

Ràng buộc:
- Làm trên nhánh git `eth-lwip` (tạo nếu chưa có). Không sửa gì trên nhánh chính; app rev 3.7 và bitstream hiện tại phải tái lập được.
- Không sửa PL. Chỉ dùng GEM3 có sẵn trong PS (kiểm tra `xparameters.h` có `XEMACPS`; nếu không có thì DỪNG và báo mình cần bật GEM3/MDIO3 trong Vivado).
- lwIP raw API (`lwip220`, `NO_SYS = 1`, DHCP tắt, IP tĩnh 192.168.1.10/24).
- Đã có sẵn workspace Vitis `C:\Users\npcuo\Documents\ofdm33_eth_ws` với platform `zcu104_eth_plat` (XSA hiện tại, BSP đã có `lwip220`, `lwip220_dhcp=false`, `XILTIMER_en_interval_timer=true`) và app mẫu `echo_test` đã chạy được trên bo. Dùng lại platform này: tạo app component mới `ofdm33_eth` bằng Vitis Python API, theo cách của `eth/vitis/create_eth_ws.py` (chạy bằng `C:\Xilinx2\Vitis\2024.2\bin\vitis.bat -s ...`; thông báo in ra phải là ASCII vì stdout là cp1252). Phần khởi tạo GEM/PHY/timer lấy từ `echo_test/src` (`main.c`, `platform_zynqmp.c`) làm mẫu.
- Nếu cần đổi thêm tham số BSP thì làm bằng script và ghi rõ vào báo cáo.

Việc cần làm:
1. **Rà `ofdm33_app.c` tìm mọi chỗ chặn** trong đường chạy lệnh `g`: chờ DMA bằng vòng `while`, `inbyte()`/`scanf` (đặc biệt dấu nhắc nhập `rmin`), `usleep`, `xil_printf` dài trong vòng lặp. Liệt kê ra trước (file:dòng, vì sao chặn, sửa thế nào) rồi DỪNG, chờ mình duyệt danh sách rồi mới sửa.
2. **Chuyển sang superloop không chặn** như khung trong mục M3: mỗi vòng gọi nhịp lwIP (`tcp_fasttmr`/`tcp_slowtmr` theo cờ), `xemacif_input()`, kiểm tra DMA `dma_bits` xong chưa (xong thì invalidate cache, nạp lại, xử lý khung), đọc phím UART không chặn (bộ đệm dòng, Enter mới xử lý), rồi `net_pump()`. Kết quả giải khung phải giống hệt rev 3.7.
3. **Gộp khởi tạo**: GIC chỉ khởi tạo MỘT lần, đăng ký cả ngắt DMA của app lẫn ngắt GEM và bộ định thời của lwIP. Tăng heap/stack trong linker script nếu cần.
4. **Viết `sw/net.c` + `sw/net.h`** với giao diện `net_init()`, `net_send(type, ptr, len)`, `net_pump()`; TCP server cổng 5000, chỉ 1 client; bộ đệm vòng 64 KB, đẩy cả gói hoặc bỏ cả gói (đếm `net_dropped`), không bao giờ chờ. Không gọi hàm lwIP trong ngắt; `err_cb` chỉ đặt `g_client = NULL`; gọi `tcp_output()` sau mỗi đợt `tcp_write`; chia nhỏ độ dài > 65535.
5. **Header 24 byte** đúng Phụ lục A: `"OF33"`, version 1, type, flags 0, `seq` (mọi loại chung một bộ đếm, tăng cả khi gói bị bỏ), `length`, `sample_counter` (u64). Little-endian, không cần `packed` nhưng thêm `_Static_assert(sizeof(pkt_hdr_t) == 24)`.
6. **Mỗi khung gửi 1 gói trạng thái** (type 3, `status_t` 24 byte đúng như mục M3: `frame_no`, `i2s_dropped`, `net_dropped`, `cfo_phase`, `crc_ok`, `gain_shift`, `viterbi_fixed`, `reserved`, `rmin`), thêm `_Static_assert(sizeof(status_t) == 24)`. Trường nào app chưa tính được thì gửi 0 và ghi chú lại. Khung CRC đúng thì gửi thêm type 2 là các byte payload sau Viterbi.
7. **Gói log mỗi giây** (type 4, ví dụ `alive uptime=12s frames=34 loop_max_us=850`) để app PC thấy bo còn sống cả khi chưa có tín hiệu.
8. **Đo thời gian vòng lặp lớn nhất** bằng `XTime_GetTime()`, in ra khi dừng lệnh `g` cùng các bộ đếm cũ.
9. UART giữ menu như cũ, mỗi khung chỉ 1 dòng ngắn.

Kiểm tra (mình chạy trên bo, bạn soạn sẵn checklist):
- Không mở app PC: phát 100 khung, chạy `g` → 100/100 khung, `i2s_dropped = 0`, như rev 3.7.
- Mở Ofdm33Monitor kết nối 192.168.1.10:5000 → mỗi khung một điểm CFO, `seq` liên tục, số liệu khớp dòng UART.
- Đóng/mở lại app PC, rút/cắm cáp giữa chừng → bộ thu không ảnh hưởng, app tự kết nối lại.
- Gõ lệnh UART khi đang chạy → phản hồi ngay. Thời gian vòng lặp lớn nhất ở mức vài ms.

Cuối cùng: tóm tắt thay đổi theo file, các thay đổi BSP đã làm (nếu có), cách build và chạy app `ofdm33_eth`, và những chỗ bạn chưa chắc.

---

## Prompt M4 (sau khi M3 đạt)

Tiếp nhánh `eth-lwip`. Đọc mục M4 trong lộ trình.

1. **Bước 0, chưa sửa code:** đọc RTL `axis_tap_pkt` và block design (Tcl trong `tcl/`), trả lời: khi `dma_raw` chưa được nạp lại thì nhánh tap bỏ mẫu hay giữ backpressure? Nếu giữ thì AXIS Broadcaster có chặn luôn nhánh đồng bộ không? FIFO sau tap sâu bao nhiêu mẫu, tức CPU có bao nhiêu ms để nạp lại DMA? Báo kết luận trước khi viết code.
2. Chạy `dma_raw` liên tục (bật `tap_enable`, bit 6 `gpio_cfg`) với 2 bộ đệm ping-pong 16 KB: xong thì invalidate cache, nạp lại bộ đệm kia ngay, rồi `net_send(1, buf, 16384)` với `sample_counter` = tổng số mẫu đã nhận trước gói này (PS tự đếm). Tuyệt đối không nạp lại DMA vào bộ đệm đang được đọc.
3. Tăng bộ đệm vòng lên khoảng 1 MB.
4. Kiểm tra (mình chạy): ghi 1 giờ bằng Ofdm33Monitor → `gaps.log` rỗng, `i2s_dropped = 0`, `net_dropped = 0`, `baseband.bin` = 115 200 000 byte. Tắt app PC 1 phút rồi bật lại → chỗ hở `sample_counter` = `net_dropped × 4096`, bộ thu không ảnh hưởng. Giải `baseband.bin` bằng bộ thu tham chiếu MATLAB, số khung CRC đúng khớp `frames.csv`.

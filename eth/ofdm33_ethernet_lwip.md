# Lộ trình học: đưa dữ liệu từ ZCU104 lên PC qua Ethernet (lwIP bare-metal)

> **Phạm vi:** nhánh học thêm, **không thuộc đồ án tốt nghiệp**. Làm trên nhánh git riêng; giữ nguyên app rev 3.7 và bitstream hiện tại để tái lập được các số đo trong quyển.
>
> **Cách dùng file này ở chat khác:** dán file vào, nói đang ở mốc nào (M0…M5) và gặp gì. Quy ước của project: việc sửa code do Claude Code làm theo prompt, chat chỉ soạn prompt, giải thích và rà kết quả.

---

## 0. Bối cảnh hệ thống (để chat khác hiểu ngay)

| Mục | Hiện trạng |
|---|---|
| Bo | ZCU104 (Zynq UltraScale+ XCZU7EV), Vivado/Vitis 2024.2 |
| Thu tín hiệu | BII-7511H → NE5532 → PCM1808 (96 kHz, I2S 24 bit) → PL |
| Chuỗi PL | I2S Receiver → `i2s_ch_sel` → DDS + Complex Multiplier (−33 kHz) → FIR ↓12 → baseband phức 8 kHz → AXIS Broadcaster → (a) `axis_tap_pkt` → FIFO → **AXI DMA `dma_raw`**; (b) `ofdm_sync_sc` ↔ CORDIC → CORDIC quay → FFT 128 → `ofdm_eq_ctrl` → Y·H* → `ofdm_qpsk_demap` → FIFO → **AXI DMA `dma_bits`** |
| `dma_raw` | baseband thô int16 I/Q xen kẽ, 8 kHz, gói 4096 mẫu (16 KB, 512 ms) khi bật `tap_enable` (bit 6 của `gpio_cfg`) |
| `dma_bits` | bit cứng của mỗi khung (360 ms/khung), A53 chạy Viterbi + CRC |
| PS | app bare-metal trên A53 (`sw/ofdm33_app.c`), menu UART qua Tera Term: `g` chạy bộ thu, `n` đo nhiễu, `l` đo mức tone, `d` dump 4 gói baseband, `r` đặt `rmin`, `+`/`-` gain, `c` đổi kênh |
| Lấy dữ liệu hiện nay | lệnh `d` in baseband dạng chữ qua UART → lưu `log.txt` → MATLAB `read_uart_dump`; các script đo (`test_vitri.m`, `rx_log`…) đọc UART |
| Thanh ghi trạng thái | `gpio_stat`: số khung sync, pha CFO (2¹³ = π), số khung demap, **số mẫu I2S bị rơi** |

**Vấn đề cần giải quyết:** UART 115200 baud chỉ chuyển được khoảng 11,5 kB/s và `xil_printf` chặn CPU trong lúc gửi. Dump dữ liệu lớn qua UART vừa chậm vừa làm bộ thu ngừng xử lý.

**Mục tiêu:** tách hai đường.

```
                    ┌── UART (chậm, chữ) ────────► Tera Term
ZCU104 (PS, A53) ───┤      lệnh menu, 1 dòng trạng thái/khung, báo lỗi
                    │
                    └── Ethernet TCP (nhanh, nhị phân) ──► App trên PC
                           baseband thô, trạng thái khung      vẽ thời gian thực + lưu file
```

### Băng thông cần thiết

| Luồng | Tốc độ | So với UART 115200 | So với Gigabit Ethernet |
|---|---|---|---|
| Trạng thái khung (48 B / 360 ms) | ~0,13 kB/s | thoải mái | không đáng kể |
| Baseband 8 kHz, int16 I/Q | 32 kB/s (256 kbit/s) | gấp 3 lần | ~0,03 % |
| Mẫu ADC thô 96 kHz, 32 bit (nếu sau này thêm tap trong PL) | 384 kB/s (≈3 Mbit/s) | gấp 33 lần | ~0,3 % |

Tham khảo: Xilinx đo lwIP raw mode trên ZCU102 (A53 1,1 GHz) đạt khoảng 948 Mbit/s mỗi chiều. Nhu cầu ở đây nhỏ hơn hàng trăm lần, nên khó khăn **không nằm ở tốc độ** mà ở việc ghép lwIP vào app sẵn có mà không làm hỏng bộ thu.

---

## 1. Kiến thức nền cần nắm trước

**Ethernet trên ZCU104.** Khối MAC Ethernet nằm sẵn trong PS (GEM3, chân MIO 64–77). MAC nói chuyện với chip PHY TI DP83867 qua giao diện RGMII; PHY lo phần điện trên cáp và nối ra cổng RJ45. MAC cấu hình PHY qua hai dây MDIO/MDC (tốc độ 10/100/1000, tự thỏa thuận). Không phải viết gì trong PL.

**IP, cổng, TCP, UDP.** Mỗi máy có địa chỉ IP (bo: 192.168.1.10, PC: 192.168.1.100). Mỗi ứng dụng nghe trên một cổng (port). TCP là kết nối tin cậy: dữ liệu không mất, đúng thứ tự, tự truyền lại khi lỗi. UDP gửi từng gói rời, có thể mất, không có kết nối.

**TCP là luồng byte, không phải luồng gói.** Gửi 3 lần mỗi lần 100 byte, bên nhận có thể đọc ra 1 lần 300 byte hoặc 7 lần lẻ tẻ. Vì vậy dữ liệu phải có **header chứa độ dài** để bên nhận tự tách gói. Đây là lỗi số một của người mới.

**lwIP.** Thư viện TCP/IP nhỏ cho hệ nhúng. Vitis 2024.2 đi kèm `lwip220` (lwIP 2.2.0). Có hai kiểu dùng:

| Kiểu | Đặc điểm | Dùng khi |
|---|---|---|
| **Raw API** (`NO_SYS = 1`) | không cần hệ điều hành, lập trình bằng hàm callback, nhanh nhất | bare-metal (trường hợp này) |
| Socket API | giống `socket()/send()/recv()` trên PC, cần FreeRTOS | khi đã dùng RTOS |

Các khái niệm của raw API:

- `struct tcp_pcb`: "khối điều khiển" của một kết nối, giống một tay cầm.
- **Callback:** lwIP gọi hàm của bạn khi có sự kiện: có kết nối mới (`tcp_accept`), có dữ liệu đến (`tcp_recv`), dữ liệu đã được bên kia xác nhận (`tcp_sent`), kết nối lỗi (`tcp_err`).
- `struct pbuf`: bộ đệm gói của lwIP. Nhận xong phải `pbuf_free()`, nếu không sẽ rò bộ nhớ.
- **Bộ định thời:** TCP cần được "gõ nhịp" đều (khoảng 250 ms và 500 ms) để truyền lại, đóng kết nối treo… Template dùng một ngắt định kỳ đặt cờ, vòng lặp chính thấy cờ thì gọi `tcp_fasttmr()` / `tcp_slowtmr()`.
- `xemacif_input()`: lấy các gói Ethernet đã nhận từ bộ đệm DMA của GEM đưa vào lwIP. **Phải gọi thường xuyên** trong vòng lặp chính.

**Superloop.** Bare-metal không có luồng. Mọi việc chạy trong một vòng `while(1)`, mỗi việc làm một chút rồi nhường. Quy tắc vàng: **không việc nào được đứng chờ lâu**, kể cả `xil_printf` dài, chờ DMA, chờ người gõ phím.

**Cache.** A53 có cache dữ liệu. DMA ghi thẳng vào DDR, nên trước khi CPU đọc bộ đệm DMA phải `Xil_DCacheInvalidateRange()`. Driver Ethernet của Xilinx tự lo phần cache của nó; phần bộ đệm `dma_raw`/`dma_bits` là việc của app.

---

## M0. Chuẩn bị

**Phần cứng**

- Cáp mạng thường, cắm thẳng ZCU104 ↔ PC (không cần switch, không cần cáp chéo).
- PC cần cổng Gigabit Ethernet; laptop không có RJ45 thì dùng bộ chuyển USB 3.0 → Gigabit.
- Cổng UART vẫn cắm như cũ để xem thông báo.

**Kiểm tra XSA đã có Ethernet chưa**

1. Trong platform Vitis hiện tại, mở `xparameters.h`, tìm chuỗi `XEMACPS` (hoặc `ethernet`). Có → XSA đã bật GEM3.
2. Hoặc trong Vivado: mở khối `zynq_ps` → *I/O Configuration* → *GEM 3* và *MDIO 3* phải được tích. Preset ZCU104 thường đã bật.
3. Nếu chưa bật: bật GEM3 + MDIO3, **validate, generate, export XSA**. Logic PL không đổi.

**Cấu hình mạng PC (Windows)**

1. *Settings → Network → Ethernet → Edit IP*: Manual, IPv4 `192.168.1.100`, mask `255.255.255.0`, để trống gateway và DNS.
2. Cài công cụ: **iperf2** (không phải iperf3, xem M2), **ncat** (đi kèm Nmap) hoặc PuTTY.
3. Windows Firewall: khi thử thì cho phép ứng dụng (iperf, app của bạn) trên mạng *Private*, hoặc tạm tắt firewall cho card mạng này.

**Git:** tạo nhánh `eth-lwip` từ trạng thái hiện tại. Mọi thứ trong lộ trình này nằm trên nhánh đó.

---

## M1. Chạy lwIP Echo Server độc lập

**Mục tiêu:** bo và PC "nói chuyện" được với nhau qua Ethernet, chưa đụng tới app OFDM.

**Vì sao làm riêng trước:** tách lỗi. Nếu ghép thẳng vào app mà không chạy, sẽ không biết do cáp, do IP, do PHY, do BSP hay do code của mình. Echo server là chương trình mẫu của Xilinx, đã chạy được trên bo họ ZCU10x, nên nếu nó không chạy thì lỗi chắc chắn nằm ở phần cứng hoặc cấu hình mạng.

### Các bước (Vitis Unified IDE 2024.2)

1. **Tạo platform mới** từ XSA hiện tại (hoặc XSA mới nếu vừa bật GEM3). Domain: `standalone` trên `psu_cortexa53_0`. Nên tạo workspace riêng, không dùng chung với app OFDM.
2. **Thêm thư viện lwIP vào BSP:** mở *platform → standalone domain → Board Support Package → Libraries*, tích `lwip220`.
3. **Cấu hình lwIP cho nối thẳng PC:**
   - `lwip220_dhcp = false` (nối thẳng không có máy cấp IP; để `true` thì bo chờ DHCP hết thời gian rồi mới lùi về 192.168.1.10).
   - Nếu Vitis báo thiếu bộ định thời: trong thư viện `xiltimer` bật `XILTIMER_en_interval_timer = true` (template dùng nó tạo ngắt định kỳ cho TCP).
   - Build lại platform.
4. **Tạo app từ template:** *Examples → Embedded Software Examples → lwIP Echo Server → Create Application Component from Template*, chọn platform vừa tạo.
5. **Build và chạy qua JTAG** như app OFDM (bo ở chế độ boot JTAG).
6. **Mở Tera Term** (115200) để xem thông báo khởi động.

(Vitis Classic: tương tự, thêm `lwip220` trong *BSP Settings*, tạo *New Application Project* chọn template *lwIP Echo Server*.)

### Đọc thông báo trên UART

Thông báo có dạng như sau (chi tiết khác nhau theo phiên bản):

```
-----lwIP TCP echo server ------
Start PHY autonegotiation
Waiting for PHY to complete autonegotiation.
autonegotiation complete
link speed for phy address 12: 1000
Board IP:       192.168.1.10
Netmask :       255.255.255.0
Gateway :       192.168.1.1
TCP echo server started @ port 7
```

Ý nghĩa: PHY đã thỏa thuận xong tốc độ 1000 Mbit/s với card mạng PC, lwIP đã nhận IP, server đang nghe ở cổng 7. Đèn ở cổng RJ45 cũng phải sáng.

### Kiểm tra từ PC

```powershell
ping 192.168.1.10                 # phải có trả lời, thời gian < 1 ms
ncat 192.168.1.10 7               # gõ chữ, Enter → bo gửi lại đúng chữ đó
```

Hoặc PuTTY: *Connection type: Raw*, host 192.168.1.10, port 7.

### Đọc hiểu code template (phần đáng học nhất của M1)

`main.c`, rút gọn:

```c
init_platform();                       // cache, UART, GIC, bộ định thời
lwip_init();                           // khởi tạo stack
xemac_add(netif, &ipaddr, &netmask, &gw, mac, PLATFORM_EMAC_BASEADDR);  // gắn GEM3 vào lwIP
netif_set_default(netif);
platform_enable_interrupts();          // bật ngắt (GEM + bộ định thời)
netif_set_up(netif);
start_application();                   // mở cổng nghe (echo.c)

while (1) {                            // superloop
    if (TcpFastTmrFlag) { tcp_fasttmr(); TcpFastTmrFlag = 0; }   // mỗi ~250 ms
    if (TcpSlowTmrFlag) { tcp_slowtmr(); TcpSlowTmrFlag = 0; }   // mỗi ~500 ms
    xemacif_input(netif);              // đưa gói đã nhận vào lwIP
    transfer_data();                   // việc của ứng dụng (echo: rỗng)
}
```

`echo.c`, rút gọn:

```c
int start_application(void) {
    struct tcp_pcb *pcb = tcp_new_ip_type(IPADDR_TYPE_ANY);
    tcp_bind(pcb, IP_ANY_TYPE, 7);     // gắn vào cổng 7
    pcb = tcp_listen(pcb);             // chuyển sang trạng thái nghe
    tcp_accept(pcb, accept_callback);  // có kết nối mới thì gọi accept_callback
    return 0;
}

static err_t accept_callback(void *arg, struct tcp_pcb *newpcb, err_t err) {
    tcp_recv(newpcb, recv_callback);   // kết nối này có dữ liệu thì gọi recv_callback
    return ERR_OK;
}

static err_t recv_callback(void *arg, struct tcp_pcb *tpcb, struct pbuf *p, err_t err) {
    if (p == NULL) {                   // PC đóng kết nối
        tcp_close(tpcb);
        tcp_recv(tpcb, NULL);
        return ERR_OK;
    }
    tcp_recved(tpcb, p->len);          // báo lwIP đã đọc xong → mở lại cửa sổ nhận
    if (tcp_sndbuf(tpcb) > p->len)     // còn chỗ trong bộ đệm gửi?
        tcp_write(tpcb, p->payload, p->len, 1);   // gửi lại (cờ 1 = chép dữ liệu)
    pbuf_free(p);                      // trả bộ đệm cho lwIP
    return ERR_OK;
}
```

Những điều rút ra từ đoạn code này:

- Không có hàm nào đứng chờ. Mọi việc xảy ra trong callback, callback chạy rất nhanh rồi trả về.
- Dữ liệu nhận được phải `pbuf_free()`; phải `tcp_recved()` thì PC mới gửi tiếp được.
- Trước khi gửi phải kiểm tra `tcp_sndbuf()`.
- Template dùng `p->len` (chỉ pbuf đầu). Nếu gói dài bị chia thành chuỗi pbuf thì phải dùng `p->tot_len` và duyệt `p->next`; đây là chỗ template đơn giản hóa.

### Tiêu chí đạt

- `ping` có trả lời, echo qua `ncat` đúng từng ký tự.
- Rút cáp rồi cắm lại, kết nối mới vẫn được chấp nhận.

### Lỗi hay gặp

| Hiện tượng | Nguyên nhân thường gặp |
|---|---|
| Kẹt ở "Waiting for PHY…" | cáp hỏng hoặc chưa cắm, card mạng PC bị tắt, XSA chưa bật GEM3/MDIO3 |
| Có IP nhưng `ping` không trả lời | PC khác dải IP (phải 192.168.1.x), PC đang dùng Wi-Fi cùng dải 192.168.1.x (đổi bo và PC sang 192.168.10.x) |
| Khởi động chậm hàng chục giây | DHCP còn bật, đang chờ hết thời gian |
| Link chỉ 100 Mbit/s | cáp loại cũ hoặc bộ chuyển USB 2.0; vẫn đủ dùng cho nhu cầu ở đây |

### Câu hỏi tự kiểm tra

1. Nếu bỏ dòng `pbuf_free(p)` thì sau một lúc chuyện gì xảy ra?
2. Vì sao phải gọi `xemacif_input()` trong vòng lặp, không đặt nó vào ngắt rồi thôi?
3. Nếu `transfer_data()` chứa một vòng chờ 2 giây thì `ping` sẽ thế nào?

<details><summary>Gợi ý đáp án</summary>

1. Hết pbuf, lwIP không nhận được gói nào nữa; kết nối treo.
2. Ngắt của GEM chỉ đưa khung vào bộ đệm; việc xử lý giao thức (tốn thời gian) được đẩy ra vòng lặp chính để hàm ngắt ngắn. Không gọi thì gói nằm im trong bộ đệm.
3. `ping` trễ tới 2 giây hoặc mất, vì không ai xử lý gói trong lúc chờ. Đây chính là hậu quả của việc chặn superloop.

</details>

**Bài tập thêm:** sửa `recv_callback` để đổi chữ thường thành chữ hoa trước khi gửi lại; hoặc khi có kết nối mới thì gửi ngay một dòng chào.

---

## M2. Đo thông lượng bằng iperf2

**Mục tiêu:** biết "trần" tốc độ của bo, và hiểu tham số lwIP ảnh hưởng thế nào.

**Vì sao cần:** khi ghép vào app mà dữ liệu chậm hoặc mất, cần một con số chuẩn để so: nếu template đạt hàng trăm Mbit/s mà app chỉ đạt vài trăm kbit/s, thì lỗi nằm ở code của mình chứ không phải ở lwIP hay phần cứng.

### Chiều truyền là quan trọng

| Template trên bo | Bo đóng vai | Dữ liệu chạy | Lệnh trên PC |
|---|---|---|---|
| lwIP TCP Perf **Server** | server, nghe cổng 5001 | PC → bo (đo khả năng **nhận** của bo) | `iperf -c 192.168.1.10 -i 5 -t 30` |
| lwIP TCP Perf **Client** | client, tự kết nối tới PC | bo → PC (đo khả năng **gửi** của bo) | `iperf -s -i 5` (chạy trước khi chạy app trên bo) |

Bài toán thực tế là bo **gửi** dữ liệu lên PC, nên con số quan trọng là của **Perf Client**. Nên chạy cả hai để hiểu.

### Các bước

1. Tạo app từ template *lwIP TCP Perf Server* trên cùng platform M1, chạy, đo từ PC.
2. Tạo app từ template *lwIP TCP Perf Client*. Sửa địa chỉ server trong code template thành IP của PC (192.168.1.100; tìm macro địa chỉ server trong file header của template). Trên PC chạy `iperf -s -i 5` **trước**, rồi mới chạy app trên bo.
3. Ghi lại kết quả mỗi lần (Mbit/s), kèm cấu hình BSP đang dùng.

### Lưu ý về iperf

- Template của Xilinx **chỉ tương thích iperf2**. iperf3 dùng giao thức điều khiển khác, sẽ không kết nối được.
- Khi PC làm server (Perf Client trên bo), Windows Firewall phải cho phép iperf nhận kết nối vào cổng 5001.
- Xilinx ghi nhận Perf Client không chạy lại được nếu không reset nguồn bo; nếu lần chạy thứ hai không kết nối, hãy reset bo.

### Thí nghiệm nên làm (để học, không bắt buộc)

Thay đổi trong BSP lwIP rồi đo lại:

| Tham số | Ý nghĩa | Thử |
|---|---|---|
| `tcp_snd_buf` (`TCP_SND_BUF`) | bộ đệm gửi của mỗi kết nối | giảm còn 8 KB, tăng lên 64 KB |
| `tcp_wnd` (`TCP_WND`) | cửa sổ nhận, giới hạn lượng dữ liệu "đang bay" | tương tự |
| `mem_size`, `pbuf_pool_size` | bộ nhớ tổng của lwIP | tăng khi tăng hai tham số trên |

Tên hiển thị trong Vitis 2024.2 có tiền tố `lwip220_` (ví dụ `lwip220_pbuf_pool_size`).

Quan sát được: bộ đệm nhỏ thì thông lượng thấp, vì TCP phải chờ xác nhận trước khi gửi tiếp. Đây là quan hệ "thông lượng ≈ cửa sổ / thời gian khứ hồi".

### Tiêu chí đạt

- Cả hai chiều đạt vài chục Mbit/s trở lên. Nhu cầu thật chỉ khoảng 0,26 Mbit/s (baseband) đến 3 Mbit/s (ADC thô), nên dư hàng chục đến hàng trăm lần.
- Ghi được bảng "tham số BSP → thông lượng" để dùng lại ở M3.

### Câu hỏi tự kiểm tra

1. Vì sao con số của Perf Client mới là con số cần quan tâm?
2. Nếu `TCP_SND_BUF` = 8 KB và thời gian khứ hồi là 0,5 ms thì thông lượng tối đa xấp xỉ bao nhiêu?
3. Vì sao không dùng iperf3 được?

<details><summary>Gợi ý đáp án</summary>

1. Vì dữ liệu thật đi từ bo lên PC, tức bo là bên gửi.
2. Khoảng 8 KB / 0,5 ms ≈ 16 MB/s ≈ 130 Mbit/s, vẫn dư rất nhiều so với nhu cầu.
3. iperf3 dùng giao thức điều khiển riêng không tương thích với iperf2; template của Xilinx cài đặt phía iperf2.

</details>

---

## M3. Ghép lwIP vào app OFDM, chỉ gửi gói trạng thái

**Mục tiêu:** app OFDM vừa chạy bộ thu như cũ, vừa có lwIP. Mỗi khung gửi lên PC một gói trạng thái nhỏ (48 byte: header 24 + payload 24).

**Vì sao chỉ gửi trạng thái trước:** lượng dữ liệu rất nhỏ, nên nếu bộ thu bắt đầu rơi mẫu hay mất khung thì nguyên nhân chắc chắn là **cách ghép** (vòng lặp bị chặn, ngắt xung đột), không phải băng thông. Đây là mốc khó nhất và tốn công nhất của cả lộ trình.

### Kiến trúc kết nối

Bo làm **TCP server** (nghe cổng 5000), PC làm **client** chủ động kết nối tới. Lý do:

- Bo không cần biết IP của PC; PC tắt bật app, kết nối lại lúc nào cũng được.
- Khi chưa có PC kết nối, bo vẫn chạy bộ thu bình thường, chỉ không gửi gì.
- Chỉ cho phép **một** client tại một thời điểm cho đơn giản.

### Thay đổi 1: chuyển app sang superloop không chặn

Đây là việc chính. Cần rà toàn bộ app tìm những chỗ đứng chờ:

| Chỗ chặn thường gặp | Cách sửa |
|---|---|
| Chờ DMA xong (`while (XAxiDma_Busy(...))`) | mỗi vòng chỉ *kiểm tra* DMA xong chưa; xong thì xử lý và nạp lại, chưa thì đi tiếp |
| Đọc phím bằng hàm chặn (`inbyte()`, `scanf`), nhất là dấu nhắc nhập số khi đặt `rmin` | kiểm tra `XUartPs_IsReceiveData()`; có ký tự thì đưa vào bộ đệm dòng, gặp Enter mới xử lý lệnh |
| `xil_printf` dài, dump dữ liệu qua UART | rút còn 1 dòng/khung; dữ liệu lớn chuyển sang Ethernet (M4) |
| `usleep`/`sleep` để chờ | thay bằng so sánh thời gian (`XTime_GetTime()`) |

Khung vòng lặp sau khi sửa:

```c
while (1) {
    /* 1. Nhịp của lwIP */
    if (TcpFastTmrFlag) { tcp_fasttmr(); TcpFastTmrFlag = 0; }
    if (TcpSlowTmrFlag) { tcp_slowtmr(); TcpSlowTmrFlag = 0; }
    xemacif_input(netif);

    /* 2. Bộ thu: chỉ kiểm tra, không chờ */
    if (bits_dma_done()) {
        invalidate_bits_buffer(cur);         /* Xil_DCacheInvalidateRange */
        rearm_bits_dma(1 - cur);             /* nạp lại ngay vào bộ đệm còn lại (ping-pong) */
        process_frame(cur);                  /* Viterbi, CRC: như app cũ */
        cur = 1 - cur;
        net_send(PKT_STATUS, &st, sizeof st);/* chỉ đẩy vào bộ đệm vòng */
        print_one_line(&st);                 /* 1 dòng ngắn trên UART */
    }

    /* 3. Menu UART không chặn */
    if (XUartPs_IsReceiveData(UART_BASE))
        uart_feed(XUartPs_RecvByte(UART_BASE));

    /* 4. Gửi phần dữ liệu đang chờ lên TCP */
    net_pump();
}
```

Hai bộ đệm ping-pong: DMA ghi vào bộ đệm này trong lúc CPU xử lý bộ đệm kia, nên thời gian Viterbi không làm chậm việc nạp lại DMA. Nếu app cũ xử lý xong rồi mới nạp lại thì giữ cách cũ cũng được, miễn thời gian xử lý ngắn hơn lượng dữ liệu FIFO trong PL chứa được.

### Thay đổi 2: gộp phần khởi tạo

Template lwIP và app OFDM đều có code khởi tạo riêng. Phải gộp lại thành **một** trình tự:

1. Cache, UART.
2. **GIC: chỉ khởi tạo một lần.** Tùy phiên bản, template khởi tạo GIC trong `platform_zynqmp.c` hoặc qua hàm bao `XSetupInterruptSystem`. Nếu app cũng khởi tạo GIC cho DMA, hai lần khởi tạo sẽ xóa đăng ký ngắt của nhau: hoặc lwIP không nhận gói, hoặc DMA mất ngắt.
3. Bộ định thời cho lwIP.
4. DMA, GPIO của app.
5. `lwip_init()`, `xemac_add()`, mở cổng nghe.
6. Bật ngắt.

Đồng thời tăng heap/stack trong linker script nếu lwIP cần (template thường đã ghi yêu cầu này).

### Thay đổi 3: module mạng riêng (`net.c`)

Gom toàn bộ lwIP vào một file với giao diện nhỏ, phần còn lại của app không gọi lwIP trực tiếp:

```c
void net_init(void);                                  /* khởi tạo, mở cổng 5000 */
int  net_send(uint8_t type, const void *p, uint32_t n);/* đẩy 1 gói vào bộ đệm vòng; trả 0 nếu bỏ */
void net_pump(void);                                  /* gọi mỗi vòng lặp */
```

Phần lõi:

```c
static struct tcp_pcb *g_client = NULL;     /* NULL khi chưa có PC */

static void err_cb(void *arg, err_t err) {
    g_client = NULL;                        /* pcb đã bị lwIP giải phóng, KHÔNG dùng lại */
}

static err_t recv_cb(void *arg, struct tcp_pcb *pcb, struct pbuf *p, err_t err) {
    if (p == NULL) {                        /* PC đóng kết nối */
        tcp_close(pcb);
        g_client = NULL;
        return ERR_OK;
    }
    tcp_recved(pcb, p->tot_len);            /* giai đoạn này bỏ qua dữ liệu từ PC */
    pbuf_free(p);
    return ERR_OK;
}

static err_t accept_cb(void *arg, struct tcp_pcb *pcb, err_t err) {
    if (g_client != NULL) { tcp_abort(pcb); return ERR_ABRT; }  /* chỉ 1 client */
    g_client = pcb;
    tcp_err(pcb, err_cb);
    tcp_recv(pcb, recv_cb);
    return ERR_OK;
}

void net_pump(void) {
    if (g_client == NULL) return;
    uint8_t *ptr;
    uint32_t n;
    while ((n = ring_peek(&ptr)) > 0) {     /* đoạn dữ liệu liền kề trong bộ đệm vòng */
        uint32_t room = tcp_sndbuf(g_client);
        if (n > room)  n = room;
        if (n > 0xFFFF) n = 0xFFFF;         /* tcp_write nhận độ dài u16 */
        if (n == 0) break;                  /* bộ đệm TCP đầy: lần sau gửi tiếp */
        if (tcp_write(g_client, ptr, (u16_t)n, TCP_WRITE_FLAG_COPY) != ERR_OK) break;
        ring_consume(n);
    }
    tcp_output(g_client);                   /* đẩy đi ngay, không chờ bộ định thời */
}
```

**Bộ đệm vòng (ring buffer)** nằm giữa bộ thu và TCP: bộ thu đẩy vào bất cứ lúc nào, TCP lấy ra khi có chỗ. Vì cả hai phía đều chạy trong vòng lặp chính (không có ngắt nào ghi vào), không cần khóa. Quy tắc:

- Đẩy **cả gói hoặc không gì cả** (header + payload), không bao giờ nửa gói, để PC luôn tách gói được.
- Khi đầy (PC chưa kết nối hoặc đọc chậm): bỏ gói mới, tăng `net_dropped`, **không chờ**.
- Kích thước: DDR của PS có 2 GB, nên vài MB là thoải mái. Giai đoạn này 64 KB là đủ.

### Gói trạng thái

Định dạng header ở Phụ lục A. Payload gợi ý (mọi trường căn đúng biên, không cần `packed`):

```c
typedef struct {
    uint32_t frame_no;       /* số khung đã sync (gpio_stat) */
    uint32_t i2s_dropped;    /* số mẫu I2S bị rơi (gpio_stat) */
    uint32_t net_dropped;    /* số gói bỏ vì bộ đệm vòng đầy */
    int16_t  cfo_phase;      /* 2^13 = π */
    uint8_t  crc_ok;         /* 1 = CRC đúng */
    uint8_t  gain_shift;
    uint16_t viterbi_fixed;  /* số bit kênh Viterbi đã sửa */
    uint16_t reserved;
    uint32_t rmin;
} status_t;                  /* 24 byte */
```

### Công cụ thử phía PC (chưa cần giao diện)

Một script Python nhỏ đủ để kiểm tra M3:

```python
import socket, struct

HDR = struct.Struct('<4sBBHIIQ')    # magic, version, type, flags, seq, length, sample_counter = 24 byte

def read_exact(s, n):
    buf = bytearray()
    while len(buf) < n:
        chunk = s.recv(n - len(buf))
        if not chunk:
            raise ConnectionError('bo đóng kết nối')
        buf += chunk
    return bytes(buf)

s = socket.create_connection(('192.168.1.10', 5000))
last = None
while True:
    magic, ver, typ, flags, seq, length, sc = HDR.unpack(read_exact(s, HDR.size))
    if magic != b'OF33':
        raise ValueError('mất đồng bộ header')
    payload = read_exact(s, length)
    if last is not None and seq != last + 1:
        print(f'MẤT GÓI: {last} -> {seq}')
    last = seq
    if typ == 3:  # trạng thái
        frame_no, i2s_drop, net_drop, cfo, crc, gain, fixed, _, rmin = \
            struct.unpack('<IIIhBBHHI', payload)
        print(f'khung {frame_no}: CRC {"OK" if crc else "BAD"}, '
              f'CFO {cfo / 8192 * 62.5:+.2f} Hz, sửa {fixed}, rơi I2S {i2s_drop}')
```

### Đo thời gian vòng lặp

Thêm bộ đo bằng `XTime_GetTime()` (bộ đếm toàn cục của A53, `COUNTS_PER_SECOND` tick/giây): ghi thời gian **lớn nhất** của một vòng lặp, in ra khi dừng lệnh `g` cùng với các bộ đếm cũ. Con số này cho biết app có chỗ nào còn chặn hay không. Mục tiêu: vài ms trở xuống.

### Quy trình kiểm tra

1. **Không cắm PC:** phát 100 khung từ MATLAB, chạy `g`. Kết quả phải như rev 3.7: 100/100 khung, 0 mẫu I2S rơi.
2. **Cắm PC, chạy script:** mỗi khung có một dòng trên PC, `seq` liên tục, nội dung khớp dòng in trên UART.
3. **Ngắt kết nối giữa chừng:** tắt script rồi chạy lại khi bộ thu đang chạy. Bộ thu không bị ảnh hưởng, script nhận tiếp được.
4. **Rút cáp mạng giữa chừng:** bộ thu vẫn chạy, cắm lại thì PC kết nối lại được.
5. **Gõ lệnh UART** trong lúc đang chạy: menu vẫn phản hồi ngay.

### Tiêu chí đạt

0 mẫu I2S rơi, kết quả khung giống rev 3.7, thời gian vòng lặp lớn nhất ở mức ms, kết nối lại được nhiều lần.

### Lỗi hay gặp

| Lỗi | Hậu quả | Cách tránh |
|---|---|---|
| Gọi hàm lwIP trong hàm ngắt | treo hoặc hỏng bộ nhớ ngẫu nhiên, rất khó tìm | raw API không an toàn với ngắt; mọi lời gọi lwIP chỉ trong vòng lặp chính |
| Dùng `pcb` sau khi `tcp_err` được gọi | treo | trong `err_cb` chỉ đặt `g_client = NULL` |
| Quên `tcp_output()` | dữ liệu trễ tới ~250 ms (chờ bộ định thời) | gọi sau mỗi đợt `tcp_write` |
| `tcp_write` với độ dài > 65535 | bị cắt cụt âm thầm | chia nhỏ (như `net_pump` ở trên) |
| Khởi tạo GIC hai lần | mất ngắt Ethernet hoặc DMA | gộp một chỗ |
| Không invalidate cache trước khi đọc bộ đệm DMA | đọc dữ liệu cũ | `Xil_DCacheInvalidateRange` ngay khi DMA xong |
| `xil_printf` trong callback | chặn cả lwIP lẫn bộ thu | không in trong callback |
| Chờ khi bộ đệm vòng đầy | bộ thu dừng theo PC | bỏ gói và đếm |

### Câu hỏi tự kiểm tra

1. Vì sao bo làm server mà không làm client?
2. Nếu PC tắt app 10 phút thì bộ đệm vòng và bộ thu thế nào?
3. Trong `err_cb`, vì sao không được gọi `tcp_close(pcb)`?

<details><summary>Gợi ý đáp án</summary>

1. Bo không cần biết IP của PC, PC kết nối lại lúc nào cũng được, bo không phải xử lý việc kết nối thất bại.
2. Bộ đệm vòng đầy, gói mới bị bỏ và `net_dropped` tăng; bộ thu vẫn chạy bình thường vì không ai chờ.
3. Khi `tcp_err` được gọi, lwIP đã giải phóng `pcb`; gọi thêm hàm trên nó là dùng bộ nhớ đã giải phóng.

</details>

---

## M4. Gửi baseband thô liên tục, PC lưu file

**Mục tiêu:** luồng baseband 8 kHz đi liên tục từ `dma_raw` lên PC, được ghi thành file mà MATLAB đọc được, chạy 1 giờ không mất mẫu.

### Bước 0: hiểu nhánh tap trong PL trước khi viết code

Nhánh thô đi qua `AXIS Broadcaster → axis_tap_pkt → AXIS Data FIFO → dma_raw`. Cần trả lời hai câu hỏi bằng cách đọc RTL `axis_tap_pkt` và block design:

1. **Khi DMA chưa được nạp lại, `axis_tap_pkt` bỏ mẫu hay giữ (backpressure)?** AXIS Broadcaster chỉ nhận mẫu mới khi *tất cả* đầu ra đều sẵn sàng. Nếu nhánh tap giữ lại, nó có thể **chặn luôn nhánh đồng bộ**, và bộ thu rơi mẫu chỉ vì CPU nạp DMA chậm. Nếu nhánh tap tự bỏ mẫu thì bộ thu an toàn, nhưng file thu được có chỗ hở.
2. **FIFO sâu bao nhiêu?** Độ sâu D mẫu cho CPU một khoảng D/8000 giây để nạp lại DMA. Ví dụ D = 1024 thì có 128 ms, rất dư nếu vòng lặp chỉ mất vài ms.

Lệnh `d` hiện tại chỉ lấy 4 gói nên vấn đề này ít lộ ra; chạy liên tục hàng giờ thì sẽ lộ nếu vòng lặp có chỗ chặn.

### Đường dữ liệu trên PS

```
dma_raw xong (16 KB = 4096 mẫu)
   → Xil_DCacheInvalidateRange
   → nạp lại DMA vào bộ đệm còn lại (ping-pong)
   → net_send(PKT_BASEBAND, buf, 16384) với sample_counter += 4096
   → bộ đệm vòng → net_pump → TCP
```

- **Gói baseband:** header 24 byte + 16 384 byte payload, mỗi 512 ms một gói. `net_pump` tự chia nhỏ theo `tcp_sndbuf`.
- **Bộ đệm vòng:** tăng lên khoảng 1 MB (khoảng 64 gói, tương đương 32 giây). PC chậm hoặc mất kết nối ngắn thì không mất gì.
- **`sample_counter`:** PS tự đếm tổng số mẫu đã nhận qua `dma_raw`. Chỗ rơi mẫu trong PL được báo qua `i2s_dropped` của gói trạng thái. Về sau, nếu muốn chắc chắn tuyệt đối, có thể thêm bộ đếm mẫu vào `axis_tap_pkt` (cần sửa PL).

Băng thông: 32 kB/s, chưa tới 0,1 % khả năng đã đo ở M2.

### Phía PC: script ghi file

Mở rộng script ở M3:

- Gói loại 1 (baseband): ghi **chỉ payload** nối tiếp vào `baseband.bin`, và một dòng vào `packets.csv` (`seq, sample_counter, thời gian PC`).
- Gói loại 3 (trạng thái): ghi một dòng vào `frames.csv`.
- Dùng ghi có đệm, gọi `flush()` khoảng mỗi giây để mất điện không mất nhiều.

`baseband.bin` khi đó là int16 I/Q xen kẽ, little-endian, 8000 mẫu/s, **cùng định dạng với dump `dma_raw`** mà các công cụ MATLAB của project đã đọc được (`rx_decode_wav`, `ofdm_rx_ref(..., 'baseband')`; kiểm tra lại cách gọi trong code). Như vậy không phải viết bộ giải mới để kiểm tra dữ liệu.

### Quy trình kiểm tra

1. **Đối chiếu chéo:** phát khoảng 50 khung, ghi file. Giải `baseband.bin` bằng bộ thu tham chiếu MATLAB, so với các gói trạng thái của FPGA trong cùng khoảng: số khung CRC đúng phải bằng nhau, CFO xấp xỉ nhau.
2. **Chạy dài 1 giờ:** `seq` liên tục, `i2s_dropped = 0`, `net_dropped = 0`. Kích thước file phải đúng 8000 × 4 × 3600 = 115,2 MB.
3. **Kiểm tra cơ chế bỏ gói:** tắt script 1 phút rồi bật lại. Bộ đệm 32 giây không chứa hết, nên phải có gói bị bỏ. Chỗ hở trong `sample_counter` phải đúng bằng `net_dropped × 4096`. Bộ thu không bị ảnh hưởng.

### Tiêu chí đạt

Ba bước trên đều qua. Từ đây đã có một bộ ghi dữ liệu dùng được cho đo đạc và làm dataset, dù chưa có giao diện.

### Lỗi hay gặp

| Lỗi | Cách tránh |
|---|---|
| PC đọc thiếu byte, tách sai gói | luôn đọc đúng đủ số byte (`read_exact`), không giả định mỗi `recv` là một gói |
| Nhánh tap chặn nhánh đồng bộ | làm Bước 0; đo `i2s_dropped` trong mọi lần chạy |
| File có chỗ hở mà không biết | luôn kiểm tra `seq` và `sample_counter` khi ghi, ghi chỗ hở vào log |
| Dữ liệu trong file là rác hoặc lặp | thiếu invalidate cache, hoặc nạp lại DMA vào đúng bộ đệm đang đọc |

### Mở rộng (khi đã quen)

- **Tap ADC thô 96 kHz** trước bộ hạ tần (cần sửa PL): 384 kB/s, vẫn rất nhỏ so với Ethernet, hữu ích nếu muốn huấn luyện mô hình trên tín hiệu thông dải.
- **Dung lượng dataset:** baseband khoảng 115 MB/giờ; ADC thô 96 kHz khoảng 1,4 GB/giờ.

---

## M5. Giao diện, metadata và tài liệu

**Mục tiêu:** một app Windows để quan trắc trực tiếp và ghi phiên đo kèm đủ thông tin, để người khác (hoặc khóa sau) dùng được và dữ liệu dùng được cho AI.

### Chọn công cụ

| Lựa chọn | Ưu điểm | Nhược điểm |
|---|---|---|
| **C# (WPF/WinForms) + ScottPlot** | app Windows gọn, chạy mượt, đúng gợi ý của các anh | khác ngôn ngữ với phần xử lý tín hiệu và AI |
| **Python (PyQt6 + pyqtgraph)** | dùng lại numpy và `ofdm_ref.py`, cùng ngôn ngữ với bước huấn luyện | đóng gói thành file chạy kém gọn hơn |

Ngôn ngữ không phải chỗ quyết định. Thứ quyết định là **giao thức (Phụ lục A) và định dạng file** phải cố định và có tài liệu. Giao diện thì vibe code được, nhưng cần hiểu đủ để sửa và giải thích.

### Kiến trúc app (áp dụng cho cả hai ngôn ngữ)

```
Luồng nhận (nền)                        Luồng giao diện
────────────────                        ───────────────
kết nối TCP                             bộ hẹn giờ 20–30 lần/giây:
read_exact header → payload              - lấy hết gói trong hàng đợi
kiểm tra seq, sample_counter             - cập nhật bộ đệm vẽ (kích thước cố định)
ghi file (nếu đang ghi)                  - vẽ lại đồ thị, cập nhật bộ đếm
đẩy gói vào hàng đợi ──────────────►
```

Nguyên tắc: **không vẽ theo từng gói**, không cập nhật giao diện từ luồng nhận (WPF/WinForms sẽ báo lỗi luồng), bộ đệm vẽ có kích thước cố định để không phình bộ nhớ.

Vòng nhận trong C# (đọc đủ byte là phần quan trọng nhất):

```csharp
const int HDR = 24;
using var client = new TcpClient();
await client.ConnectAsync("192.168.1.10", 5000);
var s = client.GetStream();
var hdr = new byte[HDR];
while (true)
{
    await s.ReadExactlyAsync(hdr);                         // .NET 7+: đọc đúng 24 byte
    if (hdr[0] != 'O' || hdr[1] != 'F' || hdr[2] != '3' || hdr[3] != '3')
        throw new InvalidDataException("mất đồng bộ header");
    byte type   = hdr[5];
    uint seq    = BitConverter.ToUInt32(hdr, 8);
    uint length = BitConverter.ToUInt32(hdr, 12);
    ulong sc    = BitConverter.ToUInt64(hdr, 16);
    var payload = new byte[length];
    await s.ReadExactlyAsync(payload);
    queue.Enqueue(new Packet(type, seq, sc, payload));     // ConcurrentQueue
}
```

### Nên hiển thị gì

| Đồ thị / chỉ số | Nguồn | Ý nghĩa |
|---|---|---|
| Dạng sóng I/Q hoặc biên độ 0,5 s gần nhất | baseband | thấy khung đến, mức tín hiệu |
| Phổ trung bình (FFT 1024 điểm) | baseband | băng 31–35 kHz nằm ở ±2 kHz quanh 0; thấy nhiễu băng hẹp |
| Thác phổ (waterfall) | baseband | biến đổi theo thời gian, rất hữu ích ở bể |
| CFO theo khung | trạng thái | thấy Doppler khi đầu dò di chuyển |
| Đếm khung OK/BAD, bit Viterbi sửa | trạng thái | chất lượng liên kết |
| `i2s_dropped`, `net_dropped`, chỗ hở `seq` | trạng thái + PC | sức khỏe của chính hệ thống ghi |

Chòm sao sau cân bằng không có sẵn trong baseband thô. Muốn có thì hoặc chạy lại bộ thu tham chiếu trên PC, hoặc cho PL gửi thêm ký hiệu sau cân bằng (cần sửa PL). Để dành làm mở rộng.

### Ghi phiên đo

Mỗi lần bấm "Ghi" tạo một thư mục:

```
2026-12-05_134903_be_dichuyen/
├── meta.json        cấu hình và ghi chú (ghi lúc bắt đầu, cập nhật lúc dừng)
├── baseband.bin     int16 I/Q xen kẽ, little-endian, 8000 mẫu/s
├── packets.csv      seq, sample_counter, thời gian PC của từng gói baseband
├── frames.csv       gói trạng thái của từng khung
└── gaps.log         chỗ hở seq / sample_counter (nếu có)
```

Ví dụ `meta.json`:

```json
{
  "session": "2026-12-05_134903_be_dichuyen",
  "start_utc": "2026-12-05T06:49:03Z",
  "stop_utc": "2026-12-05T07:19:03Z",
  "board": { "app": "eth-lwip r1", "gain_shift": 4, "rmin": 50000, "thr": 150, "agc": false },
  "tx": { "script": "run_tx.m", "amp": 0.3, "gap_ms": 50, "fec": true, "tx_log": "tx_log.json" },
  "setup": { "place": "bể", "distance_cm": 80, "depth_cm": 20, "condition": "di chuyển ~10 cm/s" },
  "baseband": { "file": "baseband.bin", "format": "int16 IQ interleaved LE", "fs_hz": 8000 },
  "notes": "máy sục khí bật"
}
```

**Nhãn cho AI:** payload mỗi khung đã chứa số thứ tự khung, văn bản và CRC (đây là số thứ tự trong payload, khác `seq` của header). Nếu `run_tx.m` ghi thêm `tx_log.json` (văn bản, số thứ tự khung, thời điểm phát), thì mỗi khung CRC đúng ghép được với bit đã phát theo số thứ tự, không cần căn thời gian. Khung CRC sai có thể hỏng cả trường số thứ tự; khi đó ghép theo vị trí giữa hai khung đúng lân cận hoặc theo `sample_counter`. Nhờ vậy cả khung lỗi cũng có nhãn bit đúng, và đó lại là loại dữ liệu có giá trị nhất để huấn luyện.

### Tài liệu cần viết (đây là phần biến "app chạy được" thành "dùng được")

- `PROTOCOL.md`: định dạng header và từng loại payload (lấy từ Phụ lục A), cổng, cách kết nối.
- `DATASET.md`: cấu trúc thư mục phiên đo, ý nghĩa từng file và từng trường, cách đọc bằng MATLAB/Python.
- Mỗi khi đổi định dạng thì tăng `version` trong header và ghi lại thay đổi.

### Tiêu chí đạt

- App chạy 1 giờ không đơ, bộ nhớ không tăng dần (xem Task Manager).
- File ghi ra đọc được bằng MATLAB/Python theo đúng `DATASET.md`.
- Một người khác đọc tài liệu là cài và dùng được.

### Lỗi hay gặp

| Lỗi | Cách tránh |
|---|---|
| Cập nhật giao diện từ luồng nhận | dùng hàng đợi + bộ hẹn giờ, hoặc `Dispatcher.Invoke` |
| Vẽ lại mỗi khi có gói | vẽ theo bộ hẹn giờ |
| Danh sách điểm vẽ cứ thêm mãi | bộ đệm vòng kích thước cố định |
| App tắt đột ngột mất `meta.json` | ghi `meta.json` ngay lúc bắt đầu, cập nhật lúc dừng |

---

## Phụ lục A. Đặc tả giao thức (bản 1)

Kết nối: bo là TCP server ở `192.168.1.10:5000`, chỉ nhận một client. Mọi số nguyên là **little-endian** (A53 và PC x86 cùng kiểu, không phải đảo byte).

### Header 24 byte (mọi trường căn đúng biên)

| Offset | Byte | Trường | Ý nghĩa |
|---|---|---|---|
| 0 | 4 | `magic` | ASCII `"OF33"`, dùng để phát hiện mất đồng bộ |
| 4 | 1 | `version` | 1; tăng khi đổi định dạng |
| 5 | 1 | `type` | loại payload, bảng dưới |
| 6 | 2 | `flags` | dự trữ, bằng 0 |
| 8 | 4 | `seq` | tăng 1 mỗi gói, **mọi loại chung một bộ đếm**; PC thấy nhảy là biết mất gói |
| 12 | 4 | `length` | số byte payload theo sau |
| 16 | 8 | `sample_counter` | gói baseband: chỉ số mẫu đầu tiên trong gói; loại khác: giá trị bộ đếm lúc tạo gói |

```c
typedef struct {
    char     magic[4];        /* "OF33" */
    uint8_t  version;         /* 1 */
    uint8_t  type;
    uint16_t flags;
    uint32_t seq;
    uint32_t length;
    uint64_t sample_counter;
} pkt_hdr_t;                  /* 24 byte, không cần packed */
```

Python: `struct.Struct('<4sBBHIIQ')`. C#: `seq` ở offset 8, `length` ở 12, `sample_counter` ở 16.

### Các loại payload

| `type` | Tên | Payload |
|---|---|---|
| 1 | Baseband | int16 I, int16 Q xen kẽ, 4096 mẫu = 16 384 byte |
| 2 | Payload khung | các byte payload của khung sau Viterbi (độ dài theo cấu hình FEC) |
| 3 | Trạng thái khung | `status_t` 24 byte (xem M3) |
| 4 | Log chữ | chuỗi UTF-8, không có ký tự kết thúc |

Giai đoạn đầu chưa có lệnh từ PC xuống bo; lệnh vẫn gõ qua UART. Khi cần điều khiển qua mạng, thêm các loại gói lệnh/phản hồi và tăng `version`.

---

## Phụ lục B. Ước lượng thời gian và chia việc

Ước lượng cho người mới làm lần đầu, chỉ để tham khảo:

| Mốc | Thời gian | Việc có thể giao cho Claude Code |
|---|---|---|
| M0 | nửa ngày | không cần |
| M1 | nửa đến 1 ngày | không cần (dùng template); nhờ giải thích code nếu cần |
| M2 | nửa ngày | không cần |
| M3 | 2–4 ngày | rà app tìm chỗ chặn, chuyển sang superloop, viết `net.c` và bộ đệm vòng, script Python thử |
| M4 | 2–3 ngày | đọc `axis_tap_pkt` và block design (Bước 0), thêm gói baseband, script ghi file, bước đối chiếu với MATLAB |
| M5 | 3–5 ngày | app C# hoặc Python, `PROTOCOL.md`, `DATASET.md` |

Chạy thử trên bo và quan sát kết quả là phần bạn làm (hoặc Claude Code qua `xsct` nếu đã thiết lập JTAG cho nó).

### Khi nhờ trợ giúp ở chat khác

Nói rõ ba thứ: đang ở mốc nào, đã làm gì, thấy gì. Ví dụ:

> Đang ở M3. Đã ghép lwIP vào app, script Python nhận được gói trạng thái, nhưng khi chạy `g` 100 khung thì `i2s_dropped` lên 4096 sau khoảng 30 khung. Log UART và đoạn vòng lặp chính dán dưới đây. Soạn giúp prompt cho Claude Code tìm chỗ chặn.

---

## Phụ lục C. Tài liệu tham khảo

- **UG1267** ZCU104 Evaluation Board User Guide, mục *GEM3 Ethernet (MIO 64–77)*: GEM3 nối chip PHY TI DP83867IRPAP qua RGMII.
- **Xilinx Wiki, Standalone LWIP library**: tính năng, ghi chú phiên bản `lwip220`, số đo hiệu năng, lưu ý chỉ dùng iperf2: https://xilinx-wiki.atlassian.net/wiki/spaces/A/pages/18842366/Standalone+LWIP+library
- **Mã nguồn template** trong kho `Xilinx/embeddedsw`, thư mục `lib/sw_apps/`: `lwip_echo_server`, `lwip_tcp_perf_server`, `lwip_tcp_perf_client` (mỗi thư mục có README).
- **XAPP1026** LightWeight IP (lwIP) Application Examples: giải thích cách dùng lwIP trên chip Xilinx.
- **Tài liệu lwIP** (raw API, `tcp_*`, `pbuf`): https://www.nongnu.org/lwip/2_1_x/ (raw API của 2.2 gần như giữ nguyên).
- Thư viện vẽ: ScottPlot (C#), pyqtgraph (Python).

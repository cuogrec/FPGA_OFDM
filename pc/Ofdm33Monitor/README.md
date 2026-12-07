# Ofdm33Monitor

App Windows (C# WinForms, .NET 8) nhận dữ liệu từ ZCU104 qua Ethernet theo giao thức **OF33 bản 1** (Phụ lục A của `ofdm33_ethernet_lwip.md`), vẽ thời gian thực và ghi phiên đo ra file.

Nhánh học thêm, **không thuộc đồ án**. Đặt thư mục này vào `ofdm33/pc/Ofdm33Monitor` trên nhánh `eth-lwip`.

![giao diện](docs/screenshot.png)

---

## 1. Build và chạy

Cần **.NET 8 SDK** (https://dotnet.microsoft.com/download/dotnet/8.0) hoặc **Visual Studio 2022** có workload *.NET desktop development*. Không dùng gói NuGet nào, nên build được cả khi không có mạng.

```powershell
cd pc\Ofdm33Monitor
dotnet run                                   # build + chạy
dotnet publish -c Release -r win-x64 --self-contained false -o publish   # ra publish\Ofdm33Monitor.exe
```

Với Visual Studio: mở `Ofdm33Monitor.csproj`, bấm F5.

Tham số dòng lệnh (tùy chọn): `--host 192.168.1.10 --port 5000 --connect --record ten_phien --basedir D:\do --quit-after 60`.

## 2. Thử ngay, chưa cần bo: bo giả

```powershell
pip install numpy
python tools\fake_board.py                 # nghe 127.0.0.1:5000
python tools\fake_board.py --drop 0.02     # cố ý bỏ 2 % số gói để thử phát hiện chỗ hở
```

Trong app: ô **Bo** nhập `127.0.0.1`, bấm **Kết nối**. Bo giả phát dải ±2 kHz bật/tắt theo nhịp khung 360 ms, một tone nhiễu ở −3 kHz, CFO trôi chậm, khoảng 8 % khung CRC sai.

Đọc `fake_board.py` là cách nhanh nhất để thấy firmware phải gửi gì: mỗi gói là `struct.pack('<4sBBHIIQ', ...)` cộng payload.

## 3. Dùng với ZCU104 thật

App rev 3.7 hiện tại **chưa gửi gì qua Ethernet**. Bo phải chạy firmware có lwIP và nói giao thức OF33 thì app mới nhận được. Trình tự:

1. **M0/M1:** đặt IP card mạng PC là `192.168.1.100/24`, cắm cáp thẳng, chạy template *lwIP Echo Server*, `ping 192.168.1.10` phải trả lời. Bước này kiểm tra cáp, PHY và XSA.
2. **M3/M4 (firmware):** giao cho Claude Code theo `PROMPT_firmware_M3_M4.md`. M3 gửi gói trạng thái mỗi khung; M4 gửi thêm baseband thô.
3. Mở app, ô **Bo** để `192.168.1.10`, cổng `5000`, bấm **Kết nối**.

PC là client (kết nối ra), nên Windows Firewall thường không chặn. Nếu không kết nối được: kiểm tra `ping`, kiểm tra PC không có Wi-Fi cùng dải `192.168.1.x`.

Mới làm xong M3 (chưa có baseband) thì app vẫn chạy: chỉ đồ thị CFO và bảng khung có dữ liệu.

## 4. Giao diện

| Vùng | Nguồn | Xem gì |
|---|---|---|
| Baseband 0,5 s | gói loại 1 | I/Q hoặc biên độ; thấy khung đến và mức tín hiệu, có bị bão hòa không |
| Phổ trung bình | gói loại 1 | FFT 1024 điểm, cửa sổ Hann, dBFS (tone phức toàn thang = 0 dB); băng OFDM nằm trong ±2 kHz |
| Thác phổ | gói loại 1 | ~31 s gần nhất, hàng trên cùng là mới nhất; thấy nhiễu băng hẹp, biến đổi theo thời gian |
| CFO theo khung | gói loại 3 | điểm xanh CRC đúng, đỏ CRC sai; Doppler khi đầu dò di chuyển |
| Bảng bên phải | tất cả | tốc độ, chỗ hở `seq`/`sample_counter`, tỉ lệ khung OK, `i2s_dropped`, `net_dropped` |
| Log bên dưới | gói loại 2, 4 + sự kiện | văn bản giải được của từng khung, log từ bo, chỗ hở, kết nối |

Hai số quan trọng nhất trong bảng: **I2S rơi** và **bo bỏ gói** phải luôn bằng 0. Trên bo đây là bộ đếm tích lũy từ lúc khởi động; app hiện phần tăng thêm kể từ lúc kết nối (hoặc bấm *Xóa bộ đếm*), kèm tổng trong ngoặc. Khác 0 nghĩa là firmware có chỗ chặn hoặc PC đọc không kịp.

**Tự kết nối lại:** khi mất kết nối (rút cáp, reset bo), app thử lại mỗi 2 s. Nếu đang ghi thì vẫn ghi tiếp vào cùng phiên, chỗ hở được ghi vào `gaps.log`.

## 5. Phiên đo

Bấm **● Ghi** để tạo thư mục trong `Documents\ofdm33_sessions\`:

```
2026-12-05_134903_be_dichuyen/
├── meta.json      ghi ngay lúc bắt đầu (stop_utc = null), cập nhật lúc dừng
├── baseband.bin   int16 I/Q xen kẽ, little-endian, 8000 mẫu/s  (cùng định dạng dump dma_raw)
├── packets.csv    seq, sample_counter, n_samples, pc_time_utc   (mỗi gói baseband)
├── frames.csv     seq, sample_counter, pc_time_utc, frame_no, crc_ok, cfo_phase, cfo_hz,
│                  viterbi_fixed, gain_shift, rmin, i2s_dropped, net_dropped
├── payloads.csv   payload khung sau Viterbi: hex + chữ
├── log.txt        log chữ từ bo
└── gaps.log       chỗ hở seq / sample_counter (rỗng nếu không mất gì)
```

`meta.json` có sẵn mục `tx` và `setup` để trống: điền tay thông tin phía phát và bối cảnh đo (khoảng cách, độ sâu, ...). Đọc bằng MATLAB:

```matlab
S = read_session('C:\Users\npcuo\Documents\ofdm33_sessions\2026-12-05_134903_be_dichuyen');
plot(abs(S.x(1:8000)))      % 1 s đầu
```

`baseband.bin` **không chèn số 0** vào chỗ hở. Nếu `gaps.log` không rỗng thì dùng `packets.csv` (cột `sample_counter`) để biết vị trí chỗ hở.

## 6. Cấu trúc code

| File | Việc |
|---|---|
| `Protocol.cs` | header 24 byte, các loại gói, `status_t`, hằng số quy đổi CFO |
| `Receiver.cs` | luồng nền: kết nối, `ReadExact` header rồi payload, kiểm tra `seq`/`sample_counter`, gọi `Recorder`, đẩy gói vào `ConcurrentQueue` |
| `Recorder.cs` | ghi một phiên đo; được gọi từ luồng nhận nên mọi hàm đều khóa |
| `Dsp.cs` | FFT cơ số 2, phổ trung bình + hàng thác phổ |
| `Plots.cs` | hai control tự vẽ bằng GDI+: `PlotPanel` (đồ thị đường) và `WaterfallPanel` |
| `MainForm.cs` | giao diện; bộ hẹn giờ 50 ms lấy gói từ hàng đợi rồi cập nhật đồ thị |
| `tools/fake_board.py` | bo giả |
| `matlab/read_session.m` | đọc phiên đo |

Nguyên tắc cần giữ khi sửa: luồng nhận **không chạm vào giao diện**; giao diện chỉ cập nhật trong `OnTick()`; mọi bộ đệm vẽ có kích thước cố định.

**Thêm loại gói mới:** thêm hằng số trong `Protocol.cs`, một nhánh `case` trong `Recorder.Write()` (ghi file) và trong `MainForm.HandlePacket()` (hiển thị). Đổi định dạng thì tăng `version` ở cả firmware và `Proto.Version`.

## 7. Giới hạn hiện tại

- Đồ thị chưa zoom/kéo được. Nếu cần thì thay `PlotPanel` bằng ScottPlot (`dotnet add package ScottPlot.WinForms`).
- Quy đổi CFO dùng `62,5 Hz / 8192 LSB` như script Python ở M3; firmware dùng quy ước khác thì sửa `Proto.CfoHzPerLsb`.
- Chưa gửi lệnh từ PC xuống bo; lệnh vẫn gõ qua UART.
- Giả định PC little-endian (mọi PC x86/x64 đều vậy).

## 8. Đã kiểm tra những gì

- Toàn bộ app đã build và chạy với bo giả trên Linux (Mono WinForms + màn hình ảo): kết nối, vẽ, ghi phiên, phát hiện gói bị bỏ, tự kết nối lại khi bo giả tắt rồi bật lại, báo lỗi khi không có bo.
- Phần lõi (`Protocol`, `Receiver`, `Recorder`, `Dsp`) đã build không cảnh báo và chạy với .NET 8.
- File ghi ra đã được kiểm tra: số mẫu khớp `meta.json`, `sample_counter` liên tục, `frame_no` liên tục, đỉnh phổ đúng −3 kHz và đúng mức −38 dBFS.
- **Chưa build trên Windows bằng .NET 8 thật.** Nếu `dotnet build` báo lỗi, dán lỗi cho Claude Code sửa.

# Nạp bitstream rev 4 + app rev 3.9 (Vitis 2024.2)

Workspace mới `C:\vitis_ws3` đã được tạo và build sẵn bằng Vitis CLI (`mk_ws3.py` trong thư mục này, ngày 16/12/2026). `C:\vitis_ws2` (bản cũ) không bị động vào.

| Thành phần | Đường dẫn |
|---|---|
| Platform | `C:\vitis_ws3\ofdm33_plat_r4` (từ `C:\vitis_ws2\hw_rev4\ofdm33_rx_rev4.xsa`, standalone, `psu_cortexa53_0`, có FSBL) |
| App | `C:\vitis_ws3\ofdm33_app`: nguồn `src/ofdm33_app.c` = `sw/ofdm33_app.c` rev 3.9; `UserConfig.cmake` thêm thư viện `m` và `-u _printf_float` như bản cũ |
| `.elf` | `C:\vitis_ws3\ofdm33_app\build\ofdm33_app.elf` (có chuỗi `OFDM33 RX app rev 3.9`) |
| `.bit` dùng khi nạp | `C:\vitis_ws3\ofdm33_app\_ide\bitstream\ofdm33_rx.bit`, md5 `deb816a2…`, trùng `C:\vitis_ws2\hw_rev4\ofdm33_rx_rev4.bit` |
| `launch.json` | `C:\vitis_ws3\ofdm33_app\_ide\launch.json`: `bitstreamFile` trỏ tới file `.bit` trên; `fsblFile` trỏ tới `ofdm33_plat_r4\export\...\fsbl.elf` |

Muốn tạo lại workspace từ đầu (thư mục `C:\vitis_ws3` phải chưa tồn tại):

```
C:\Xilinx2\Vitis\2024.2\bin\vitis.bat -s docs\build_rev4\mk_ws3.py      (khoảng 2 phút)
```

## Nạp qua JTAG (GUI)

1. **Chuẩn bị board:** ZCU104 gạt **SW6 về JTAG** (cả 4 công tắc ON), cắm micro-USB J164, cấp nguồn. Đóng Tera Term, `ofdm33_gui` và mọi phiên Vitis hoặc XSCT đang mở `C:\vitis_ws2`.
2. **Mở workspace:** chạy Vitis 2024.2, chọn **File → Open Workspace** rồi chọn `C:\vitis_ws3`.
3. **Kiểm tra cấu hình chạy:** trong khung *Flow*, chọn component `ofdm33_app`, mở **Run → Open Settings** (hoặc file `_ide/launch.json`) và kiểm tra:
   - *Bitstream File* = `${workspaceFolder}\ofdm33_app\_ide\bitstream\ofdm33_rx.bit`;
   - *Program Device* và *Reset System* được tích;
   - *FSBL File* = `${workspaceFolder}\ofdm33_plat_r4\export\ofdm33_plat_r4\sw\boot\fsbl.elf`.

   Nếu Vitis tự thêm một cấu hình mới trỏ về bitstream khác thì sửa *Bitstream File* như trên.
4. **Build lại nếu cần:** chỉ cần khi đã sửa nguồn (**Build** trong *Flow*). File `.elf` đã build sẵn.
5. **Nạp và chạy:** chọn **Run** (Launch Hardware). Vitis sẽ nạp bitstream, chạy FSBL/psu_init rồi chạy app.
6. **Kiểm tra trên UART:** mở Tera Term 115200 8N1 ở cổng UART0 của ZCU104.
   - Gõ `h`: dòng chào phải có `OFDM33 RX app rev 3.9`, và trong trợ giúp có các lệnh `p` và `f`.
   - Gõ `s`: ghi lại nguyên dòng trạng thái. Dòng phải có các trường `nb 1` và `ltf 0`.

## Nạp bằng XSCT (dự phòng, không cần GUI)

```
C:\Xilinx2\Vitis\2024.2\bin\xsct.bat
connect
targets -set -nocase -filter {name =~ "*PSU*"}
rst -system
after 1000
fpga -file C:/vitis_ws3/ofdm33_app/_ide/bitstream/ofdm33_rx.bit
source C:/vitis_ws3/ofdm33_app/_ide/psinit/psu_init.tcl
psu_init
after 1000
psu_ps_pl_isolation_removal
after 1000
psu_ps_pl_reset_config
targets -set -nocase -filter {name =~ "*A53*#0"}
rst -processor
dow C:/vitis_ws3/ofdm33_app/build/ofdm33_app.elf
con
```

## Phân biệt nhanh bản đang chạy

Dòng chào của app giống nhau ở cả hai bản (rev 3.9), vì app không đổi. Muốn phân biệt bitstream phải thử:

- **Rev 4:** khung lặp LTF (`f 4` và TX `S.ltf_rep = 4`) giải được.
- **Bản cũ:** cùng thử nghiệm đó hỏng hết. Đây là lượt 3b/3d trong `TEST_REV4.md`, `matlab/test_ltf.m`.

## Quay về bản cũ

Mở lại `C:\vitis_ws2` trong Vitis và **Run** `ofdm33_app` như trước; platform và `launch.json` cũ không bị sửa. File `.bit`/`.xsa` cũ còn bản sao trong `C:\vitis_ws2\bak_bit_29oct\`.

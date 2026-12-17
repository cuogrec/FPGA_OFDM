# CLAUDE_TASK_REBUILD – Build lại bitstream có nb_off + ltf_rep, xuất sơ đồ khối, chuẩn bị đo lại

Repo: `C:\Users\npcuo\Documents\ofdm33`, nhánh `main`. Trả lời bằng tiếng Việt.
Bối cảnh: bitstream đang nạp (Vitis platform, `.bit` 12/11) có PL tổng hợp từ RTL 29/10, **không có** `sl_nboff`/`sl_ltf`, `u_sync.nb_off`, `u_sync/u_eq.ltf_rep`. Mục tiêu: build bản mới từ `tcl/ofdm33_rx_bd.tcl` hiện tại (commit e9f417f trở về sau), không làm mất bản cũ.

## Ràng buộc
- **Không xóa** project/bitstream/XSA/platform cũ. Đổi tên hoặc sao lưu trước, ghi rõ đường dẫn sao lưu.
- Không sửa RTL/Tcl/app (trừ khi build lỗi – khi đó dừng và báo).
- Không commit file `.bit`/`.xsa`/project Vivado (đã gitignore); chỉ commit báo cáo, script, tài liệu.
- Mỗi phần xong thì báo; phần C (Vitis) nếu không tự động hóa được thì dừng ở hướng dẫn cho người dùng.

## Phần A – Build bitstream mới
1. Sao lưu: `vivado/ofdm33_rx` → `vivado/ofdm33_rx_bak_29oct` (hoặc tên tương tự); sao lưu `.bit` và `.xsa` hiện dùng (trong `C:\vitis_ws2\ofdm33_plat\export\...` và trong project) vào `C:\vitis_ws2\bak_bit_29oct\`.
2. Build lại từ đầu theo `build.tcl` (synth + impl + bitstream + export XSA kèm bitstream), mọi IP/OOC tổng hợp lại.
3. Kiểm tra bản mới:
   - hwh trong XSA mới có `sl_nboff`, `sl_ltf`; `u_sync` có cổng `nb_off`, `ltf_rep`; `u_eq` có `ltf_rep`.
   - Log OOC của `ofdm_sync_sc`, `ofdm_eq_ctrl` có ngày hôm nay.
   - Timing: WNS, WHS, TNS; không vi phạm. Nếu vi phạm → dừng, báo.
4. Xuất báo cáo cho quyển: `report_utilization` (toàn thiết kế, tách PL theo khối nếu tiện) và `report_timing_summary`, `report_power` → lưu `docs/build_rev4/` (txt). Tóm tắt các số: LUT (logic/bộ nhớ), FF, BRAM, DSP, MMCM, IO, WNS, WHS, công suất tổng/PS/tĩnh/PL – cùng định dạng Bảng tài nguyên và Bảng thời gian/công suất trong quyển, kèm cột so sánh với bản cũ nếu có report cũ.
5. Đặt tên phiên bản: bitstream **rev 4** (ghi trong README, nhật ký, và tên file sao chép `ofdm33_rx_rev4.bit`/`.xsa` ở ngoài repo, ví dụ `C:\vitis_ws2\hw_rev4\`).

## Phần B – Xuất sơ đồ khối cho Phụ lục A.1
Từ block design mới: `write_bd_layout -force -format pdf -orientation landscape C:/Users/npcuo/OneDrive/Desktop/DATN_LATEX/Images/block_design_vivado_new.pdf` (không ghi đè file cũ). Kiểm tra có `sl_nboff`, `sl_ltf` và dây tới `u_sync/nb_off`, `u_sync/ltf_rep`, `u_eq/ltf_rep`. Báo kích thước trang.

## Phần C – Platform và app trong Vitis
- Ưu tiên: tạo platform mới `ofdm33_plat_r4` từ XSA mới và app mới (copy nguồn `sw/ofdm33_app.c` rev 3.9) trong **workspace mới** `C:\vitis_ws3` bằng Vitis CLI/Python (`vitis -s`), build ra `.elf`, kèm `launch.json` trỏ đúng `.bit` mới. Không động vào `C:\vitis_ws2`.
- Nếu không tự động được: viết `docs/build_rev4/HUONG_DAN_VITIS.md` từng bước cho người dùng (GUI Vitis 2024.2): tạo platform từ XSA, build app, sửa `launch.json` bitstreamFile, nạp JTAG (SW6 all ON), kiểm tra banner `rev 3.9`.
- Cách quay về bản cũ (1–2 dòng): dùng lại `C:\vitis_ws2` như trước.

## Phần D – Chuẩn bị kịch bản đo lại (không chạy, chỉ chuẩn bị)
Kiểm tra và sửa nếu cần các script để buổi đo theo `docs/build_rev4/TEST_REV4.md` (người dùng gửi kèm) chạy được với app rev 3.9:
- `test_nb.m`: chạy được ở **AGC tắt, `gain_shift` và `rmin` cố định giống nhau cho cả nb bật/tắt** (để cô lập tác dụng của PL, không để luật `rmin` của phần mềm thay đổi theo nb). Mức tone theo công suất hiệu dụng OFDM: 0/+6/+10 dB; 60 khung mỗi mức; thêm "chỉ tone +6 dB 30 s" và "im lặng 30 s". Chế độ khung FEC thường (đặt bằng `e` + đọc lại `s`, không nhấn mù).
- `test_ltf.m`: `ltf_rep` = 0/4/8 cả TX lẫn board, 60 khung mỗi mức, và một lượt lệch (TX 4, board 0) để chứng minh PL thật sự dùng `ltf_rep`.
- Ghi log vào `matlab/data/rev4_<ngày>/`.

## Phần E – Tài liệu và git
- README: dòng Bitstream → rev 4 (ngày build, có nb_off/ltf_rep); giữ ghi chú bản cũ trong `docs/NHAT_KY_PHAT_TRIEN.md` (bitstream 12/11 = RTL 29/10, các mục 8–9 cũ không kiểm trên đúng bitstream).
- Commit báo cáo `docs/build_rev4/`, script đã sửa. Push `main`. **Chưa gắn tag** (người dùng sẽ gắn sau khi đo lại xong).

## Báo cáo cuối
Đường dẫn sao lưu bản cũ; đường dẫn `.bit`/`.xsa`/`.elf` mới; bảng tài nguyên/timing/công suất mới so với cũ; kết quả kiểm hwh; sơ đồ khối PDF; trạng thái platform Vitis (tự động hay cần người dùng); script đã sửa; commit hash.

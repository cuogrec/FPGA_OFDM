# Mô phỏng bằng Vivado Simulator (XSim) — bộ thu OFDM thủy âm 33 kHz

Thư mục này bổ sung mô phỏng **XSim (Vivado 2024.2)** cho bộ thu, song song với luồng
Icarus cũ (`sim/gen_vectors.py`, `sim/tb_rx.v`, `sim/check.py`, trong đó IP Xilinx là mô
hình hành vi). Không file nào trong `rtl/`, `tcl/`, `sw/` hay `sim/*.py` bị sửa: kích thích
được tạo bằng cách chạy nguyên văn `sim/gen_vectors.py`, còn cấu hình IP được **đọc trực
tiếp** từ `tcl/ofdm33_rx_bd.tcl`.

| Giai đoạn | Lệnh | Thời gian (máy i7-11800H) |
|---|---|---|
| 1. Testbench từng khối RTL | `vivado -mode batch -source sim/vivado/run_unit.tcl` | ≈ 40 s |
| 2. Chuỗi tích hợp với IP Xilinx thật | `vivado -mode batch -source sim/vivado/run_chain.tcl` | ≈ 13 phút (xem kết quả) |

Chạy từ thư mục gốc repo (nếu `vivado` chưa có trong PATH, Vivado nằm ở
`C:\Xilinx2\Vivado\2024.2\bin\vivado.bat`). Python: tự dùng bản có sẵn trong Vivado
(`<XILINX_VIVADO>/tps/win64/python-3.8.3`, có numpy 1.18 + scipy 1.4); đặt biến môi trường
`OFDM_PY` để dùng bản khác.

## Cấu trúc

```
sim/vivado/
  run_unit.tcl          Giai đoạn 1: vector -> xvlog -> xelab -> xsim, PASS/FAIL, .wdb, .wcfg, .vcd
  run_chain.tcl         Giai đoạn 2: project + IP thật + 5 trường hợp kênh (song song) + kiểm tra
  dump_chain_vcd.tcl    VCD một khung của chuỗi tích hợp (34 tín hiệu chọn lọc)
  common.tcl            hàm Tcl chung (gọi xvlog/xelab/xsim, python)
  ip_from_bd.tcl        đọc mkip/cfg trong tcl/ofdm33_rx_bd.tcl -> create_ip + CONFIG (kiểm tra nghiêm)
  tb/                   tb_i2s_ch_sel, tb_sync_sc, tb_eq_ctrl, tb_qpsk_demap, tb_axis_tap_pkt,
                        chain_top.v (top tích hợp), tb_chain.v
  py/ref_model.py       mô hình Python bit-exact của rtl/*.v (sync, eq_ctrl, cmpy, demap)
  py/gen_vec.py         chạy nguyên văn sim/gen_vectors.py, lấy thêm mẫu ADC 24 bit
  py/gen_unit_vectors.py, py/gen_chain_vectors.py, py/check_vivado.py
  waves/                đặc tả nhóm tín hiệu -> .wcfg (wave_lib.tcl tạo bằng chính XSim rồi
                        thêm thuộc tính analog)
  wcfg/                 .wcfg đã nhóm sẵn (tạo lại mỗi lần chạy)
  results/              unit_results.txt, chain_results.txt, chain_ip_config.txt
  build/                (bị .gitignore: **/build/) snapshot, .wdb, .vcd, project, vector
```

## Giai đoạn 1 — testbench từng khối

| Testbench | Kích thích | Tự kiểm |
|---|---|---|
| `tb_i2s_ch_sel` | sin 24 bit hai kênh dạng AXIS của I2S Receiver (L 1,5 kHz 0,70 FS; R 2,2 kHz 0,20 FS), quét `gain_shift` 0..6 cho L rồi cho R, đoạn bão hòa, đổi `ch_sel`, đoạn TREADY = 0 | mọi mẫu ra = clamp(⌊s·2^g/256⌋); số mẫu bão hòa > 0; `drop_cnt` = 4 |
| `tb_sync_sc` | băng gốc 8 kHz của `gen_vectors.py` (seed 1, 30 dB, 40 ppm, 2 khung); CORDIC translate hành vi (như tb_rx); TREADY ngẫu nhiên độc lập cho kênh cart/phase | d1, d2, n0, cfo_phase từng khung (cho phép ±1) và **từng từ** cart/phase/TLAST so với `ref_model.sync_model` |
| `tb_eq_ctrl` | đầu ra FFT từ mô hình Python (sync → quay CORDIC → FFT), 2 khung × 17 ký hiệu, TVALID có khe ngẫu nhiên, TREADY A/B ngẫu nhiên | Ĥ[0..63] và `sh` sau mỗi LTF, mọi toán hạng A (Y≫sh, tuser, tlast) và B (conj Ĥ≫sh) — bit-exact |
| `tb_qpsk_demap` | (1) `soft_en = 0`: Z = Y·conj(Ĥ) từ mô hình eq + cmpy (16×16 → 33 bit, giữ 24 bit cao); (2) rev 5, `soft_en = 1`: Z của 33 khung trong `sim/mc/results/soft_vectors.mat` (|bb| 6–338 LSB, gồm 45 và 15 LSB), `soft_en` đảo giữa khung; (3) đổi chế độ theo từng khung | (1) mọi từ 32 bit + TLAST so với `ref_model.demap_model`; số lỗi bit so với khung đã phát. (2) từng byte λ + TLAST so với `lam_nrmf_16` của file .mat (mô hình `sim/mc/soft_model.py`, SOFT_SH 16), dấu λ so với bit cứng. (3) từ cứng/mềm đúng theo chế độ chốt đầu khung. `frame_cnt` bit 15 đảo khi `soft_en = 1` |
| `tb_axis_tap_pkt` | bộ đếm 32 bit, TVALID ngẫu nhiên; PKT_LEN = 4096 như phần cứng | TLAST đúng mỗi 4096 từ, gói chỉ bắt đầu khi `enable`, gói đang dở vẫn hoàn tất khi tắt `enable`, liên tục dữ liệu, `drop_cnt` khi bị nghẽn |

Kết quả: `results/unit_results.txt`. Dạng sóng: `build/unit/<tb>.wdb`, VCD cửa sổ quan trọng:
`build/unit/tb_sync_sc_preamble.vcd` (quanh preamble khung 1: mẫu n0−260 … n0+420),
`tb_eq_ctrl_ltf.vcd` (LTF + ký hiệu dữ liệu đầu), `tb_qpsk_demap_sym.vcd`,
`tb_i2s_ch_sel_sat.vcd` (gain 2, kênh L bão hòa), `tb_axis_tap_pkt_tlast.vcd` (quanh TLAST đầu).

Chạy riêng một testbench: `vivado -mode batch -source sim/vivado/run_unit.tcl -tclargs tb_sync_sc`.

## Giai đoạn 2 — chuỗi tích hợp với IP Xilinx thật

`tb/chain_top.v` nối đúng như block design (không có PS/DMA/GPIO/I2S Receiver):

```
I2S Rx AXIS -> i2s_ch_sel -> mix (cmpy) x dds_lo (-33 kHz) -> fir_dec (/12, I/Q) -> bb_split
   bb_split M00 -> ofdm_sync_sc <-> cfo_atan (CORDIC translate)      M01 -> axis_tap_pkt (enable 0)
   ofdm_sync_sc -> cfo_rot (CORDIC rotate) -> fft128 -> ofdm_eq_ctrl -> eq_mult (Y*conj H) -> ofdm_qpsk_demap
```

* **Cấu hình IP**: `ip_from_bd.tcl` phân tích văn bản `tcl/ofdm33_rx_bd.tcl`, lấy mọi khối
  `cfg <inst> {...}` của `dds_lo mix fir_dec bb_split cfo_atan cfo_rot fft128 eq_mult` (kể cả
  vector hệ số FIR) và áp vào `create_ip`. Khác với proc `cfg` của block design (bỏ qua tên
  sai với INFO), ở đây **mọi tên CONFIG không tồn tại, giá trị bị từ chối, hoặc giá trị đọc lại
  khác** đều làm `run_chain.tcl` DỪNG và ghi `results/chain_STOPPED_ip_problems.txt`.
  Cấu hình hiệu dụng đầy đủ: `results/chain_ip_config.txt`.
* **Tín hiệu cấu hình** (hằng trong `chain_top`): `gain_shift 0`, `ch_sel 0 (L)`, `sync_en 1`,
  `tap_en 0`, `thr 180`, `rmin 4000`, `toffs 0`, `bb_shift 2`, `nb_off 0`, `ltf_rep 0`
  (giá trị mặc định của `sw/ofdm33_app.c`, riêng gain = 0 vì `gen_vectors.py` mô hình hóa
  ADC −6 dBFS với gain 0; gain 2 sẽ bão hòa).
* **Kích thích**: mẫu ADC 24 bit (96 kHz, *trước* DDC) của `gen_vectors.py`, gửi như I2S
  Receiver: từ 32 bit kiểu AES (mẫu ở [27:4]), TID 0 = L rồi TID 1 = R (R là nhiễu nhỏ để
  kiểm `ch_sel`), mỗi khung âm thanh cách nhau **SAMPLE_PERIOD** chu kỳ 100 MHz.
* **Các trường hợp** (mỗi trường hợp 2 khung, seed 1): (60 dB, −500 ppm), (30 dB, +300 ppm),
  (25 dB, +40 ppm), (20 dB, +100 ppm), (15 dB, +40 ppm).

### SAMPLE_PERIOD

Thời gian thực là 100 MHz / 96 kHz = 1041,7 chu kỳ/mẫu. Mặc định ở đây là **6** chứ không
phải ~100, vì XSim chạy chuỗi này với IP thật chỉ ≈ 1 700 chu kỳ/giây khi chạy một mình
(đo được; DDS + cmpy + FIR chiếm khoảng một nửa, FFT và hai CORDIC phần còn lại;
`--debug off`, `-O3`, `--mt off` đều không cải thiện). Với 88 000 mẫu ADC mỗi trường hợp:

| SAMPLE_PERIOD | chu kỳ / trường hợp | thời gian XSim / trường hợp |
|---|---|---|
| 1042 (thời gian thực) | 92 M | ≈ 15 giờ |
| 100 | 8,8 M | ≈ 80 phút |
| 8 | 0,7 M | ≈ 7 phút một mình, ≈ 16 phút khi 6 tiến trình chạy song song |
| 6 (mặc định) | 0,53 M | ≈ 5 phút một mình; 5 trường hợp song song ≈ 11 phút |

Giới hạn dưới: FIR Compiler (1 cột MAC, 36 hệ số đối xứng × 2 nhánh / hệ số decimation 12)
cần ≈ 6 chu kỳ cho mỗi mẫu vào; nếu nhanh hơn, IP sẽ đẩy ngược và `i2s_ch_sel` đếm
`drop_cnt` (`chain_results.txt` báo giá trị này, phải = 0). Chuỗi DSP hoàn toàn điều khiển bằng
dữ liệu (handshake AXIS), nên các từ bit ra không phụ thuộc SAMPLE_PERIOD; độ trễ tính từ mẫu
cuối của khung cũng không đổi vì sau mẫu đó mọi xử lý chỉ phụ thuộc xung clock. Đã kiểm
chứng: SP = 6 và SP = 8 cho băng gốc FIR, 56 từ bit và độ trễ (1301 chu kỳ) giống hệt nhau
và một lần chạy SP = 100 (trường hợp 25 dB, khung đầu, 43,8 ms mô phỏng, ≈ 60 phút) cho băng
gốc FIR (3653 mẫu), đầu ra FFT (2176 bin), 56 từ bit, d1/d2/n0/cfo_phase và độ trễ 1301 chu kỳ
giống hệt SP = 6. Đổi bằng
`-tclargs sp=100` (hoặc `sp 100` — `cmd.exe` có thể nuốt dấu `=`).

Tùy chọn khác của `run_chain.tcl`: `frames <n>`, `cases c1_60dB_m500ppm,c3_25dB_p40ppm`,
`wave 0|1` (trường hợp đầu chạy trên snapshot debug và ghi `build/chain/tb_chain_wave.wdb`),
`jobs <n>` (số tiến trình xsim song song, mỗi tiến trình có bản sao snapshot riêng trong
`build/chain/out/<case>`), `reuse 1` (bỏ qua tạo IP/biên dịch, dùng lại snapshot),
`soft 0|1|both` (rev 5, mặc định `both`: mỗi trường hợp chạy thêm một lượt `soft_en = 1` trong
`build/chain/out/<case>_soft`; `py/check_soft_chain.py` so từng byte λ với `sim/mc/soft_model.py` trên Z
bắt được, dấu λ với bit cứng của lượt `soft_en = 0`, Z hai lượt phải giống hệt →
`results/chain_soft_results.txt`).

### Lưu ý về mô hình mô phỏng

1. **Trạng thái bật nguồn của thanh ghi RTL.** Trên FPGA mọi flip-flop khởi động bằng 0
   (INIT). Trong XSim các `reg` của RTL là X cho tới cạnh clock đầu tiên có `aresetn = 0`,
   và các IP *không có aresetn* (cmpy, CORDIC) lấy mẫu X đó vào FIFO AXIS ngay cạnh ấy →
   mô hình `axi_utils` dừng mô phỏng với `Failure: ERROR:add_1 must be in range [-1,DEPTH-1]`
   ở 85 ns. `tb_chain.v` gán 0 tại t = 0 cho đúng 11 thanh ghi TVALID/TREADY/TLAST nối vào
   cổng IP (mô phỏng INIT của FPGA); RTL không bị sửa. (Đã kiểm riêng: FFT với
   `s_axis_config_tvalid = 1` cố định trong lúc reset như block design hoạt động bình thường.)
2. **DDC thật khớp bit-exact với mô hình theo đúng lượng tử hóa của IP, nhưng khác
   `sim/gen_vectors.py` về hệ số khuếch đại và pha.** `check_vivado.py` so đầu ra FIR thật
   với mô hình: LUT DDS = round(32766·cos(2π(pha+½)/2^16)), mẫu DDS đầu tiên được cmpy dùng
   có pha = 1·PINC, cmpy giữ bit [32:17], hệ số FIR lấy từ `fir_dec.mif` (= round(h·2^18),
   `Quantize_Only`, 18 bit phân số), bộ tích lũy 35 bit lấy 16 bit cao (÷2^19), mẫu ra thứ m
   sau mẫu vào 12m+11 → **0 mẫu sai** ở cả 5 trường hợp. So với `gen_vectors.py` (hệ số chuẩn
   hóa max = 32767 rồi dịch 20 bit → khuếch đại DC 0,384; DDS bắt đầu ở pha 0; giữ mẫu 12m):
   băng gốc IP = **1,308 × mô hình (+2,33 dB)**, cùng pha, sai dư 50–53 dB dưới tín hiệu.
   Khuếch đại DC của FIR thật là 0,502, khớp hằng `FIR_GAIN 0.50` trong sw. Hệ quả: năng lượng
   R trong ofdm_sync_sc lớn hơn 1,71× so với luồng Icarus (liên quan ngưỡng `rmin`); n0 và
   cfo_phase vẫn trùng với mô hình Python chạy trên băng gốc IP.

## Mở dạng sóng

**Lưu ý:** trên máy này GUI độc lập `xsim -gui ...` bị crash ngay khi khởi động
(`Abnormal program termination (EXCEPTION_ACCESS_VIOLATION)`, kể cả khi không nạp .wcfg),
trong khi GUI Vivado chạy bình thường. Vì vậy hãy mở database bằng Vivado:

```
vivado -mode gui
# trong Tcl Console của Vivado:
open_wave_database C:/Users/npcuo/Documents/ofdm33/sim/vivado/build/unit/tb_sync_sc.wdb
open_wave_config   C:/Users/npcuo/Documents/ofdm33/sim/vivado/wcfg/tb_sync_sc.wcfg
```

Tương tự với `build/unit/<tb>.wdb` + `wcfg/<tb>.wcfg`, và với chuỗi tích hợp
`build/chain/tb_chain_wave.wdb` + `wcfg/tb_chain.wcfg` (cả 2 khung của trường hợp 60 dB, −500 ppm).
Trên máy mà `xsim -gui` chạy được: `xsim -gui build/unit/tb_sync_sc.wdb -view wcfg/tb_sync_sc.wcfg`.

`wcfg/tb_chain_shot.wcfg` và `wcfg/tb_sync_sc_shot.wcfg` là bản rút gọn (15–16 tín hiệu chính,
vừa một màn hình) dùng cho các ảnh `xsim_chain_gui.png` / `xsim_sync_gui.png` của đồ án.
Vivado không có lệnh Tcl để zoom và bỏ qua `ZoomEndTime` trong .wcfg (chỉ dùng điểm bắt đầu),
nên để chọn khoảng thời gian: nhấn *Zoom Fit*, rồi kéo chuột chéo xuống-phải trên vùng dạng sóng
qua khoảng thời gian cần xem.

Tín hiệu analog trong .wcfg đều là số nguyên (`pabs`, `qabs`, `R`, `metric_x256` = 2|P|/R·256 so
với thr = 180): biến `real` của testbench không được vẽ ở chế độ analog (chỉ ra đường phẳng).
Nếu cần chỉnh: chuột phải → *Waveform Style → Analog*, *Analog Settings → Y Range: Auto*.

### VCD một khung của chuỗi tích hợp

`vivado -mode batch -source sim/vivado/dump_chain_vcd.tcl` (≈ 5,5 phút, cần chạy `run_chain.tcl`
trước) chạy lại trường hợp 60 dB, −500 ppm, 1 khung, SAMPLE_PERIOD 6 trên snapshot debug và ghi
`build/chain/tb_chain_frame0.vcd` (≈ 7,5 MB, 34 tín hiệu: ADC, i2s_ch_sel, mix, FIR, các tín hiệu
của ofdm_sync_sc, cfo_rot, fft128, eq_mult, ofdm_qpsk_demap). Danh sách đường dẫn và ý nghĩa:
`results/chain_vcd_signals.txt`.

### Danh sách ảnh nên chụp

| Ảnh | File | Nhóm / tín hiệu | Cửa sổ thời gian |
|---|---|---|---|
| Đồng bộ preamble | `tb_sync_sc.wcfg` | nhóm 2–4: `bb_re`, `|P|`, `R`, `2|P|/R x256`, `above`, `dst`, `d1`, `d2`, `n0` | 0,65–1,25 ms (khung 1) |
| Ước lượng CFO | `tb_sync_sc.wcfg` | nhóm 5: handshake CORDIC translate, `cfo_phase`, `inc`, `out_go` | quanh 1,18 ms |
| Luồng ra có TLAST | `tb_sync_sc.wcfg` | nhóm 6: `oidx`, `cart_re`, `phase`, `cart_tlast`, TREADY ngẫu nhiên | 1,2–1,3 ms |
| Ước lượng kênh LTF | `tb_eq_ctrl.wcfg` | nhóm 2–3: `Y re/im`, `is_ltf`, `ai`, `neg`, `max|H|`, `sh` | 0–1,7 µs |
| Toán hạng cmpy | `tb_eq_ctrl.wcfg` | nhóm 4: A/B valid/ready, `A re`, `B re`, `A tuser`, `A tlast` | 1,7–4 µs |
| Pilot + quyết định QPSK | `tb_qpsk_demap.wcfg` | nhóm 3–5: `f`, `C re/im`, `b0`, `b1`, `bcnt`, `word`, `m_axis_tdata` | 1 ký hiệu |
| Gain/bão hòa | `tb_i2s_ch_sel.wcfg` | `left 24 bit`, `out re`, `expected`, `saturated`, `gain_shift`, `ch_sel` | 128–192 ms (gain 2) |
| TLAST mỗi 4096 | `tb_axis_tap_pkt.wcfg` | `cnt` (analog răng cưa), `m_axis_tlast`, `enable`, `drop_cnt` | toàn bộ / quanh 112 ms |
| Toàn chuỗi | `tb_chain.wcfg` | nhóm 2 (ADC) → 4 (băng gốc) → 5 (metric, n0, CFO) → 7 (FFT) → 8 (Z) → 9 (bit ra) | toàn khung 1 |
| DDC | `tb_chain.wcfg` | nhóm 3–4: `ADC left`, `mix re`, `bb re/im` | vài ms |

## Kết quả (Vivado 2024.2, 01/12/2026)

### Giai đoạn 1 (`results/unit_results.txt`, 34 s)

| Testbench | Kết quả | Chi tiết |
|---|---|---|
| tb_i2s_ch_sel | PASS | 2253 khung, 2248 mẫu ra đúng, 1325 mẫu bão hòa, drop_cnt = 4 (đúng) |
| tb_sync_sc | PASS | khung 0: d1 749, d2 843, n0 804, cfo_phase 196; khung 1: 4029/4123/4084/201 — trùng mô hình; 4352 từ cart/phase/TLAST đúng |
| tb_eq_ctrl | PASS | Ĥ 2×64 bin, sh = 0, 2048 toán hạng A/B đúng bit |
| tb_qpsk_demap | PASS | 112 từ đúng bit, 0 lỗi bit so với khung phát (30 dB) |
| tb_axis_tap_pkt | PASS | 5 gói × 4096, TLAST đúng, gói dở hoàn tất khi tắt enable, drop_cnt 1320 khi nghẽn |

### Giai đoạn 2 (`results/chain_results.txt`, SAMPLE_PERIOD = 6, tổng 12 phút 37 s)

| Trường hợp | Khung sync/ra | Lỗi bit / khung (1792 bit) | cfo_phase đo | Lý thuyết | Độ trễ |
|---|---|---|---|---|---|
| 60 dB, −500 ppm | 2/2 | 0, 0 | −2153, −2154 | −2162,7 | 1301 clk = 13,0 µs |
| 30 dB, +300 ppm | 2/2 | 0, 0 | 1268, 1254 | 1297,6 | 13,0 µs |
| 25 dB, +40 ppm | 2/2 | 0, 0 | 249, 198 | 173,0 | 13,0 µs |
| 20 dB, +100 ppm | 2/2 | 7, 2 | 455, 449 | 432,5 | 13,0 µs |
| 15 dB, +40 ppm | 2/2 | 52, 34 | 343, 214 | 173,0 | 13,0 µs |

* Lý thuyết: Δf = 33 kHz × ppm, cfo_phase = 2·Δf·64/8000·2^13 (1 đơn vị = 0,0076 Hz). Sai
  lệch do nhiễu + đa đường (ở 15 dB khung 0 lệch 1,3 Hz) — phần dư được bám pha bằng pilot.
* So với mô hình Python, từng khối IP: DDC 0 mẫu sai (xem lưu ý 2); n0 trùng 100 %; CORDIC
  translate lệch 0..±1 đơn vị so với atan2; CORDIC rotate sai số ≤ 1,3 LSB (trung bình −0,5 do
  cắt bớt); FFT sai số tương đối ≤ −54,6 dB, xk_index đúng thứ tự tự nhiên, TLAST đúng;
  eq_ctrl + cmpy (Z) và demap **0 sai khác bit** so với mô hình bit-exact; số lỗi bit của
  chuỗi IP trùng với mô hình Python chạy trên băng gốc gen_vectors.py (chênh 1 bit ở 15 dB: 52 so với 53).
* Không có `event_tlast_missing/unexpected` của FFT; `i2s drop_cnt` = 0. (`event_data_in_channel_halt`
  bật khi FFT chờ dữ liệu — bình thường với `throttle_scheme nonrealtime`.)
* **Độ trễ**: từ mẫu cuối của cửa sổ FFT của ký hiệu dữ liệu cuối (n0 + 17·160 + 127) vào
  ofdm_sync_sc tới từ 32 bit có TLAST ra khỏi ofdm_qpsk_demap: **1301 chu kỳ = 13,01 µs**
  như nhau ở mọi khung, mọi trường hợp và ở SP = 6/8/100. Tính từ mẫu ADC 12m+11 làm FIR xuất
  mẫu băng gốc đó: **1327 chu kỳ = 13,27 µs** (đo ở SP = 100; ở SP = 6 cột này trong
  `chain_results.txt` ghi 1303 vì mẫu ADC tiếp theo đã tới trước khi FIR tính xong).
  Sau mẫu đó chuỗi chỉ phụ thuộc clock nên giá trị giữ nguyên ở thời gian thực
  (SAMPLE_PERIOD 1042: 13,01 µs ≈ 0,1 chu kỳ mẫu băng gốc 125 µs). Tính từ ADC phải cộng
  thêm trễ nhóm FIR 35,5 mẫu ADC = 0,37 ms (thời gian thực).

## xsim2: mô phỏng bổ sung cho quyển đồ án (DDC, CORDIC, đồng bộ ở SNR thấp)

Theo `docs/CLAUDE_TASK_XSIM2.md`. Kết quả, chú thích đề xuất và các số đọc trên hình:
`results/xsim2_results.md`. Không file nào trong `rtl/`, `tcl/`, `sw/` hay các file dùng chung
(`common.tcl`, `ip_from_bd.tcl`, `waves/wave_lib.tcl`) bị sửa.

```
vivado -mode batch -source sim/vivado/run_xsim2.tcl -tclargs part A      # A | B | C | all
       tùy chọn: cases A1_tone,A2_ofdm   reuse 1 (bỏ qua dựng IP/biên dịch)   fig 0 (không vẽ)
python sim/vivado/py/fig_xsim2.py A        # chỉ vẽ lại hình + kiểm tra từ VCD đã có
python sim/vivado/py/xsim2_pd.py 1000 2000  # phần C: Pd theo SNR (mô hình bit-exact, ~40 s), trước fig_xsim2.py C
sim\vivado\open_wave.bat A1_tone           # mở .wdb + .wcfg trong Vivado GUI
```

| File | Nội dung |
|---|---|
| `run_xsim2.tcl` | vector (`py/xsim2_vec.py`, Python của Vivado) → project `build/xsim2/proj` với IP `dds_lo mix fir_dec bb_split cfo_atan cfo_rot` (cấu hình từ `tcl/ofdm33_rx_bd.tcl`, kiểm nghiêm như `run_chain`) + `rtl/ofdm_sync_sc.v` → snapshot `<tb>_behav` (debug typical) → mỗi ca một xsim trong `build/xsim2/out/<ca>/` → `py/fig_xsim2.py` |
| `tb/tb_ddc_ip.v` | phần A: x16 → mix × dds_lo → fir_dec → bb_split (IP thật) |
| `tb/tb_cordic_ip.v` | phần B1/B2: cfo_atan (translate) hoặc cfo_rot (rotate), từng mẫu một, ghi trễ |
| `tb/tb_sync_rot.v` | phần B3/C: `rtl/ofdm_sync_sc.v` + cfo_atan + cfo_rot như block design; đầu vào băng gốc 8 kHz (`bb.hex`); log độ đo, sự kiện khung, cart/phase/rot |
| `waves/wave_xsim2.tcl` | `wv_make2`: như `wv_make` + marker + khung zoom |
| `waves/wave_<tb>.tcl` | nhóm tín hiệu (`WAVE`), tín hiệu ghi VCD (`VCD`), marker (`MARK`: thanh ghi `mk_*` của testbench ghi `$time`), zoom (`ZOOM`) |
| `py/xsim2_vec.py` | kích thích từng ca (A: tone 33,25 kHz, đoạn khung OFDM từ `sim/mc/mc_chain.py`; B: vectơ góc, âm có CFO + pha bù kiểu RTL, khung có CFO qua DDC bit-exact `sim/mc/rtl_model.ddc_ip`) |
| `py/xsim2_pd.py` | phần C: Monte Carlo Pd theo SNR với thr 180/150/128 và báo động giả trên nhiễu, mô hình `sim/mc/rtl_model.sync` trên cùng kích thích với XSim → `results/xsim2_pd.dat`, `results/xsim2_pd_fa.txt` |
| `py/fig_xsim2.py` | đọc VCD + log của testbench → PASS/FAIL, `results/xsim2_<phần>.txt/.json`, hình `fig_thesis/xsim2_*.png` (cần matplotlib: Python ngoài Vivado; đặt `OFDM_PYPLOT` nếu `python` trong PATH không có matplotlib) |
| `open_wave.tcl`, `open_wave.bat` | mở `build/xsim2/out/<ca>/<ca>.wdb` + `wcfg/xsim2_<ca>.wcfg` trong Vivado GUI (`xsim -gui` bị crash trên máy này, xem trên) |
| `wcfg/xsim2_<ca>.wcfg` | tạo lại mỗi lần chạy; commit được |
| `build/xsim2/snap/` | snapshot đã elaborate của từng testbench (`launch_simulation` của tb sau xóa thư mục `xsim` của tb trước) |
| `fig_thesis/` | hình cho quyển (PNG 300 dpi, rộng 15 cm) |

Các file `.wdb` và `.vcd` (0,1–3,5 MB mỗi ca ở phần A/B) nằm trong `build/xsim2/out/<ca>/`, đã bị bỏ qua
bởi `.gitignore` (`**/build/`). Muốn tạo lại thì chạy lại lệnh `run_xsim2.tcl` của phần tương ứng.

**Thời gian mô phỏng.** Mẫu vào cách nhau `sp` chu kỳ 100 MHz (phần A: 16; 1 mẫu ADC = 160 ns,
1 mẫu băng gốc = 1,92 µs thời gian mô phỏng; B3/C: 16 chu kỳ = 160 ns mỗi mẫu băng gốc; B1/B2: một
vectơ mỗi khi CORDIC trả kết quả, ≈ 28 chu kỳ). Hình trong `fig_thesis/` quy trục về thời gian thực
hoặc chỉ số mẫu. Trên GUI, trục là thời gian mô phỏng.

### Chụp ảnh GUI

1. `sim\vivado\open_wave.bat <ca>` (hoặc `vivado -mode gui -source sim/vivado/open_wave.tcl -tclargs <ca>`).
   Không truyền ca thì script liệt kê các ca có sẵn. Tcl Console in các marker và khung zoom (ns).
2. `.wcfg` đã đặt sẵn nhóm, radix (dec có dấu cho mẫu), dạng Analog cho I/Q và metric, marker và
   thời điểm bắt đầu zoom. Vivado chỉ dùng thời điểm bắt đầu, nên cần kéo chuột chéo xuống-phải qua
   khung thời gian ghi trong bảng dưới. Nếu một đường analog bị phẳng: chuột phải → *Analog Settings →
   Y Range: Auto*.
3. Lưu ảnh tên `Images/xsim_gui_<ca>.png` (*File → Export → Export Waveform* hoặc chụp màn hình).

| Ảnh | Ca | Khung thời gian mô phỏng | Nhóm / marker |
|---|---|---|---|
| `xsim_gui_A1_tone.png` | A1_tone | 17,2–36,2 µs | nhóm 2–5; marker "tin hieu vao" 20,175 µs, "mau ra dau co tin hieu" 22,175 µs, "on dinh (72 he so)" 31,775 µs |
| `xsim_gui_A2_ofdm.png` | A2_ofdm | Zoom Fit (0–1,4 ms) hoặc 228–247 µs | nhóm 2, 4, 5 |
| `xsim_gui_B1_atan.png` | B1_atan | 0,315–2,915 µs | nhóm 2–3; marker "vao dau" 0,415 µs, "ra dau" 0,635 µs (22 clk) |
| `xsim_gui_B2_p20.png` | B2_p20 | Zoom Fit (0–610 µs) | nhóm 4–5: I/Q vào hình sin, phase răng cưa, I/Q ra phẳng |
| `xsim_gui_B3_p20.png` | B3_p20 | 89–199 µs | nhóm 3–5; marker "n0 that" 129,1 µs, "d1"/"d2" (thời điểm tính độ đo), "kich hoat", "CFO", "xuat LTF"; cfo_phase = 2655 |
| `xsim_gui_B3_m50.png` | B3_m50 | 89–199 µs | như B3_p20; cfo_phase = −6554 |
| `xsim_gui_B3_m30.png` (tùy chọn) | B3_m30 | 89–199 µs | như B3_p20; cfo_phase = −3936 |
| `xsim_gui_C1_10.png` | C1_10 | zoom đặt sẵn quanh "n0 that" | nhóm 3–4: `metric_x256` vượt 180, `above`, `plateau`, `trigger` |
| `xsim_gui_C1_05.png` | C1_05 | 88,8–198,8 µs | `metric_x256` tối đa 174 < 180, `above` = 0 |
| `xsim_gui_C3_rmin2000.png` | C3_rmin2000 | 89,1–199,1 µs | `R_h` dưới rmin 2000: `r_ge_rmin` = 0 khi `m_ge_thr` = 1 |
| `xsim_gui_C4_nb_off.png` | C4_nb_off | 20–80 µs | `qp_x256` ≈ 256 nhưng nb_off = 1 ⇒ kích hoạt nhầm ("kich hoat" 68,3 µs) |
| `xsim_gui_C4_nb_on.png` | C4_nb_on | 20–80 µs và 216,8–326,8 µs | `nb_pass` = 0 trên chùm âm; khung thật |
| `xsim_gui_C2_noise.png` | C2_noise | Zoom Fit | `metric_x256` < 100 |

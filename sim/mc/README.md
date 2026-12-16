# Mô phỏng Monte Carlo hiệu năng bộ thu (sim/mc)

Chạy nhiều khung qua mô hình bộ thu mà XSim đã chứng minh trùng từng bit với phần cứng
(`sim/vivado`), lấy số liệu BER/FER/đồng bộ cho chương 6. Không sửa `rtl/`, `tcl/`, `sw/`,
`sim/gen_vectors.py`, `sim/vivado/` — chỉ import lại `model/ofdm_ref.py` và
`sim/vivado/py/ref_model.py`, đọc hệ số FIR từ `tcl/ofdm33_rx_bd.tcl`.

## Cách chạy

Python 3 + numpy + scipy (dùng luôn bản có trong Vivado:
`C:\Xilinx2\Vivado\2024.2\tps\win64\python-3.8.3\python.exe`). Ảnh PNG xem nhanh được vẽ bằng
MATLAB `-batch` (Python của Vivado không có matplotlib); không có MATLAB thì chỉ thiếu PNG.

```
cd sim/mc
python validate.py            # V1-V3 -> results/validation.txt (~20 s); phải PASS trước
python mc_run.py --quick      # thử nhanh toàn bộ (~1 phút)
python mc_run.py              # R1-R4 đầy đủ (~10-15 phút với 14 tiến trình)
python mc_run.py --only R1,R2 --workers 8 --seed 1 --budget-min 60
```

`mc_run.py` đo tốc độ trước, in thời gian xấu nhất ước lượng; nếu vượt `--budget-min`
(mặc định 120 phút) thì tự giảm số khung tối đa và ghi vào `run_log.txt`/`summary.md`.

## File

| File | Nội dung |
|---|---|
| `fec.py` | CRC-16, mã chập K=7 R=1/2 (133/171), xen kẽ 16×112, PN9 seed 0x155, Viterbi cứng — chép đúng `matlab/ofdm_fec_frame.m`, `ofdm_fec_unframe.m` và `fec_decode()` trong `sw/ofdm33_app.c` |
| `rtl_model.py` | DDC trùng IP, `ofdm_sync_sc` (vector hóa, có `ltf_rep`), `ofdm_eq_ctrl` (có `ltf_rep`), CORDIC/FFT xấp xỉ, gọi `cmpy_model`/`demap_model` của `ref_model.py` |
| `mc_chain.py` | một lần thử: phát → kênh → ADC → thu → Viterbi, bộ thu genie, đoạn chỉ có nhiễu |
| `validate.py` | V1, V2, V3 |
| `mc_run.py` | R1–R4, thống kê, `.dat`, `summary.md`, PNG |
| `results/` | `ber_awgn.dat`, `ber_4tap.dat`, `genie_awgn.dat`, `genie_4tap.dat`, `sync.dat`, `falsealarm.txt`, `ltf_rep.dat`, `doppler.dat`, `summary.md`, `validation.txt`, `run_log.txt`, `trials_R1_*.jsonl` (từng khung), `R*.png` |

## Chuỗi mô phỏng

**Phát.** 109 byte payload ngẫu nhiên (seed) + CRC-16/CCITT-FALSE (big-endian) = 111 byte tin →
888 bit (LSB trước) + 2 bit đệm + 6 bit đuôi → mã chập → xen kẽ → XOR PN9 → 1792 bit kênh →
`ofdm_ref.build_frame` (preamble Schmidl-Cox, LTF, [LTF lặp], 16 ký hiệu QPSK + 8 pilot) →
[777 mẫu 0 | khung | 400 mẫu 0] ở 8 kHz như `gen_vectors.py` → nâng tần 33 kHz, 96 kHz.

**Kênh** (mô hình của `gen_vectors.py`): co giãn thời gian theo ppm (`scipy.signal.resample`),
`4tap`: h[0]=1, h[37]=0,5, h[90]=−0,3, h[150]=0,15 (tới 1,56 ms) hoặc `awgn` (1 tia); kênh dao
động (R3): tia trực tiếp + cos(2π f t + φ)·(các tia phản xạ) — đúng tham số `fade` của
`gen_vectors.py`, nhưng **φ ngẫu nhiên đều cho mỗi khung** (gen_vectors cố định φ = 0,5, khi đó mọi
khung thấy cùng một quỹ đạo dao động); AWGN.

**ADC** 24 bit, đỉnh −6 dBFS (`round(rx/max|rx|·0,5·2^23)`), như `gen_chain_vectors.py`.

**Thu** — thanh ghi như XSim: `gain_shift 0, thr 180, rmin 4000, toffs 0, bb_shift 2, nb_off 0`.

| Khối | Mô hình | Mức chính xác |
|---|---|---|
| i2s_ch_sel + DDS + cmpy + FIR /12 | `rtl_model.ddc_ip`: LUT DDS round(32766·cos(2π(pha+½)/2^16)), mẫu DDS đầu = 1·PINC, cmpy [32:17], hệ số round(h·2^18), ÷2^19, xuất mẫu sau mẫu vào 12m+11 | **bit-exact** (0/7340 mẫu sai so với IP thật trong XSim) |
| ofdm_sync_sc | `rtl_model.sync` (= `ref_model.sync_model`, vector hóa, thêm `ltf_rep`) | **bit-exact** (n0, d1, d2, P, luồng cart/phase) |
| CORDIC translate | trunc(atan2(y,x)/π·2^13) | xấp xỉ: lệch IP 0…±1 LSB |
| CORDIC rotate | floor(phép quay số thực) | xấp xỉ: lệch IP ≤ 1,3 LSB (trên ±8191) |
| xFFT 128 | numpy FFT, làm tròn | xấp xỉ: lệch IP ≤ −54,6 dB |
| ofdm_eq_ctrl | `rtl_model.eq` (= `ref_model.eq_model` + `ltf_rep` theo bộ đếm RTL) | **bit-exact** với đầu vào FFT cho trước |
| cmpy Y·conj(H), ofdm_qpsk_demap | `ref_model.cmpy_model`, `ref_model.demap_model` | **bit-exact** |
| Viterbi + CRC (A53) | `fec.viterbi` | **bit-exact** với sw và MATLAB (V3) |

V1 xác nhận cả chuỗi: trên 10 khung XSim, n0 trùng, cfo_phase lệch ≤ 1, chỉ 1 từ 32 bit khác
(1 bit, khung 15 dB).

**Bộ thu genie** (tham chiếu): trên cùng tín hiệu có nhiễu, số thực: lấy mẫu lại đúng (1+ppm),
DDC số thực (cùng bộ lọc, không lượng tử), thời điểm ký hiệu đúng (cửa sổ = phần hữu ích sau CP),
kênh thật tại từng sóng mang của từng ký hiệu = Y_sạch / X (tín hiệu không nhiễu qua cùng xử lý;
gồm đa đường, dao động, lệch đồng hồ, đáp ứng bộ lọc), Z = Y·conj(H), cùng bộ quyết định QPSK và
cùng Viterbi.

## Định nghĩa SNR — khác `gen_vectors.py`

Ở đây SNR là **SNR trong băng 4 kHz**: σ² = p_khung/SNR·(FS/2)/4000, với p_khung là công suất
tín hiệu thu (sạch) đo trên thời gian khung; nhiễu trắng thực ở 96 kHz nên công suất nhiễu
trong băng 31–35 kHz đúng bằng p_khung/SNR. Vì mọi sóng mang mang cùng công suất và CP có
cùng công suất với ký hiệu, Es/N0 của mỗi sóng mang = SNR, và BER QPSK lý thuyết = Q(√SNR)
(V2: genie khớp trong ±0,05 dB).

`sim/gen_vectors.py` dùng σ² = p/SNR·(FS/2)/**2000** với p trung bình trên **mọi mẫu khác 0**
(gồm cả khoảng lặng 777 + 400·n mẫu). Hệ quả (kiểm bằng số): nhiễu trong băng = 2p/SNR (−3,01 dB)
và p nhỏ hơn p_khung theo tỉ lệ khung/(tổng): SNR_thực = SNR_gen − 3,01 dB + 10·log10(p_khung/p) ≈
SNR_gen − 1,5 dB (1 khung), − 2,0 dB (2 khung, các ca XSim), − 2,2 dB (3 khung, mặc định của
gen_vectors). Khi so với hình BER cũ vẽ theo SNR của gen_vectors, dịch trục SNR tương ứng.

## Định nghĩa thống kê

* **Phát hiện (Pd)**: ofdm_sync_sc xuất một khung đầy đủ có |n0 − n0_ref| ≤ 64 mẫu, n0_ref = n0 của
  cùng kênh/ppm/pha dao động khi không có nhiễu. Khung phát hiện khác (nếu có) đếm là `n_false`.
* **BER trước giải mã** (`ber_raw`): bit kênh sau demap so với 1792 bit đã phát, **trên các khung
  phát hiện được**; **BER sau Viterbi** (`ber_coded`): 888 bit tin, trên các khung phát hiện được.
* **FER**: khung không phát hiện, hoặc CRC sai, hoặc CRC đúng nhưng sai bit; số khung CRC đúng
  mà sai bit ghi riêng (`n_undetected`).
* Khoảng tin cậy 95 %: Wilson cho BER, Clopper–Pearson cho FER/Pd; điểm 0 lỗi ghi cận trên
  1 − 0,05^(1/N) ≈ 3/N.
* R1: mỗi điểm ≥ 300 khung, dừng khi ≥ 50 khung lỗi (theo FER), tối đa 1000. AWGN chạy 0…20 dB
  (bước 1) và 22…30 dB (bước 2) — rộng hơn dải 0…14 dB yêu cầu, vì chuỗi thật chỉ đạt BER thô 1e-3
  ở ≈ 15 dB (cần cho tổn thất @1e-3, độ lợi mã @1e-4, CFO @20/30 dB).
* Genie được quét riêng (`genie_awgn.dat`, `genie_4tap.dat`): bước 0,5 dB, 1000 khung/điểm, chỉ bộ thu
  genie; dùng để nội suy SNR của genie tại BER 1e-3 và FER 1e-2 (điểm 0 lỗi dùng cận trên 95 %).
  Cột `ber_genie` trong `ber_*.dat` là genie trên chính các khung của R1.
* Tổn thất do thực hiện = SNR(chuỗi) − SNR(genie) tại cùng BER thô 1e-3 / FER 1e-2 (nội suy tuyến tính
  theo log10). Độ lợi mã = SNR(BER thô 1e-4) − SNR(BER sau Viterbi 1e-4) ở cùng SNR kênh; theo Eb/N0
  trừ thêm 3,01 dB (tỉ lệ mã 1/2).
* R2: sai số CFO = cfo_phase·(8000/128/8192) Hz − ppm·1e-6·33000; báo động giả: chỉ có nhiễu
  ở ADC trong ≥ 300 s thời gian thực mỗi mức (mức nhiễu = nhiễu ADC của khung AWGN ở SNR 0/10/20/30 dB,
  và nhiễu có đỉnh −6 dBFS như khi AGC kéo hết mức lúc im lặng).
* R3: tốc độ có ích = (1 − FER)·106 byte văn bản·8 / (số ký hiệu·20 ms + 150 ms), như `test_ltf.m`.
* R4: v = ppm·1e-6·1500 m/s; giới hạn lý thuyết của bộ ước lượng CFO: |Δf| < 62,5 Hz ⇔ |ppm| < 1894.

Các cột `.dat` (cách bằng dấu cách, có dòng tiêu đề) đọc thẳng bằng pgfplots, ví dụ
`\addplot table[x=snr, y=ber_raw] {ber_4tap.dat};`; `sync.dat` có cột `chan` (0 = AWGN, 1 = 4 tia),
lọc bằng `discard if not={chan}{1}` hoặc `restrict expr to domain`.

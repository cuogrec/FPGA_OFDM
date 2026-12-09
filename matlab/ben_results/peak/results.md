# ben_sim — bảng ngưỡng (tự sinh bởi ben_sim('report'), 2026-12-08 15:16)

SNR = SNR trong băng 4 kHz của tín hiệu thu. "> 25" = chưa đạt trong dải mô phỏng. Lợi dương = cần ít SNR hơn B0.

### ho, đồng bộ thật (Schmidl-Cox) — ho 06/12: 4 CIR (_cir.mat da khu he do, ripple 16/17/10/23 dB, nang luong ngoai CP -19/-18/-18/-18 dB, tre toi 37.9 ms)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 14.6 dB | 16.7 dB | — | — |
| B1w | 1.00 | 14.7 dB | 16.7 dB | -0.1 dB | -0.0 dB |
| R2h | 0.50 | 9.0 dB | 10.0 dB | +5.6 dB | +6.7 dB |
| R2cw | 0.50 | 8.9 dB | 9.9 dB | +5.6 dB | +6.8 dB |
| B0p | 1.00 | 14.6 dB | 16.8 dB | — | — |
| B1p | 1.00 | 10.4 dB | 13.2 dB | +4.2 dB | +3.7 dB |
| R2hp | 0.50 | 9.0 dB | 10.0 dB | +5.6 dB | +6.8 dB |
| R2cp | 0.50 | 4.9 dB | 6.0 dB | +9.7 dB | +10.9 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.32, 13 dB 0.037, 18 dB 0.0059, 23 dB 0

### ho_var, đồng bộ thật (Schmidl-Cox) — ho 06/12 bien doi cham: 93 % co dinh + 7 % khuech tan, tau_c 0,9 s (rho(0,4 s) ~0,975)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 16.2 dB | 24.2 dB | — | — |
| B1w | 1.00 | 16.0 dB | 23.4 dB | +0.2 dB | +0.7 dB |
| R2h | 0.50 | 9.3 dB | 10.8 dB | +6.9 dB | +13.4 dB |
| R2cw | 0.50 | 9.4 dB | 10.4 dB | +6.8 dB | +13.7 dB |
| B0p | 1.00 | 16.7 dB | > 25 | — | — |
| B1p | 1.00 | 13.1 dB | 22.0 dB | +3.6 dB | ? |
| R2hp | 0.50 | 10.2 dB | 12.1 dB | +6.5 dB | ? |
| R2cp | 0.50 | 6.1 dB | 7.2 dB | +10.6 dB | ? |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.3, 13 dB 0.044, 18 dB 0.011, 23 dB 0.0041

### be, đồng bộ thật (Schmidl-Cox) — be 07/12 19:58 (|H| tu LTF): ho -15.4 dB so TB tai 33188 Hz

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 16.5 dB | 18.3 dB | — | — |
| B1w | 1.00 | 16.4 dB | 18.2 dB | +0.1 dB | +0.1 dB |
| R2h | 0.50 | 10.4 dB | 11.7 dB | +6.1 dB | +6.7 dB |
| R2cw | 0.50 | 10.4 dB | 11.5 dB | +6.1 dB | +6.8 dB |
| B0p | 1.00 | 16.5 dB | 18.4 dB | — | — |
| B1p | 1.00 | 12.6 dB | 14.5 dB | +3.9 dB | +4.0 dB |
| R2hp | 0.50 | 10.6 dB | 11.9 dB | +5.9 dB | +6.6 dB |
| R2cp | 0.50 | 6.6 dB | 8.0 dB | +9.9 dB | +10.4 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.29, 13 dB 0.08, 18 dB 0.02, 23 dB 0

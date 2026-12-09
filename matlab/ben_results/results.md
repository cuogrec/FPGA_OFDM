# ben_sim — bảng ngưỡng (tự sinh bởi ben_sim('report'), 2026-12-08 15:16)

SNR = SNR trong băng 4 kHz của tín hiệu thu. "> 25" = chưa đạt trong dải mô phỏng. Lợi dương = cần ít SNR hơn B0.

### awgn, đồng bộ thật (Schmidl-Cox) — AWGN, 1 tia

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 10.2 dB | 11.2 dB | — | — |
| B1 | 1.00 | 8.1 dB | 9.2 dB | +2.1 dB | +1.9 dB |
| S0 | 1.00 | 8.9 dB | 10.0 dB | +1.3 dB | +1.2 dB |
| E1 | 1.00 | 8.4 dB | 9.0 dB | +1.8 dB | +2.2 dB |
| E2 | 0.95 | 8.9 dB | 9.8 dB | +1.3 dB | +1.4 dB |
| R2h | 0.50 | 8.4 dB | 8.9 dB | +1.8 dB | +2.2 dB |
| R2s | 0.50 | 8.4 dB | 8.9 dB | +1.8 dB | +2.2 dB |
| C3 | 0.66 | 8.7 dB | 9.3 dB | +1.5 dB | +1.9 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.24, 13 dB 0.0041, 18 dB 0, 23 dB 0

### 4tap, đồng bộ thật (Schmidl-Cox) — 4 tia sim/mc: h[0]=1, h[37]=0,5, h[90]=-0,3, h[150]=0,15 (mau 96 kHz)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 13.1 dB | 14.6 dB | — | — |
| B1 | 1.00 | 10.8 dB | 12.9 dB | +2.2 dB | +1.7 dB |
| S0 | 1.00 | 10.1 dB | 11.3 dB | +2.9 dB | +3.3 dB |
| E1 | 1.00 | 10.2 dB | 12.4 dB | +2.8 dB | +2.2 dB |
| E2 | 0.95 | 11.3 dB | 12.7 dB | +1.8 dB | +2.0 dB |
| R2h | 0.50 | 9.2 dB | 10.1 dB | +3.9 dB | +4.5 dB |
| R2s | 0.50 | 8.6 dB | 9.2 dB | +4.4 dB | +5.4 dB |
| C3 | 0.66 | 10.0 dB | 11.6 dB | +3.0 dB | +3.0 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.28, 13 dB 0.029, 18 dB 0, 23 dB 0

### ho, đồng bộ thật (Schmidl-Cox) — ho 06/12: 4 CIR (_cir.mat da khu he do, ripple 16/17/10/23 dB, nang luong ngoai CP -19/-18/-18/-18 dB, tre toi 37.9 ms)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 14.5 dB | 17.4 dB | — | — |
| B1 | 1.00 | 12.4 dB | 15.4 dB | +2.0 dB | +2.0 dB |
| S0 | 1.00 | 11.4 dB | 13.0 dB | +3.1 dB | +4.3 dB |
| E1 | 1.00 | 20.0 dB | > 25 | -5.5 dB | ? |
| E2 | 0.95 | 13.2 dB | 16.3 dB | +1.3 dB | +1.1 dB |
| R2h | 0.50 | 9.0 dB | 9.9 dB | +5.5 dB | +7.5 dB |
| R2s | 0.50 | 8.6 dB | 9.2 dB | +5.9 dB | +8.2 dB |
| C3 | 0.66 | 11.2 dB | 13.0 dB | +3.3 dB | +4.3 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.32, 13 dB 0.037, 18 dB 0.0058, 23 dB 0.00086

### ho_var, đồng bộ thật (Schmidl-Cox) — ho 06/12 bien doi cham: 93 % co dinh + 7 % khuech tan, tau_c 0,9 s (rho(0,4 s) ~0,975)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 16.1 dB | 23.5 dB | — | — |
| B1 | 1.00 | 14.5 dB | > 25 | +1.6 dB | ? |
| S0 | 1.00 | 11.8 dB | 14.7 dB | +4.3 dB | +8.8 dB |
| E1 | 1.00 | > 25 | > 25 | ? | ? |
| E2 | 0.95 | 14.6 dB | 24.8 dB | +1.6 dB | -1.3 dB |
| R2h | 0.50 | 9.4 dB | 10.7 dB | +6.8 dB | +12.9 dB |
| R2s | 0.50 | 8.9 dB | 9.5 dB | +7.2 dB | +14.1 dB |
| C3 | 0.66 | 11.9 dB | 15.1 dB | +4.2 dB | +8.4 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.3, 13 dB 0.044, 18 dB 0.011, 23 dB 0.0036

### be, đồng bộ thật (Schmidl-Cox) — be 07/12 19:58 (|H| tu LTF): ho -15.4 dB so TB tai 33188 Hz

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 16.5 dB | 18.3 dB | — | — |
| B1 | 1.00 | 14.5 dB | 16.2 dB | +2.0 dB | +2.1 dB |
| S0 | 1.00 | 12.7 dB | 14.1 dB | +3.8 dB | +4.2 dB |
| E1 | 1.00 | 13.0 dB | 14.3 dB | +3.5 dB | +4.0 dB |
| E2 | 0.95 | 14.7 dB | 16.3 dB | +1.8 dB | +2.0 dB |
| R2h | 0.50 | 10.7 dB | 12.2 dB | +5.7 dB | +6.1 dB |
| R2s | 0.50 | 8.5 dB | 9.2 dB | +7.9 dB | +9.1 dB |
| C3 | 0.66 | 13.0 dB | 14.8 dB | +3.4 dB | +3.5 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.29, 13 dB 0.08, 18 dB 0.02, 23 dB 0

### be_rand, đồng bộ thật (Schmidl-Cox) — be 07/12, hinh dang |H| doi vong ngau nhien (buoc 2 song mang): ho o vi tri bat ky trong bang

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 16.9 dB | 19.0 dB | — | — |
| B1 | 1.00 | 14.8 dB | 17.2 dB | +2.1 dB | +1.8 dB |
| S0 | 1.00 | 13.0 dB | 15.6 dB | +3.9 dB | +3.4 dB |
| E1 | 1.00 | 13.9 dB | 16.1 dB | +3.0 dB | +2.9 dB |
| E2 | 0.95 | 15.1 dB | 17.4 dB | +1.8 dB | +1.6 dB |
| R2h | 0.50 | 10.9 dB | 12.2 dB | +6.0 dB | +6.8 dB |
| R2s | 0.50 | 8.7 dB | 9.4 dB | +8.2 dB | +9.6 dB |
| C3 | 0.66 | 13.4 dB | 15.3 dB | +3.5 dB | +3.7 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.31, 13 dB 0.085, 18 dB 0.024, 23 dB 0.0042

### awgn, đồng bộ lý tưởng — AWGN, 1 tia

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 10.1 dB | 11.1 dB | — | — |
| B1 | 1.00 | 8.2 dB | 9.7 dB | +2.0 dB | +1.4 dB |
| S0 | 1.00 | 8.6 dB | 9.8 dB | +1.5 dB | +1.3 dB |
| E1 | 1.00 | 7.3 dB | 8.6 dB | +2.8 dB | +2.5 dB |
| E2 | 0.95 | 8.7 dB | 9.7 dB | +1.4 dB | +1.4 dB |
| R2h | 0.50 | 6.9 dB | 7.9 dB | +3.3 dB | +3.2 dB |
| R2s | 0.50 | 5.9 dB | 7.0 dB | +4.3 dB | +4.0 dB |
| C3 | 0.66 | 8.2 dB | 9.1 dB | +2.0 dB | +1.9 dB |

BER thô B0 (trước Viterbi): -2 dB 0.42, 3 dB 0.24, 8 dB 0.072, 13 dB 0.004, 18 dB 0, 23 dB 0

### 4tap, đồng bộ lý tưởng — 4 tia sim/mc: h[0]=1, h[37]=0,5, h[90]=-0,3, h[150]=0,15 (mau 96 kHz)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 12.8 dB | 14.2 dB | — | — |
| B1 | 1.00 | 10.9 dB | 12.4 dB | +1.9 dB | +1.8 dB |
| S0 | 1.00 | 10.2 dB | 11.3 dB | +2.7 dB | +2.9 dB |
| E1 | 1.00 | 10.1 dB | 12.2 dB | +2.7 dB | +2.0 dB |
| E2 | 0.95 | 11.0 dB | 12.6 dB | +1.8 dB | +1.6 dB |
| R2h | 0.50 | 8.6 dB | 10.2 dB | +4.2 dB | +4.0 dB |
| R2s | 0.50 | 7.0 dB | 8.3 dB | +5.8 dB | +5.9 dB |
| C3 | 0.66 | 10.0 dB | 11.7 dB | +2.8 dB | +2.5 dB |

BER thô B0 (trước Viterbi): -2 dB 0.42, 3 dB 0.28, 8 dB 0.12, 13 dB 0.029, 18 dB 0.0025, 23 dB 0

### ho, đồng bộ lý tưởng — ho 06/12: 4 CIR (_cir.mat da khu he do, ripple 16/17/10/23 dB, nang luong ngoai CP -19/-18/-18/-18 dB, tre toi 37.9 ms)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 14.6 dB | 17.0 dB | — | — |
| B1 | 1.00 | 12.4 dB | 15.2 dB | +2.2 dB | +1.8 dB |
| S0 | 1.00 | 11.1 dB | 13.0 dB | +3.5 dB | +4.0 dB |
| E1 | 1.00 | 19.8 dB | > 25 | -5.2 dB | ? |
| E2 | 0.95 | 13.2 dB | 17.3 dB | +1.4 dB | -0.3 dB |
| R2h | 0.50 | 8.6 dB | 9.7 dB | +5.9 dB | +7.3 dB |
| R2s | 0.50 | 6.5 dB | 7.9 dB | +8.1 dB | +9.1 dB |
| C3 | 0.66 | 11.2 dB | 13.3 dB | +3.4 dB | +3.7 dB |

BER thô B0 (trước Viterbi): -2 dB 0.43, 3 dB 0.29, 8 dB 0.13, 13 dB 0.036, 18 dB 0.006, 23 dB 0.0009

### ho_var, đồng bộ lý tưởng — ho 06/12 bien doi cham: 93 % co dinh + 7 % khuech tan, tau_c 0,9 s (rho(0,4 s) ~0,975)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 15.9 dB | 24.7 dB | — | — |
| B1 | 1.00 | 14.2 dB | 24.4 dB | +1.7 dB | +0.3 dB |
| S0 | 1.00 | 11.7 dB | 15.2 dB | +4.2 dB | +9.6 dB |
| E1 | 1.00 | > 25 | > 25 | ? | ? |
| E2 | 0.95 | 14.5 dB | > 25 | +1.4 dB | ? |
| R2h | 0.50 | 8.9 dB | 10.7 dB | +7.0 dB | +14.0 dB |
| R2s | 0.50 | 6.6 dB | 8.0 dB | +9.3 dB | +16.7 dB |
| C3 | 0.66 | 11.9 dB | 15.2 dB | +4.0 dB | +9.5 dB |

BER thô B0 (trước Viterbi): -2 dB 0.42, 3 dB 0.29, 8 dB 0.14, 13 dB 0.043, 18 dB 0.011, 23 dB 0.0044

### be, đồng bộ lý tưởng — be 07/12 19:58 (|H| tu LTF): ho -15.4 dB so TB tai 33188 Hz

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 16.4 dB | 18.1 dB | — | — |
| B1 | 1.00 | 14.3 dB | 16.4 dB | +2.1 dB | +1.7 dB |
| S0 | 1.00 | 12.6 dB | 14.2 dB | +3.8 dB | +3.9 dB |
| E1 | 1.00 | 13.1 dB | 14.2 dB | +3.4 dB | +4.0 dB |
| E2 | 0.95 | 14.6 dB | 16.3 dB | +1.8 dB | +1.8 dB |
| R2h | 0.50 | 10.8 dB | 11.9 dB | +5.6 dB | +6.2 dB |
| R2s | 0.50 | 7.2 dB | 8.2 dB | +9.3 dB | +10.0 dB |
| C3 | 0.66 | 13.2 dB | 14.9 dB | +3.2 dB | +3.2 dB |

BER thô B0 (trước Viterbi): -2 dB 0.42, 3 dB 0.33, 8 dB 0.19, 13 dB 0.08, 18 dB 0.02, 23 dB 0

### be_rand, đồng bộ lý tưởng — be 07/12, hinh dang |H| doi vong ngau nhien (buoc 2 song mang): ho o vi tri bat ky trong bang

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 16.8 dB | 18.6 dB | — | — |
| B1 | 1.00 | 14.4 dB | 17.2 dB | +2.3 dB | +1.4 dB |
| S0 | 1.00 | 12.8 dB | 14.5 dB | +3.9 dB | +4.1 dB |
| E1 | 1.00 | 13.7 dB | 15.4 dB | +3.0 dB | +3.2 dB |
| E2 | 0.95 | 14.9 dB | 16.7 dB | +1.9 dB | +1.9 dB |
| R2h | 0.50 | 10.7 dB | 12.1 dB | +6.1 dB | +6.4 dB |
| R2s | 0.50 | 6.9 dB | 8.5 dB | +9.8 dB | +10.1 dB |
| C3 | 0.66 | 13.3 dB | 14.8 dB | +3.5 dB | +3.8 dB |

BER thô B0 (trước Viterbi): -2 dB 0.43, 3 dB 0.32, 8 dB 0.19, 13 dB 0.083, 18 dB 0.023, 23 dB 0

# ben_sim — bảng ngưỡng (tự sinh bởi ben_sim('report'), 2026-12-08 15:16)

SNR = SNR trong băng 4 kHz của tín hiệu thu. "> 25" = chưa đạt trong dải mô phỏng. Lợi dương = cần ít SNR hơn B0.

### awgn, đồng bộ thật (Schmidl-Cox) — AWGN, 1 tia

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 10.3 dB | 11.4 dB | — | — |
| S0 | 1.00 | 9.0 dB | 9.7 dB | +1.3 dB | +1.7 dB |
| E1 | 1.00 | 8.4 dB | 9.0 dB | +1.8 dB | +2.4 dB |
| S1 | 1.00 | 8.4 dB | 8.9 dB | +1.9 dB | +2.5 dB |
| R2s | 0.50 | 8.4 dB | 8.9 dB | +1.9 dB | +2.5 dB |
| R2e | 0.50 | 8.3 dB | 8.7 dB | +2.0 dB | +2.7 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.25, 13 dB 0.0042, 18 dB 0, 23 dB 0

### ho, đồng bộ thật (Schmidl-Cox) — ho 06/12: 4 CIR (_cir.mat da khu he do, ripple 16/17/10/23 dB, nang luong ngoai CP -19/-18/-18/-18 dB, tre toi 37.9 ms)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 14.4 dB | 17.2 dB | — | — |
| S0 | 1.00 | 11.4 dB | 12.9 dB | +3.0 dB | +4.3 dB |
| E1 | 1.00 | 20.2 dB | > 25 | -5.8 dB | ? |
| S1 | 1.00 | 12.0 dB | 15.6 dB | +2.4 dB | +1.6 dB |
| R2s | 0.50 | 8.6 dB | 9.2 dB | +5.8 dB | +8.0 dB |
| R2e | 0.50 | 8.5 dB | 9.1 dB | +5.9 dB | +8.1 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.32, 13 dB 0.037, 18 dB 0.0061, 23 dB 0.00094

### be, đồng bộ thật (Schmidl-Cox) — be 07/12 19:58 (|H| tu LTF): ho -15.4 dB so TB tai 33188 Hz

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 16.5 dB | 18.1 dB | — | — |
| S0 | 1.00 | 12.7 dB | 14.1 dB | +3.7 dB | +4.0 dB |
| E1 | 1.00 | 13.1 dB | 14.4 dB | +3.4 dB | +3.7 dB |
| S1 | 1.00 | 9.9 dB | 11.2 dB | +6.6 dB | +6.8 dB |
| R2s | 0.50 | 8.5 dB | 9.3 dB | +8.0 dB | +8.8 dB |
| R2e | 0.50 | 8.4 dB | 9.1 dB | +8.1 dB | +9.0 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.3, 13 dB 0.08, 18 dB 0.02, 23 dB 0.0026

### be_rand, đồng bộ thật (Schmidl-Cox) — be 07/12, hinh dang |H| doi vong ngau nhien (buoc 2 song mang): ho o vi tri bat ky trong bang

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 17.0 dB | 19.2 dB | — | — |
| S0 | 1.00 | 13.1 dB | 15.5 dB | +3.8 dB | +3.7 dB |
| E1 | 1.00 | 14.0 dB | 16.2 dB | +2.9 dB | +3.0 dB |
| S1 | 1.00 | 11.5 dB | 15.7 dB | +5.4 dB | +3.5 dB |
| R2s | 0.50 | 8.6 dB | 9.2 dB | +8.4 dB | +10.0 dB |
| R2e | 0.50 | 8.4 dB | 9.0 dB | +8.6 dB | +10.2 dB |

BER thô B0 (trước Viterbi): -2 dB 0.5, 3 dB 0.5, 8 dB 0.3, 13 dB 0.083, 18 dB 0.024, 23 dB 0.0041

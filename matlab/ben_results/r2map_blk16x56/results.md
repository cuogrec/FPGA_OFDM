# ben_sim — bảng ngưỡng (tự sinh bởi ben_sim('report'), 2026-12-08 13:06)

SNR = SNR trong băng 4 kHz của tín hiệu thu. "> 25" = chưa đạt trong dải mô phỏng. Lợi dương = cần ít SNR hơn B0.

### awgn, đồng bộ thật (Schmidl-Cox) — AWGN, 1 tia

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 10.3 dB | 11.6 dB | — | — |
| R2h | 0.50 | 8.4 dB | 9.0 dB | +1.9 dB | +2.5 dB |
| R2s | 0.50 | 8.4 dB | 9.0 dB | +1.9 dB | +2.6 dB |

BER thô B0 (trước Viterbi): 6 dB 0.5, 11 dB 0.019, 16 dB 0

### ho, đồng bộ thật (Schmidl-Cox) — ho 06/12: 4 CIR (_cir.mat da khu he do, ripple 16/17/10/23 dB, nang luong ngoai CP -19/-18/-18/-18 dB, tre toi 37.9 ms)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | 14.5 dB | > 25 | — | — |
| R2h | 0.50 | 9.3 dB | 10.4 dB | +5.2 dB | ? |
| R2s | 0.50 | 8.6 dB | 9.3 dB | +5.9 dB | ? |

BER thô B0 (trước Viterbi): 6 dB 0.5, 11 dB 0.066, 16 dB 0.013

### ho_var, đồng bộ thật (Schmidl-Cox) — ho 06/12 bien doi cham: 93 % co dinh + 7 % khuech tan, tau_c 0,9 s (rho(0,4 s) ~0,975)

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | > 25 | > 25 | — | — |
| R2h | 0.50 | 9.7 dB | 12.2 dB | ? | ? |
| R2s | 0.50 | 9.0 dB | 9.6 dB | ? | ? |

BER thô B0 (trước Viterbi): 6 dB 0.5, 11 dB 0.073, 16 dB 0.019

### be_rand, đồng bộ thật (Schmidl-Cox) — be 07/12, hinh dang |H| doi vong ngau nhien (buoc 2 song mang): ho o vi tri bat ky trong bang

| Phương án | Tốc độ tin | SNR @ FER ≤ 10 % | SNR @ FER ≤ 1 % | Lợi so với B0 (B0p với nhóm ..p) @ 10 % | @ 1 % |
|---|---|---|---|---|---|
| B0 | 1.00 | > 25 | > 25 | — | — |
| R2h | 0.50 | 10.8 dB | 12.4 dB | ? | ? |
| R2s | 0.50 | 8.6 dB | 9.3 dB | ? | ? |

BER thô B0 (trước Viterbi): 6 dB 0.5, 11 dB 0.12, 16 dB 0.041

# Monte Carlo -- bo thu OFDM thuy am 33 kHz (mo hinh trung bit voi XSim)

- seed 20261201, 2026-12-01 18:21, chay 14.1 phut, 14 tien trinh
- R1: moi diem >= 300 khung, dung som khi >= 50 khung loi sau giai ma, toi da 1000 khung
- SNR = SNR trong bang 4 kHz (cong suat tin hieu tren thoi gian khung / nhieu trong bang chiem dung); xem README ve quy doi sang SNR danh dinh cua gen_vectors.py

## Kiem tra V1-V3 (results/validation.txt)

    V1  Python chain (rtl_model) on the ADC vectors of the XSim runs (sim/vivado/build/chain)
        V1 PASS
    V2  genie receiver, AWGN 1 path, 0 ppm, 300 frames per point (1792 bits/frame)
        V2 PASS
    V3  FEC (fec.py = matlab/ofdm_fec_frame.m + sw/ofdm33_app.c fec_decode)
        V3 PASS (MATLAB cross-check identical)
    RESULT: V1 PASS, V2 PASS, V3 PASS  (17 s)

## R1 -- BER / FER

| kenh | ton that thuc hien @ BER tho 1e-3 | @ FER 1e-2 | do loi ma @ BER 1e-4 (cung SNR / theo Eb/N0) | SNR cho Pd >= 99% |
|---|---|---|---|---|
| awgn | 4.6 dB (chuoi 14.4 dB, genie 9.8 dB) | 5.5 dB (chuoi 11.5 dB, genie 5.9 dB) | 4.7 dB / 1.7 dB | 7.0 dB |
| 4tap | 3.5 dB (chuoi 19.5 dB, genie 16.0 dB) | 6.3 dB (chuoi 15.3 dB, genie 9.1 dB) | 6.3 dB / 3.3 dB | 8.0 dB |

So khung CRC dung nhung sai bit (khong phat hien duoc): awgn 0, 4tap 0

## R2 -- dong bo

| kenh | SNR | Pd | CFO rms (Hz) | n0 - n0_ref: TB / std / min / max |
|---|---|---|---|---|
| AWGN | 0 | 0.000 | nan | nan / nan / nan / nan |
| AWGN | 4 | 0.213 | 3.615 | 6.03 / 11.42 / -16 / 26 |
| AWGN | 6 | 0.907 | 2.484 | 4.87 / 6.37 / -15 / 23 |
| AWGN | 8 | 1.000 | 2.030 | 6.17 / 2.77 / -3 / 16 |
| AWGN | 10 | 1.000 | 1.455 | 4.09 / 2.66 / -4 / 12 |
| AWGN | 12 | 1.000 | 1.213 | 2.37 / 2.66 / -4 / 13 |
| AWGN | 14 | 1.000 | 0.966 | 0.91 / 2.62 / -4 / 11 |
| AWGN | 16 | 1.000 | 0.758 | 0.15 / 2.12 / -5 / 8 |
| AWGN | 20 | 1.000 | 0.483 | -0.30 / 1.50 / -3 / 4 |
| AWGN | 24 | 1.000 | 0.298 | -0.17 / 1.14 / -3 / 3 |
| AWGN | 30 | 1.000 | 0.150 | 0.05 / 0.90 / -2 / 2 |
| 4 tia 40ppm | 6 | 0.937 | 2.573 | 3.25 / 5.97 / -16 / 20 |
| 4 tia 40ppm | 8 | 1.000 | 1.682 | 3.04 / 3.25 / -12 / 14 |
| 4 tia 40ppm | 10 | 1.000 | 1.389 | 2.41 / 3.71 / -8 / 14 |
| 4 tia 40ppm | 12 | 1.000 | 1.044 | 1.50 / 3.50 / -8 / 10 |
| 4 tia 40ppm | 14 | 1.000 | 0.777 | 1.01 / 2.69 / -7 / 9 |
| 4 tia 40ppm | 16 | 1.000 | 0.607 | 0.50 / 1.67 / -6 / 7 |
| 4 tia 40ppm | 20 | 1.000 | 0.390 | 0.28 / 0.58 / -2 / 3 |
| 4 tia 40ppm | 24 | 1.000 | 0.239 | 0.31 / 0.47 / -1 / 1 |
| 4 tia 40ppm | 30 | 1.000 | 0.129 | 0.40 / 0.49 / 0 / 1 |

Sai so CFO hieu dung: AWGN 10 dB: 1.455 Hz, AWGN 20 dB: 0.483 Hz, AWGN 30 dB: 0.150 Hz, 4 tia 10 dB: 1.389 Hz, 4 tia 20 dB: 0.390 Hz, 4 tia 30 dB: 0.129 Hz

## R2 -- bao dong gia (chi co nhieu)

| muc nhieu | sigma ADC (LSB) | thoi gian | so lan phat hien | mau "above" | max 2abs(P)/R | R trung binh |
|---|---|---|---|---|---|---|
| as SNR 0 dB | 889592 | 300 s | 0 | 0 | 0.472 | 1750711 |
| as SNR 10 dB | 720544 | 300 s | 0 | 0 | 0.501 | 1148559 |
| as SNR 20 dB | 325976 | 300 s | 0 | 0 | 0.467 | 235488 |
| as SNR 30 dB | 112172 | 300 s | 0 | 0 | 0.482 | 27959 |
| noise peak -6 dBFS | 838861 | 300 s | 0 | 0 | 0.485 | 1557054 |

## R3 -- lap LTF (4 tia, 40 ppm, 20 dB, tia phan xa dao dong cos(2 pi f t + phase ngau nhien))

| f dao dong | M | BER tho TB | p95 | xau nhat | FER | Pd | toc do co ich (b/s) |
|---|---|---|---|---|---|---|---|
| tinh | 0 | 7.17e-04 | 2.79e-03 | 5.58e-03 | 0.000 | 1.000 | 1663 |
| tinh | 8 | 6.53e-04 | 2.23e-03 | 6.14e-03 | 0.000 | 1.000 | 1600 |
| tinh | 4 | 6.86e-04 | 1.67e-03 | 3.91e-03 | 0.000 | 1.000 | 1488 |
| 0.5 Hz | 0 | 1.22e-03 | 5.58e-03 | 1.17e-02 | 0.000 | 1.000 | 1663 |
| 0.5 Hz | 8 | 4.35e-04 | 2.23e-03 | 8.37e-03 | 0.000 | 1.000 | 1600 |
| 0.5 Hz | 4 | 5.50e-04 | 2.82e-03 | 5.58e-03 | 0.000 | 1.000 | 1488 |
| 1.0 Hz | 0 | 3.41e-03 | 1.12e-02 | 2.34e-02 | 0.000 | 1.000 | 1663 |
| 1.0 Hz | 8 | 1.03e-03 | 3.93e-03 | 7.25e-03 | 0.000 | 1.000 | 1600 |
| 1.0 Hz | 4 | 4.27e-04 | 2.23e-03 | 2.79e-03 | 0.000 | 1.000 | 1488 |
| 2.0 Hz | 0 | 7.81e-03 | 2.46e-02 | 3.35e-02 | 0.030 | 1.000 | 1613 |
| 2.0 Hz | 8 | 3.79e-03 | 8.93e-03 | 1.45e-02 | 0.005 | 1.000 | 1592 |
| 2.0 Hz | 4 | 1.40e-03 | 3.35e-03 | 5.58e-03 | 0.000 | 1.000 | 1488 |

Toc do co ich = (1 - FER) x 106 byte van ban x 8 / (so ky hieu x 20 ms + 150 ms khoang cach), nhu test_ltf.m.

## R4 -- lech dong ho (4 tia, 25 dB)

| ppm | v (m/s) | CFO that (Hz) | Pd | BER tho | FER | CFO rms err (Hz) |
|---|---|---|---|---|---|---|
| -3000 | -4.50 | -99.0 | 1.00 | 5.01e-01 | 1.00 | 125.53 |
| -2500 | -3.75 | -82.5 | 1.00 | 5.01e-01 | 1.00 | 125.24 |
| -2000 | -3.00 | -66.0 | 1.00 | 5.01e-01 | 1.00 | 124.85 |
| -1900 | -2.85 | -62.7 | 1.00 | 4.61e-01 | 0.94 | 119.75 |
| -1850 | -2.77 | -61.0 | 1.00 | 1.56e-02 | 0.09 | 0.48 |
| -1750 | -2.62 | -57.7 | 1.00 | 1.32e-02 | 0.03 | 0.52 |
| -1500 | -2.25 | -49.5 | 1.00 | 5.85e-03 | 0.02 | 0.31 |
| -1000 | -1.50 | -33.0 | 1.00 | 3.01e-04 | 0.00 | 0.24 |
| -500 | -0.75 | -16.5 | 1.00 | 0.00e+00 | 0.00 | 0.34 |
| +0 | +0.00 | +0.0 | 1.00 | 0.00e+00 | 0.00 | 0.28 |
| +500 | +0.75 | +16.5 | 1.00 | 5.58e-06 | 0.00 | 0.30 |
| +1000 | +1.50 | +33.0 | 1.00 | 4.35e-04 | 0.00 | 0.25 |
| +1500 | +2.25 | +49.5 | 1.00 | 3.59e-03 | 0.00 | 0.27 |
| +1750 | +2.62 | +57.7 | 1.00 | 9.57e-03 | 0.00 | 0.53 |
| +1850 | +2.77 | +61.0 | 1.00 | 1.34e-02 | 0.06 | 0.50 |
| +1900 | +2.85 | +62.7 | 1.00 | 1.96e-02 | 0.04 | 12.52 |
| +2000 | +3.00 | +66.0 | 1.00 | 4.99e-01 | 1.00 | 125.41 |
| +2500 | +3.75 | +82.5 | 1.00 | 5.00e-01 | 1.00 | 125.78 |
| +3000 | +4.50 | +99.0 | 1.00 | 4.99e-01 | 1.00 | 125.33 |

Gioi han (FER <= 1% va Pd >= 99% tren luoi diem): -1000 ... +1750 ppm, tuong ung v = -1.50 ... 2.62 m/s (v = ppm x 1e-6 x 1500 m/s). Gioi han ly thuyet cua uoc luong CFO Schmidl-Cox: |df| < 62.5 Hz <=> |ppm| < 1894.

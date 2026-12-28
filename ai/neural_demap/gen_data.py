"""gen_data.py: sinh khung mô phỏng, lưu đầu ra FFT Y của bộ thu (mô hình khớp RTL) + bit đã phát.

Mỗi khung: payload ngẫu nhiên -> FEC -> OFDM -> kênh -> ADC 24 bit -> DDC/đồng bộ khớp RTL ->
CORDIC/FFT -> lưu Y (17 x 64 sóng mang hoạt động), bit kênh đã phát (1792), info (111 byte),
và bit cứng của chính bộ thu RTL (để làm baseline "hệ thống hiện tại").

Chạy:  python gen_data.py --set train --n 4000
       python gen_data.py --set test           (lưới SNR x kịch bản kênh cố định)
"""
import argparse
import os
import time
from multiprocessing import Pool

import numpy as np

from common import ACT, C, RM, fec

# Kịch bản kênh. 'unseen' không bao giờ xuất hiện trong tập huấn luyện.
SCEN = {
    'awgn':        dict(chan='awgn', ppm=0,    fade=0.0),
    '4tap':        dict(chan='4tap', ppm=40,   fade=0.0),
    '4tap_fade1':  dict(chan='4tap', ppm=40,   fade=1.0),
    '4tap_1000ppm': dict(chan='4tap', ppm=1000, fade=0.0),
    'unseen_fade2_1500ppm': dict(chan='4tap', ppm=-1500, fade=2.0),
}
TRAIN_SCEN = ['awgn', '4tap', '4tap_fade1', '4tap_1000ppm']


def one(args):
    scen, snr, seed = args
    cfg = SCEN[scen]
    rng = np.random.default_rng(seed)
    fade_ph = rng.uniform(0, 2 * np.pi)
    ppm = cfg['ppm']
    if scen != 'awgn' and seed % 2:                     # trộn dấu lệch đồng hồ
        ppm = -ppm
    info = fec.make_info(rng.integers(0, 256, 109).astype(np.uint8))
    bits, fr, bb, tx = C.build_tx(info, 0)
    clean = C.channel(tx, cfg['chan'], ppm, cfg['fade'], fade_ph)
    a0, a1 = C.frame_span(len(fr), ppm)
    rx, _ = C.add_noise(clean, snr, a0, a1, rng)
    b = RM.ddc_ip(C.to_adc(rx))
    frames = [f for f in RM.sync(b[0], b[1]) if f['complete']]
    ref = C.n0_ref(cfg['chan'], ppm, cfg['fade'], fade_ph, 0)
    exp = ref if ref is not None else C.LEAD + 27
    hit = [f for f in frames if abs(f['n0'] - exp) <= 64]
    if not hit:
        return None                                     # không phát hiện được khung: bỏ (bài toán là giải ánh xạ)
    Y = RM.rot_fft(hit[0])
    hard, _, _ = RM.demap_bits(Y)
    return dict(Y=Y[:, ACT].astype(np.complex64), bits=bits.astype(np.uint8), info=info,
                hard=hard.astype(np.uint8), snr=float(snr), scen=scen, ppm=ppm)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--set', choices=['train', 'test'], required=True)
    ap.add_argument('--n', type=int, default=4000)
    ap.add_argument('--per-point', type=int, default=150)
    ap.add_argument('--workers', type=int, default=max(1, (os.cpu_count() or 2)))
    ap.add_argument('--out', default=None)
    a = ap.parse_args()
    rng = np.random.default_rng(1 if a.set == 'train' else 2)
    if a.set == 'train':                                # SNR ngẫu nhiên 2..20 dB, 4 kịch bản đã biết
        jobs = [(TRAIN_SCEN[rng.integers(len(TRAIN_SCEN))], float(rng.uniform(2, 20)), 10_000_000 + i)
                for i in range(a.n)]
    else:                                               # lưới cố định, seed khác hẳn tập train
        jobs = [(s, float(snr), 50_000_000 + 1000 * k + j)
                for k, (s, snr) in enumerate((s, snr) for s in SCEN for snr in range(4, 21, 2))
                for j in range(a.per_point)]
    t = time.time()
    with Pool(a.workers) as p:
        res = [r for r in p.imap(one, jobs, chunksize=16) if r is not None]
    out = a.out or os.path.join(os.path.dirname(os.path.abspath(__file__)), 'data', a.set + '.npz')
    os.makedirs(os.path.dirname(out), exist_ok=True)
    np.savez_compressed(out, Y=np.stack([r['Y'] for r in res]), bits=np.stack([r['bits'] for r in res]),
                        info=np.stack([r['info'] for r in res]), hard=np.stack([r['hard'] for r in res]),
                        snr=np.array([r['snr'] for r in res]), scen=np.array([r['scen'] for r in res]),
                        ppm=np.array([r['ppm'] for r in res]))
    print(f'{a.set}: {len(res)}/{len(jobs)} khung phát hiện được, {time.time() - t:.0f} s -> {out}')


if __name__ == '__main__':
    main()

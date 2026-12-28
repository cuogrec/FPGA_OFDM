"""train_eval.py: huấn luyện bộ giải ánh xạ mềm MLP và so với hai baseline.

Ba bộ thu, cùng đầu vào Y (đầu ra FFT của mô hình RTL), cùng mã chập K=7:
  hard    : bộ thu hiện tại trên FPGA (bit cứng của mô hình RTL) + Viterbi cứng (= sw)
  classic : LLR cổ điển = phiên bản mềm của chính bộ giải ánh xạ FPGA + Viterbi mềm
  mlp     : LLR do mạng MLP nhỏ tính từ đặc trưng của từng RE + Viterbi mềm

Chạy:  python train_eval.py      (cần data/train.npz, data/test.npz từ gen_data.py)
"""
import json
import os
import time

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
import numpy as np
from sklearn.neural_network import MLPClassifier
from sklearn.preprocessing import StandardScaler

from common import ACT, fec, llr_classic, viterbi_soft
from features import NF, dataset, frame_features

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'results')
NAMES = {'hard': 'Hiện tại (bit cứng + Viterbi cứng)', 'classic': 'LLR cổ điển + Viterbi mềm',
         'mlp': 'MLP + Viterbi mềm'}


def mlp_llr(model, scaler, Yact):
    p = model.predict_proba(scaler.transform(frame_features(Yact)))   # (896, 2): P(bit = 1)
    p = np.clip(np.asarray(p), 1e-6, 1 - 1e-6)
    return np.log((1 - p) / p).reshape(-1)                             # dương = bit 0


def snr_at(snrs, fer, target):
    """SNR (nội suy log) tại đó FER cắt ngưỡng target; NaN nếu không cắt trong lưới."""
    f = np.maximum(np.asarray(fer), 1e-4)
    for i in range(len(snrs) - 1):
        if f[i] >= target > f[i + 1]:
            a, b = np.log10(f[i]), np.log10(f[i + 1])
            return snrs[i] + (np.log10(target) - a) / (b - a) * (snrs[i + 1] - snrs[i])
    return float('nan')


def main():
    os.makedirs(OUT, exist_ok=True)
    t0 = time.time()
    X, yb, _ = dataset(os.path.join(HERE, 'data', 'train.npz'))
    rng = np.random.default_rng(0)
    sel = rng.choice(len(X), min(600_000, len(X)), replace=False)
    scaler = StandardScaler().fit(X[sel])
    model = MLPClassifier(hidden_layer_sizes=(64, 32), activation='relu', batch_size=1024,
                          learning_rate_init=1e-3, max_iter=40, early_stopping=True,
                          validation_fraction=0.1, n_iter_no_change=4, random_state=0)
    model.fit(scaler.transform(X[sel]), yb[sel])
    print(f'huấn luyện MLP: {len(sel)} RE, {model.n_iter_} epoch, {time.time() - t0:.0f} s')

    with np.load(os.path.join(HERE, 'data', 'test.npz')) as z:
        d = {k: z[k] for k in z.files}
    n = len(d['snr'])
    Yfull = np.zeros((n, 17, 128), complex); Yfull[:, :, ACT] = d['Y']
    L_cl = np.stack([llr_classic(Yfull[i]) for i in range(n)])
    L_ml = np.stack([mlp_llr(model, scaler, d['Y'][i]) for i in range(n)])
    bits, info = d['bits'], d['info']

    ok = {}
    _, ok['hard'], _ = fec.viterbi(d['hard'])
    ok['classic'] = viterbi_soft(L_cl)[1]
    ok['mlp'] = viterbi_soft(L_ml)[1]
    raw = {'hard': (d['hard'] != bits).mean(1), 'classic': ((L_cl < 0) != bits).mean(1),
           'mlp': ((L_ml < 0) != bits).mean(1)}

    rows, summary = [], {}
    scens = list(dict.fromkeys(d['scen']))
    fig, axes = plt.subplots(1, len(scens), figsize=(4 * len(scens), 3.6), sharey=True)
    for ax, sc in zip(axes, scens):
        m = d['scen'] == sc
        snrs = sorted(set(d['snr'][m]))
        summary[sc] = {}
        for k in ('hard', 'classic', 'mlp'):
            fer = [1 - ok[k][m & (d['snr'] == s)].mean() for s in snrs]
            ber = [raw[k][m & (d['snr'] == s)].mean() for s in snrs]
            for s, fe, be in zip(snrs, fer, ber):
                rows.append(dict(scen=sc, snr=s, rx=k, n=int((m & (d['snr'] == s)).sum()), fer=fe, ber_raw=be))
            summary[sc][k] = dict(snr_fer_10pct=snr_at(snrs, fer, 0.1), snr_fer_1pct=snr_at(snrs, fer, 0.01))
            ax.semilogy(snrs, np.maximum(fer, 1e-3), 'o-', ms=3, label=NAMES[k])
        ax.set_title(sc, fontsize=9); ax.set_xlabel('SNR trong băng (dB)'); ax.grid(alpha=0.3)
        ax.set_ylim(1e-3, 1.2)
    axes[0].set_ylabel('FER (sau Viterbi + CRC)'); axes[0].legend(fontsize=7)
    fig.tight_layout(); fig.savefig(os.path.join(OUT, 'fer_vs_snr.png'), dpi=130); plt.close(fig)

    import csv
    with open(os.path.join(OUT, 'fer_ber.csv'), 'w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
    json.dump(summary, open(os.path.join(OUT, 'summary.json'), 'w'), indent=2)

    print('\nSNR cần để FER = 10 % / 1 % (dB); thấp hơn = tốt hơn')
    print(f'{"kịch bản":24s} {"hiện tại":>16s} {"LLR cổ điển":>16s} {"MLP":>16s}')
    for sc in scens:
        cells = [f'{summary[sc][k]["snr_fer_10pct"]:6.1f} / {summary[sc][k]["snr_fer_1pct"]:5.1f}' for k in ('hard', 'classic', 'mlp')]
        print(f'{sc:24s} ' + ' '.join(f'{c:>16s}' for c in cells))
    print(f'\nBER thô trung bình: hiện tại {raw["hard"].mean():.4f}, cổ điển {raw["classic"].mean():.4f}, MLP {raw["mlp"].mean():.4f}')
    print(f'tổng thời gian {time.time() - t0:.0f} s')


if __name__ == '__main__':
    main()

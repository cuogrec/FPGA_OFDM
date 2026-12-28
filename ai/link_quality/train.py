"""train.py: dự đoán khung KẾ TIẾP có lỗi hay không, từ lịch sử các khung trước (hướng 1).

Bài toán: tại khe k, chỉ biết những gì bộ thu đã thấy ở các khe k-1, k-2, ... (CRC đúng/sai,
số bit kênh lỗi raw_err, CFO, khung mất) và cấu hình bộ thu (FEC, gain_shift, rmin, AGC).
Dự đoán xác suất khe k lỗi (CRC sai hoặc mất). Ứng dụng: truyền thích nghi, ví dụ bật FEC,
tăng biên độ hoặc phát lại trước khi khung hỏng.

KHÔNG dùng biên độ phát (amp) làm đặc trưng: bên thu thật không biết giá trị này.

Đánh giá: chia theo LẦN CHẠY (GroupKFold), không chia ngẫu nhiên theo khung, vì các khung
trong cùng một lần chạy rất giống nhau; chia ngẫu nhiên sẽ cho điểm cao giả tạo.

Chạy:  python train.py [--frames frames.csv] [--out results]
"""
import argparse
import json
import os

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.inspection import permutation_importance
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import (balanced_accuracy_score, brier_score_loss, f1_score,
                             roc_auc_score, roc_curve)
from sklearn.model_selection import GroupKFold
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

W = 5            # số khe lịch sử
ALPHA = 0.3      # hệ số trung bình trượt hàm mũ (EWMA)


def add_features(df):
    """Đặc trưng tại khe k chỉ dùng dữ liệu của các khe < k trong cùng lần chạy."""
    out = []
    for run, g in df.groupby('run', sort=False):
        g = g.sort_values('slot').copy()
        chb = g['ch_ber'].fillna(0.5)                     # khung mất: coi như kênh rất tệ
        cfo = g['cfo_hz'].abs()
        for i in range(1, W + 1):
            g[f'fail_l{i}'] = g['fail'].shift(i)
            g[f'chber_l{i}'] = chb.shift(i)
        for i in range(1, 4):
            g[f'recv_l{i}'] = g['received'].shift(i)
        g['cfo_l1'] = cfo.shift(1)
        g['cfo_std_w'] = g['cfo_hz'].shift(1).rolling(W, min_periods=2).std()
        g['fail_ewma'] = g['fail'].shift(1).ewm(alpha=ALPHA, adjust=False).mean()
        g['chber_ewma'] = chb.shift(1).ewm(alpha=ALPHA, adjust=False).mean()
        g['chber_max_w'] = chb.shift(1).rolling(W, min_periods=1).max()
        out.append(g.iloc[W:])                            # bỏ W khe đầu (chưa đủ lịch sử)
    d = pd.concat(out, ignore_index=True)
    d['log_rmin'] = np.log10(d['rmin'].clip(lower=1))
    d['agc'] = d['agc'].fillna(0)
    return d


FEATURES = ([f'fail_l{i}' for i in range(1, W + 1)] + [f'chber_l{i}' for i in range(1, W + 1)] +
            [f'recv_l{i}' for i in range(1, 4)] +
            ['cfo_l1', 'cfo_std_w', 'fail_ewma', 'chber_ewma', 'chber_max_w',
             'fec', 'gain_shift', 'log_rmin', 'agc'])


def metrics(y, p, thr=0.5):
    yhat = (p >= thr).astype(int)
    r = dict(acc=float((yhat == y).mean()), bal_acc=float(balanced_accuracy_score(y, yhat)),
             f1_fail=float(f1_score(y, yhat, zero_division=0)), brier=float(brier_score_loss(y, np.clip(p, 0, 1))))
    r['auc'] = float(roc_auc_score(y, p)) if len(np.unique(y)) == 2 and len(np.unique(p)) > 1 else float('nan')
    return r


def main():
    ap = argparse.ArgumentParser()
    here = os.path.dirname(os.path.abspath(__file__))
    ap.add_argument('--frames', default=os.path.join(here, 'frames.csv'))
    ap.add_argument('--out', default=os.path.join(here, 'results'))
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)

    raw = pd.read_csv(a.frames)
    d = add_features(raw)
    d = d.dropna(subset=['fec', 'gain_shift', 'log_rmin']).reset_index(drop=True)
    d['cfo_l1'] = d['cfo_l1'].fillna(0)
    d['cfo_std_w'] = d['cfo_std_w'].fillna(0)
    y = d['fail'].values.astype(int)
    X = d[FEATURES].values
    groups = d['run'].values

    # Lần chạy "lẫn lộn": có cả khung tốt lẫn khung lỗi. Đây là chỗ dự đoán thật sự có ý nghĩa;
    # ở lần chạy toàn tốt hoặc toàn hỏng, đoán "giống khung trước" đã gần như luôn đúng.
    fer_run = d.groupby('run')['fail'].transform('mean')
    mixed = ((fer_run > 0.05) & (fer_run < 0.95)).values

    preds = {k: np.zeros(len(d)) for k in ('majority', 'persistence', 'ewma', 'chber_rule', 'logreg', 'gboost')}
    gkf = GroupKFold(n_splits=5)
    for tr, te in gkf.split(X, y, groups):
        preds['majority'][te] = y[tr].mean()
        preds['persistence'][te] = d['fail_l1'].values[te]
        preds['ewma'][te] = d['fail_ewma'].values[te]
        rule = LogisticRegression().fit(d[['chber_l1']].values[tr], y[tr])   # luật 1 biến: BER kênh khung trước
        preds['chber_rule'][te] = rule.predict_proba(d[['chber_l1']].values[te])[:, 1]
        lr = make_pipeline(StandardScaler(), LogisticRegression(max_iter=2000, C=1.0)).fit(X[tr], y[tr])
        preds['logreg'][te] = lr.predict_proba(X[te])[:, 1]
        gb = HistGradientBoostingClassifier(max_iter=300, learning_rate=0.05, max_leaf_nodes=15,
                                            l2_regularization=1.0, random_state=0).fit(X[tr], y[tr])
        preds['gboost'][te] = gb.predict_proba(X[te])[:, 1]

    names = {'majority': 'Đoán theo tỉ lệ chung', 'persistence': 'Giống khung trước',
             'ewma': 'Trung bình trượt lỗi', 'chber_rule': 'Luật BER kênh khung trước',
             'logreg': 'Hồi quy logistic (mọi đặc trưng)', 'gboost': 'Gradient boosting (mọi đặc trưng)'}
    rows = []
    for k, p in preds.items():
        for subset, mask in (('tất cả', np.ones(len(d), bool)), ('lần chạy lẫn lộn', mixed)):
            r = metrics(y[mask], p[mask])
            r.update(model=names[k], subset=subset, n=int(mask.sum()), fail_rate=float(y[mask].mean()))
            rows.append(r)
    res = pd.DataFrame(rows)[['subset', 'model', 'n', 'fail_rate', 'acc', 'bal_acc', 'f1_fail', 'auc', 'brier']]
    res.to_csv(os.path.join(a.out, 'metrics.csv'), index=False)
    pd.set_option('display.width', 160)
    print(res.round(3).to_string(index=False))

    # ----- đường ROC trên lần chạy lẫn lộn -----
    fig, ax = plt.subplots(figsize=(5.5, 5))
    for k in ('persistence', 'ewma', 'chber_rule', 'logreg', 'gboost'):
        fpr, tpr, _ = roc_curve(y[mixed], preds[k][mixed])
        ax.plot(fpr, tpr, label=f'{names[k]} (AUC {roc_auc_score(y[mixed], preds[k][mixed]):.2f})')
    ax.plot([0, 1], [0, 1], ':', color='grey')
    ax.set_xlabel('Tỉ lệ báo động nhầm'); ax.set_ylabel('Tỉ lệ bắt đúng khung lỗi')
    ax.set_title('Dự đoán khung kế tiếp lỗi (lần chạy lẫn lộn)')
    ax.legend(fontsize=7, loc='lower right'); fig.tight_layout()
    fig.savefig(os.path.join(a.out, 'roc_mixed.png'), dpi=130); plt.close(fig)

    # ----- tầm quan trọng của đặc trưng (gradient boosting huấn luyện trên toàn bộ) -----
    gb_all = HistGradientBoostingClassifier(max_iter=300, learning_rate=0.05, max_leaf_nodes=15,
                                            l2_regularization=1.0, random_state=0).fit(X, y)
    pi = permutation_importance(gb_all, X[mixed], y[mixed], scoring='roc_auc', n_repeats=10, random_state=0)
    imp = pd.Series(pi.importances_mean, index=FEATURES).sort_values()
    imp.to_csv(os.path.join(a.out, 'feature_importance.csv'))
    fig, ax = plt.subplots(figsize=(5.5, 6))
    imp.plot.barh(ax=ax, color='#4C72B0')
    ax.set_xlabel('Giảm AUC khi xáo trộn đặc trưng'); ax.set_title('Đặc trưng nào quan trọng')
    fig.tight_layout(); fig.savefig(os.path.join(a.out, 'feature_importance.png'), dpi=130); plt.close(fig)

    # ----- ví dụ chuỗi thời gian: lần chạy lẫn lộn có nhiều khe nhất -----
    d['p_gboost'] = preds['gboost']
    ex = d[mixed].groupby('run').size().sort_values(ascending=False).index[:2]
    fig, axes = plt.subplots(len(ex), 1, figsize=(9, 2.6 * len(ex)), sharex=False)
    for ax, run in zip(np.atleast_1d(axes), ex):
        g = d[d.run == run]
        ax.step(g['slot'], g['fail'], where='mid', color='#C44E52', lw=1, label='khung lỗi thật (1 = lỗi)')
        ax.plot(g['slot'], g['p_gboost'], color='#4C72B0', lw=1.2, label='xác suất lỗi dự đoán')
        ax.set_ylim(-0.05, 1.05); ax.set_title(run, fontsize=9); ax.set_ylabel('lỗi')
    np.atleast_1d(axes)[0].legend(fontsize=7, loc='upper right'); np.atleast_1d(axes)[-1].set_xlabel('khe khung')
    fig.tight_layout(); fig.savefig(os.path.join(a.out, 'example_runs.png'), dpi=130); plt.close(fig)

    # ----- phân tích phụ: FEC chịu được BER kênh bao nhiêu (khung nhận được, chế độ FEC) -----
    rec = raw[(raw.received == 1) & (raw.fec == 1)].copy()
    bins = [0, 0.01, 0.02, 0.04, 0.06, 0.08, 0.10, 0.12, 0.15, 0.2, 1]
    rec['bin'] = pd.cut(rec['ch_ber'], bins, include_lowest=True)
    curve = rec.groupby('bin', observed=True).agg(n=('fail', 'size'), p_fail=('fail', 'mean')).reset_index()
    curve['bin'] = curve['bin'].astype(str)
    curve.to_csv(os.path.join(a.out, 'fec_threshold.csv'), index=False)
    print('\nFEC: xác suất CRC sai theo BER kênh của chính khung đó')
    print(curve.round(3).to_string(index=False))

    summary = dict(n_slots=int(len(d)), n_runs=int(d.run.nunique()), n_mixed_runs=int(d[mixed].run.nunique()),
                   n_mixed_slots=int(mixed.sum()), fail_rate=float(y.mean()), fail_rate_mixed=float(y[mixed].mean()))
    json.dump(summary, open(os.path.join(a.out, 'summary.json'), 'w'), indent=2, ensure_ascii=False)
    print('\n', summary)


if __name__ == '__main__':
    main()

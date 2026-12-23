"""build_dataset.py: gom các lần chạy 'g' (matlab/data/**/*_g_*.csv + .log, tìm cả thư mục con như
xo_20261110-1118/, be_20261130/, ho_20261206/) thành một bảng theo khung.

Mỗi dòng của bảng = một "khe khung" (frame slot) trong một lần chạy:
  - khung nhận được (có dòng F trong CSV): crc_ok, cfo_hz, raw_err (số bit kênh lỗi), bit_err
  - khung bị mất (bộ thu không phát hiện): suy ra từ khoảng cách thời gian t_ms giữa hai khung liên tiếp
Nhãn fail = 1 nếu khung lỗi CRC hoặc bị mất.

Chạy:  python build_dataset.py [--data ../../matlab/data] [--out frames.csv]
"""
import argparse
import glob
import os
import re

import numpy as np
import pandas as pd

NBITS = 1792          # số bit kênh mỗi khung (224 byte không mã hóa; FEC 1/2 cũng ~1792 bit mã)
# raw_err trong CSV của rx_log = số bit KÊNH sai ước lượng (app_parse_line.m): không mã = bit_err, FEC = bit đã sửa,
# REP2 (app rev 3.9, fec 2) = erased + 2 x fixed; CSV từ rev 3.9 có thêm cột erased (NaN trừ khung REP2).


def parse_log(path):
    """Cấu hình bộ thu lúc chạy: dòng 'gain_shift ... rmin ... test ... fec ...' trong log."""
    cfg = dict(gain_shift=np.nan, rmin=np.nan, test=np.nan, fec=np.nan, agc=0, nb=np.nan, ltf=np.nan,
               detected=np.nan, demapped=np.nan, i2s_drops=np.nan)
    with open(path, encoding='utf-8', errors='replace') as f:
        txt = f.read()
    m = None
    for m in re.finditer(r'^gain_shift.*$', txt, re.M):
        pass                                    # dòng cấu hình cuối cùng trước lệnh g
    if m:
        line = m.group(0)
        for key in ('gain_shift', 'rmin', 'test', 'fec', 'agc', 'nb', 'ltf'):
            mm = re.search(r'\b' + key + r'\s+(\d+)', line)
            if mm:
                cfg[key] = int(mm.group(1))
    mm = re.search(r'detected (\d+), demapped (\d+), I2S drops (\d+)', txt)
    if mm:
        cfg['detected'], cfg['demapped'], cfg['i2s_drops'] = map(int, mm.groups())
    cfg['agc_events'] = len(re.findall(r'^# AGC gain_shift', txt, re.M))
    return cfg


def env_of(tag, date):
    """Môi trường đo, suy từ tên lần chạy và ngày (chỉ dùng để phân tích, KHÔNG làm đặc trưng)."""
    if tag.startswith('be'):
        return 'be'
    if tag.startswith('vitri_moi'):
        return 'vitri_moi'
    if tag.startswith('ho'):
        return 'ho'                       # do ngoai ho (test_ho, tu 06/12/2026)
    if date >= '20261130':
        return 'be'
    return 'xo'


def load_run(csv_path):
    base = os.path.basename(csv_path)[:-4]
    m = re.match(r'(\d{8})_(\d{6})_g_(.+)$', base)
    date, _, tag = m.groups()
    log_path = csv_path[:-4] + '.log'
    cfg = parse_log(log_path) if os.path.exists(log_path) else {}
    fr = pd.read_csv(csv_path)
    if len(fr) < 5:
        return None                           # lần chạy không có khung (im lặng, chỉ tone...)
    fr = fr.sort_values('t_ms').reset_index(drop=True)

    # Lưới khe: chu kỳ khung T = trung vị khoảng cách thời gian; khoảng ~2T nghĩa là mất 1 khung
    dt = np.diff(fr['t_ms'].values)
    T = float(np.median(dt))
    slot = np.concatenate([[0], np.cumsum(np.maximum(1, np.round(dt / T)).astype(int))])
    fr['slot'] = slot
    full = pd.DataFrame({'slot': np.arange(slot[-1] + 1)})
    full = full.merge(fr, on='slot', how='left')
    full['received'] = full['crc_ok'].notna().astype(int)
    full['crc_ok'] = full['crc_ok'].fillna(0).astype(int)
    full['fail'] = 1 - full['crc_ok']
    full['ch_ber'] = full['raw_err'] / NBITS          # NaN cho khung bị mất
    full['run'] = base
    full['tag'] = tag
    full['date'] = date
    full['env'] = env_of(tag, date)
    full['period_ms'] = T
    for k, v in cfg.items():
        full[k] = v
    return full


def main():
    ap = argparse.ArgumentParser()
    here = os.path.dirname(os.path.abspath(__file__))
    ap.add_argument('--data', default=os.path.join(here, '..', '..', 'matlab', 'data'))
    ap.add_argument('--out', default=os.path.join(here, 'frames.csv'))
    a = ap.parse_args()

    runs = []
    # de quy: du lieu do duoc xep theo dot vao thu muc con (log .log nam canh file .csv)
    for p in sorted(glob.glob(os.path.join(a.data, '**', '*_g_*.csv'), recursive=True)):
        if p.endswith('_x.csv'):              # khung của RX2 (app 4.1+), khác cột; file cùng tên không có _x là khung PL
            continue
        r = load_run(p)
        if r is not None:
            runs.append(r)
    df = pd.concat(runs, ignore_index=True)
    df.to_csv(a.out, index=False)

    per_run = df.groupby('run').agg(n=('fail', 'size'), fer=('fail', 'mean'), lost=('received', lambda s: (1 - s).sum()),
                                    fec=('fec', 'first'), env=('env', 'first'))
    print(f'{len(runs)} lần chạy, {len(df)} khe khung, {df["received"].sum()} khung nhận được, '
          f'{(1 - df["received"]).sum()} khung mất')
    print(f'tỉ lệ khe lỗi chung: {df["fail"].mean():.3f}')
    print('theo môi trường:')
    print(df.groupby('env').agg(runs=('run', 'nunique'), slots=('fail', 'size'), fer=('fail', 'mean')).round(3))
    print('theo FEC:')
    print(df.groupby('fec').agg(runs=('run', 'nunique'), slots=('fail', 'size'), fer=('fail', 'mean')).round(3))
    mixed = per_run[(per_run.fer > 0.05) & (per_run.fer < 0.95)]
    print(f'lần chạy "lẫn lộn" (5% < FER < 95%): {len(mixed)} / {len(per_run)}')
    print(f'đã ghi {a.out}')


if __name__ == '__main__':
    main()

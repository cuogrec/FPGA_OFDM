"""fake_board.py: giả lập ZCU104 nói giao thức OF33 bản 1, để thử Ofdm33Monitor không cần bo.

Gửi đúng như bo thật sẽ gửi sau M4:
  - loại 1, baseband: 4096 mẫu int16 I/Q mỗi 512 ms
  - loại 3, trạng thái: 24 byte mỗi 360 ms (một khung)
  - loại 2, payload khung: chuỗi chữ, chỉ khi CRC đúng
  - loại 4, log chữ: thỉnh thoảng
Tín hiệu giả: dải ±2 kHz bật/tắt theo nhịp khung 360 ms (giống khung OFDM),
một tone nhiễu băng hẹp ở -3 kHz, cộng nhiễu trắng. CFO trôi chậm như Doppler.

Chạy:  python fake_board.py                  (nghe 127.0.0.1:5000)
       python fake_board.py --drop 0.02      (bỏ ngẫu nhiên 2 % số gói để thử phát hiện chỗ hở)
       python fake_board.py --host 0.0.0.0   (cho máy khác trong mạng kết nối vào)
Cần numpy.
"""
import argparse
import socket
import struct
import time

import numpy as np

HDR = struct.Struct('<4sBBHIIQ')
STATUS = struct.Struct('<IIIhBBHHI')
FS, N = 8000, 4096
FRAME_S = 0.36
FRAME_N = int(FRAME_S * FS)   # 2880 mẫu
BURST_N = 2400                # phần "có tín hiệu" của mỗi khung


def pkt(typ, seq, sc, payload):
    return HDR.pack(b'OF33', 1, typ, 0, seq, len(payload), sc) + payload


def make_baseband(rng, sc):
    n = np.arange(sc, sc + N)
    # dải ±2 kHz: tạo trong miền tần số rồi IFFT
    spec = np.zeros(N, complex)
    k = np.fft.fftfreq(N, 1 / FS)
    band = np.abs(k) <= 2000
    spec[band] = rng.standard_normal(band.sum()) + 1j * rng.standard_normal(band.sum())
    sig = np.fft.ifft(spec) * N / np.sqrt(band.sum()) * 2500 / np.sqrt(2)
    gate = (n % FRAME_N) < BURST_N
    x = sig * gate
    x += 400 * np.exp(2j * np.pi * -3000 * n / FS)                         # nhiễu băng hẹp
    x += 60 * (rng.standard_normal(N) + 1j * rng.standard_normal(N))         # nhiễu trắng
    iq = np.empty(2 * N, '<i2')
    iq[0::2] = np.clip(np.round(x.real), -32768, 32767)
    iq[1::2] = np.clip(np.round(x.imag), -32768, 32767)
    return iq.tobytes()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--host', default='127.0.0.1')
    ap.add_argument('--port', type=int, default=5000)
    ap.add_argument('--drop', type=float, default=0.0, help='xác suất bỏ một gói (thử chỗ hở seq)')
    ap.add_argument('--seed', type=int, default=1)
    args = ap.parse_args()

    rng = np.random.default_rng(args.seed)
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((args.host, args.port))
    srv.listen(1)
    print(f'Bo giả nghe ở {args.host}:{args.port}  (Ctrl+C để thoát)')

    seq = sc = frame = 0      # giống bo thật: bộ đếm không reset khi PC kết nối lại
    while True:
        conn, addr = srv.accept()
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        print('PC kết nối', addr)
        t0 = time.monotonic()
        t_bb, t_st = t0, t0 + 0.05
        try:
            def send(typ, sample_counter, payload):
                nonlocal seq
                if args.drop > 0 and rng.random() < args.drop:
                    print(f'  (cố ý bỏ gói seq={seq})')
                else:
                    conn.sendall(pkt(typ, seq, sample_counter, payload))
                seq += 1

            while True:
                now = time.monotonic()
                if now >= t_bb:
                    send(1, sc, make_baseband(rng, sc))
                    sc += N
                    t_bb += N / FS
                if now >= t_st:
                    cfo_hz = 1.5 * np.sin(2 * np.pi * frame / 120) + 0.2 * rng.standard_normal()
                    cfo_phase = int(round(cfo_hz / 62.5 * 8192))
                    ok = rng.random() > 0.08
                    fixed = int(rng.integers(0, 6) if ok else rng.integers(10, 40))
                    st = STATUS.pack(frame, 0, 0, cfo_phase, int(ok), 4, fixed, 0, 50000)
                    send(3, sc, st)
                    if ok:
                        send(2, sc, f'Frame {frame:04d}: Hello from fake ZCU104'.encode())
                    if frame % 50 == 0:
                        send(4, sc, f'fake board: {frame} khung, uptime {now - t0:.1f} s'.encode())
                    frame += 1
                    t_st += FRAME_S
                time.sleep(0.002)
        except (ConnectionResetError, ConnectionAbortedError, BrokenPipeError, OSError) as e:
            print('PC ngắt kết nối:', e)
        finally:
            conn.close()


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        pass

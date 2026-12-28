"""features.py: đặc trưng cho từng phần tử tài nguyên (RE = 1 sóng mang dữ liệu trong 1 ký hiệu).

Mỗi khung có 16 ký hiệu x 56 sóng mang = 896 RE, mỗi RE mang 2 bit (I, Q).
Mạng nơ-ron nhận đặc trưng của một RE và trả về xác suất 2 bit -> LLR -> Viterbi mềm.
Đặc trưng chỉ dùng những gì bộ thu thật có (Y sau FFT); không dùng thông tin "genie".
"""
import numpy as np

from common import ACT, DATA, DATA_F, front_end

NF = 14
NAMES = ['D_re', 'D_im', 'log_H2', 'log_C', 'sym', 'subc', 'log_evm',
         'dphi_sym', 'Dl_re', 'Dl_im', 'Dr_re', 'Dr_im', 'Dp_re', 'Dp_im']


def frame_features(Yact):
    """Yact: (17, 64) đầu ra FFT tại 64 sóng mang hoạt động. Trả về (896, NF)."""
    Y = np.zeros((17, 128), complex)
    Y[:, ACT] = Yact
    Z, Cp, H = front_end(Y)
    Cabs = np.maximum(np.abs(Cp), 1e-9)
    D = Z[:, DATA] * np.conj(Cp) / Cabs                     # (16, 56) = LLR cổ điển dạng phức
    s = np.mean(np.abs(D.real)) + np.mean(np.abs(D.imag)) + 1e-12
    Dn = D / (s / 2)                                        # chuẩn hóa: điểm QPSK lý tưởng ~ (+-1, +-1)
    H2 = np.abs(H[DATA]) ** 2
    H2n = H2 / (np.mean(H2) + 1e-12)
    Cn = Cabs / (np.mean(Cabs) + 1e-12)
    dec = np.sign(Dn.real) + 1j * np.sign(Dn.imag)
    evm = np.mean(np.abs(Dn - dec) ** 2) / 2.0              # độ phân tán quanh điểm QPSK (ước lượng nhiễu khung)
    ph = np.angle(Cp)
    dphi = np.angle(np.exp(1j * (ph - np.vstack([ph[:1], ph[:-1]]))))   # pha pilot trôi giữa 2 ký hiệu
    Dl = np.hstack([Dn[:, :1], Dn[:, :-1]])                 # sóng mang bên trái / phải, ký hiệu trước
    Dr = np.hstack([Dn[:, 1:], Dn[:, -1:]])
    Dp = np.vstack([Dn[:1], Dn[:-1]])
    sym = np.repeat(np.arange(16)[:, None], 56, 1) / 15.0
    subc = np.repeat((DATA_F / 32.0)[None, :], 16, 0)
    F = np.stack([Dn.real, Dn.imag,
                  np.log(H2n[None, :].repeat(16, 0) + 1e-6), np.log(Cn + 1e-6),
                  sym, subc, np.full((16, 56), np.log(evm + 1e-6)), dphi,
                  Dl.real, Dl.imag, Dr.real, Dr.imag, Dp.real, Dp.imag], -1)
    return F.reshape(-1, NF).astype(np.float32)


def dataset(npz, max_frames=None):
    with np.load(npz) as z:
        d = {k: z[k] for k in z.files}                      # đọc hết một lần (NpzFile giải nén lại mỗi lần truy cập)
    n = len(d['snr']) if max_frames is None else min(max_frames, len(d['snr']))
    X = np.concatenate([frame_features(d['Y'][i]) for i in range(n)])
    yb = d['bits'][:n].reshape(n, 896, 2).reshape(-1, 2)    # bit I, bit Q của từng RE
    return X, yb, d

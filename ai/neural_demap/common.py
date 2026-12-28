"""common.py: phần dùng chung cho thí nghiệm hướng 2 (bộ giải ánh xạ mềm bằng AI).

Dùng lại bộ mô phỏng sim/mc (rtl_model khớp từng bit với phần cứng), không sửa file nào ở đó.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'sim', 'mc'))
import mc_chain as C      # noqa: E402
import rtl_model as RM    # noqa: E402
import fec                # noqa: E402
import ofdm_ref as M      # noqa: E402

ACT = np.array([k % 128 for k in M.ACTIVE])
DATA = np.array([k % 128 for k in M.DATA])          # 56 sóng mang dữ liệu, thứ tự f tăng dần như bên phát
PIL = np.array([k % 128 for k in M.PILOTS])
LTF = np.asarray(M.LTF, float)
DATA_F = np.array(M.DATA)


def _pil_a(f):                                      # = ref_model._pil_a (ofdm_qpsk_demap)
    return (-28 if f < -20 else -20 if f < -12 else -12 if f < -4 else
            -4 if f < 4 else 4 if f < 12 else 12 if f < 20 else 20)


FA = np.array([_pil_a(f) for f in DATA_F])
WB = np.clip(DATA_F - FA, 0, 8).astype(float)
WA = 8.0 - WB
FA_BIN = FA % 128
FB_BIN = (FA + 8) % 128


def front_end(Y):
    """Y: (17, 128) đầu ra FFT của một khung (ký hiệu 0 = LTF, 1..16 = dữ liệu).
    Trả về các đại lượng như bộ thu FPGA tính, nhưng dạng số thực (không lượng tử):
      Z (16, 128) = Y * conj(H_LTF)          (cân bằng, giống ofdm_eq_ctrl + cmpy)
      Cp (16, 56) = nội suy tuyến tính Z tại pilot cho từng sóng mang dữ liệu (giống ofdm_qpsk_demap)
      H (128,)    = ước lượng kênh từ LTF"""
    H = np.zeros(128, complex)
    H[ACT] = Y[0, ACT] * LTF
    Z = Y[1:] * np.conj(H)[None, :]
    Cp = (Z[:, FA_BIN] * WA + Z[:, FB_BIN] * WB) / 8.0
    return Z, Cp, H


def llr_classic(Y):
    """LLR cổ điển = phiên bản mềm của bộ giải ánh xạ trên FPGA:
    D = Z * conj(C) / |C|; LLR(bit I) = Re D, LLR(bit Q) = Im D (dương = bit 0).
    Thang đo đúng tỉ lệ với LLR thật khi nhiễu trắng (trọng số |H|^2 như MRC); Viterbi mềm
    không cần hằng số tuyệt đối."""
    Z, Cp, _ = front_end(Y)
    D = Z[:, DATA] * np.conj(Cp) / np.maximum(np.abs(Cp), 1e-9)
    llr = np.stack([D.real, D.imag], -1).reshape(-1)
    return llr / (np.mean(np.abs(llr)) + 1e-12)       # chuẩn hóa theo khung


def viterbi_soft(llr):
    """Viterbi QUYẾT ĐỊNH MỀM cho cùng mã (K=7, 133/171, xen kẽ 16x112, PN9) như fec.viterbi.
    llr: (B, 1792) theo thứ tự bit kênh đã phát (dương = bit 0). Trả về (info (B,111), crc_ok (B,))."""
    L = np.atleast_2d(np.asarray(llr, float)) * (1 - 2 * fec.WHITEN.astype(float))   # bỏ PN9
    c = L[:, fec.INTERLEAVE]                                                         # giải xen kẽ
    la, lb = c[:, 0::2], c[:, 1::2]
    B = L.shape[0]
    s0 = 1 - 2 * fec.O0.astype(float); s1 = 1 - 2 * fec.O1.astype(float)            # bit 0 -> +1
    o00, o01 = s0[fec._R0], s1[fec._R0]
    o10, o11 = s0[fec._R1], s1[fec._R1]
    pm = np.full((B, 64), 1e9); pm[:, 0] = 0.0
    surv = np.zeros((fec.N_STEPS, B, 64), np.bool_)
    for t in range(fec.N_STEPS):
        a = la[:, t:t + 1]; b = lb[:, t:t + 1]
        m0 = pm[:, fec._S0] - (o00 * a + o01 * b)       # metric nhỏ = khớp tốt
        m1 = pm[:, fec._S1] - (o10 * a + o11 * b)
        pick = m1 < m0
        pm = np.where(pick, m1, m0)
        surv[t] = pick
    u = np.zeros((B, fec.N_STEPS), np.uint8)
    st = np.zeros(B, np.int64); ar = np.arange(B)
    for t in range(fec.N_STEPS - 1, -1, -1):
        u[:, t] = st >> 5
        st = ((st & 31) << 1) | surv[t, ar, st].astype(np.int64)
    info = np.stack([fec.bits_to_bytes(u[i, :888]) for i in range(B)])
    ok = np.array([fec.crc16(info[i, :109]) == (int(info[i, 109]) << 8 | int(info[i, 110])) for i in range(B)])
    return info, ok

"""FEC of the 33 kHz OFDM link -- bit-exact copy of matlab/ofdm_fec_frame.m,
matlab/ofdm_fec_unframe.m and fec_decode()/frame_decode() in sw/ofdm33_app.c.

  info  : 111 bytes = 109 payload bytes + CRC-16/CCITT-FALSE (big-endian) of bytes 0..108
  bits  : 888 info bits LSB first + 2 pad + 6 tail zeros = 896
  code  : K = 7, rate 1/2, reg = (b << 6) | state, out = parity(reg & 0o133), parity(reg & 0o171),
          state = reg >> 1
  interl: coded bit k -> transmitted position (k % 112) * 16 + k // 112  (1792 bits = 224 bytes)
  whiten: XOR with PN9 (x^9 + x^5 + 1, seed 0x155, LSB first) -- done on the 1792 channel bits
  Viterbi: hard decision, start state 0, survivor choice "m1 < m0" (ties -> m0), traceback
          from state 0 at t = 896; final metric pm[0] = channel bits corrected.
"""
import numpy as np

N_INFO_BYTES = 111
N_STEPS = 896
N_CODED = 1792


def pn9(n, seed):
    s, out = seed, np.zeros(n, np.uint8)
    for k in range(n):
        fb = ((s >> 8) ^ (s >> 4)) & 1
        out[k] = s & 1
        s = ((s << 1) | fb) & 0x1FF
    return out


WHITEN = pn9(N_CODED, 0x155)


def crc16(b):
    c = 0xFFFF
    for x in b:
        c ^= int(x) << 8
        for _ in range(8):
            c = ((c << 1) ^ 0x1021) & 0xFFFF if c & 0x8000 else (c << 1) & 0xFFFF
    return c


def make_info(payload109):
    p = [int(x) for x in payload109]
    c = crc16(p)
    return np.array(p + [c >> 8, c & 0xFF], np.uint8)


def _par7(v):
    v &= 0x7F; v ^= v >> 4; v ^= v >> 2; v ^= v >> 1
    return v & 1


O0 = np.array([_par7(r & 0x5B) for r in range(128)], np.uint8)     # 0o133
O1 = np.array([_par7(r & 0x79) for r in range(128)], np.uint8)     # 0o171
_K = np.arange(N_CODED)
INTERLEAVE = (_K % 112) * 16 + _K // 112                            # coded bit k -> position


def bytes_to_bits(b):
    b = np.asarray(b, np.uint8)
    return ((b[:, None] >> np.arange(8)) & 1).astype(np.uint8).reshape(-1)


def bits_to_bytes(bits):
    bits = np.asarray(bits, np.uint8).reshape(-1, 8)
    return (bits << np.arange(8)).sum(1).astype(np.uint8)


def encode(info):
    """111 info bytes -> 1792 channel bits (interleaved, NOT whitened)"""
    u = np.concatenate([bytes_to_bits(info), np.zeros(8, np.uint8)])
    c = np.zeros(N_CODED, np.uint8); st = 0
    for t in range(N_STEPS):
        reg = (int(u[t]) << 6) | st
        c[2 * t] = O0[reg]; c[2 * t + 1] = O1[reg]
        st = reg >> 1
    x = np.zeros(N_CODED, np.uint8)
    x[INTERLEAVE] = c
    return x


def tx_bits(info):
    """channel bits sent on the 56 x 16 data subcarriers (whitened), as ofdm_payload_to_bits"""
    return encode(info) ^ WHITEN


# Viterbi tables (identical to fec_decode)
_NS = np.arange(64)
_BIN = _NS >> 5
_S0 = (_NS & 31) << 1
_S1 = _S0 | 1
_R0 = (_BIN << 6) | _S0
_R1 = (_BIN << 6) | _S1


def viterbi(rx_bits_whitened):
    """rx_bits_whitened: (B, 1792) received channel bits (as demapped by the FPGA).
    Returns (info bytes (B,111), crc_ok (B,), nraw (B,))  -- batch over frames."""
    x = np.atleast_2d(np.asarray(rx_bits_whitened, np.uint8)) ^ WHITEN
    B = x.shape[0]
    c = x[:, INTERLEAVE]                                   # de-interleave: c[k] = x[pos(k)]
    a_all = c[:, 0::2].astype(np.int32); b_all = c[:, 1::2].astype(np.int32)
    pm = np.full((B, 64), 100000, np.int64); pm[:, 0] = 0
    o00, o01 = O0[_R0].astype(np.int32), O1[_R0].astype(np.int32)
    o10, o11 = O0[_R1].astype(np.int32), O1[_R1].astype(np.int32)
    surv = np.zeros((N_STEPS, B, 64), np.bool_)
    for t in range(N_STEPS):
        a = a_all[:, t:t + 1]; b = b_all[:, t:t + 1]
        m0 = pm[:, _S0] + (o00 ^ a) + (o01 ^ b)
        m1 = pm[:, _S1] + (o10 ^ a) + (o11 ^ b)
        pick = m1 < m0
        pm = np.where(pick, m1, m0)
        surv[t] = pick
    nraw = pm[:, 0].copy()
    u = np.zeros((B, N_STEPS), np.uint8)
    st = np.zeros(B, np.int64); ar = np.arange(B)
    for t in range(N_STEPS - 1, -1, -1):
        u[:, t] = st >> 5
        st = ((st & 31) << 1) | surv[t, ar, st].astype(np.int64)
    info = np.stack([bits_to_bytes(u[i, :888]) for i in range(B)])
    ok = np.array([crc16(info[i, :109]) == (int(info[i, 109]) << 8 | int(info[i, 110])) for i in range(B)])
    return info, ok, nraw

// Dsp.cs: FFT và bộ tính phổ cho baseband phức 8 kHz.

using System;

namespace Ofdm33Monitor
{
    public static class Fft
    {
        /// <summary>FFT cơ số 2, tại chỗ. n phải là lũy thừa của 2.</summary>
        public static void Transform(double[] re, double[] im)
        {
            int n = re.Length;
            for (int i = 1, j = 0; i < n; i++)          // đảo bit
            {
                int bit = n >> 1;
                for (; (j & bit) != 0; bit >>= 1) j ^= bit;
                j ^= bit;
                if (i < j)
                {
                    double t = re[i]; re[i] = re[j]; re[j] = t;
                    t = im[i]; im[i] = im[j]; im[j] = t;
                }
            }
            for (int len = 2; len <= n; len <<= 1)        // các tầng bướm
            {
                double ang = -2 * Math.PI / len;
                double wr = Math.Cos(ang), wi = Math.Sin(ang);
                for (int i = 0; i < n; i += len)
                {
                    double cr = 1, ci = 0;
                    int half = len >> 1;
                    for (int k = 0; k < half; k++)
                    {
                        int a = i + k, b = a + half;
                        double xr = re[b] * cr - im[b] * ci;
                        double xi = re[b] * ci + im[b] * cr;
                        re[b] = re[a] - xr; im[b] = im[a] - xi;
                        re[a] += xr; im[a] += xi;
                        double nr = cr * wr - ci * wi;
                        ci = cr * wi + ci * wr;
                        cr = nr;
                    }
                }
            }
        }
    }

    /// <summary>
    /// Chia baseband thành đoạn N điểm, cửa sổ Hann, tính phổ công suất theo dBFS
    /// (tone phức biên độ toàn thang 32767 cho 0 dB). Kết quả đã fftshift:
    /// chỉ số 0 ứng với -fs/2, chỉ số N/2 ứng với 0 Hz.
    /// </summary>
    public sealed class SpectrumProcessor
    {
        public readonly int N;
        public readonly double[] AvgDb;          // phổ trung bình (làm mượt theo hàm mũ) để vẽ
        public readonly double[] FreqHz;
        public double Alpha = 0.25;              // hệ số làm mượt cho mỗi đoạn mới
        public event Action<double[]> RowReady;  // mỗi đoạn N điểm: 1 hàng cho waterfall

        private readonly double[] _win, _re, _im, _avgLin, _rowDb;
        private readonly double _norm;
        private readonly short[] _pendI, _pendQ;
        private int _pend;
        private bool _haveAvg;

        public SpectrumProcessor(int n)
        {
            N = n;
            _win = new double[n];
            double sum = 0;
            for (int i = 0; i < n; i++) { _win[i] = 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / n); sum += _win[i]; }
            _norm = 1.0 / (sum * 32768.0);
            _re = new double[n]; _im = new double[n];
            _avgLin = new double[n]; AvgDb = new double[n]; _rowDb = new double[n];
            _pendI = new short[n]; _pendQ = new short[n];
            FreqHz = new double[n];
            for (int k = 0; k < n; k++) FreqHz[k] = (k - n / 2) * Proto.SampleRate / n;
            for (int k = 0; k < n; k++) AvgDb[k] = -200;
        }

        public void Reset() { _pend = 0; _haveAvg = false; }

        /// <summary>Đưa payload gói baseband (int16 I, int16 Q xen kẽ) vào.</summary>
        public void Push(byte[] iq)
        {
            int ns = iq.Length / 4;
            for (int s = 0; s < ns; s++)
            {
                _pendI[_pend] = BitConverter.ToInt16(iq, 4 * s);
                _pendQ[_pend] = BitConverter.ToInt16(iq, 4 * s + 2);
                if (++_pend == N) { ProcessSegment(); _pend = 0; }
            }
        }

        private void ProcessSegment()
        {
            for (int i = 0; i < N; i++) { _re[i] = _pendI[i] * _win[i]; _im[i] = _pendQ[i] * _win[i]; }
            Fft.Transform(_re, _im);
            int h = N / 2;
            for (int k = 0; k < N; k++)
            {
                int src = (k + h) % N;               // fftshift
                double r = _re[src] * _norm, i = _im[src] * _norm;
                double p = r * r + i * i;
                _avgLin[k] = _haveAvg ? (1 - Alpha) * _avgLin[k] + Alpha * p : p;
                _rowDb[k] = 10 * Math.Log10(p + 1e-20);
                AvgDb[k] = 10 * Math.Log10(_avgLin[k] + 1e-20);
            }
            _haveAvg = true;
            Action<double[]> ev = RowReady;
            if (ev != null) ev(_rowDb);
        }
    }
}

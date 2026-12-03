// Plots.cs: hai control vẽ đơn giản bằng GDI+ (không cần thư viện ngoài).
//   PlotPanel      : đồ thị đường x-y nhiều chuỗi, có lưới, nhãn trục, tô màu từng điểm.
//   WaterfallPanel : thác phổ, mỗi hàng là một phổ, hàng mới nhất ở trên cùng.
//
// Cả hai chỉ được cập nhật từ luồng giao diện. Muốn vẽ lại: sửa dữ liệu rồi gọi Invalidate().
// Sau này nếu cần zoom/kéo thì có thể thay bằng ScottPlot (gói NuGet ScottPlot.WinForms).

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Ofdm33Monitor
{
    public sealed class Series
    {
        public string Name;
        public Color Color = Color.SteelBlue;
        public float Width = 1.2f;
        public double[] Y;
        public double[] X;          // null: x = X0 + i * Dx
        public double X0 = 0, Dx = 1;
        public int Count = -1;      // -1: dùng Y.Length
        public bool Line = true;
        public bool Markers;
        public Color[] PointColors; // màu riêng từng điểm (cho Markers), có thể null

        public int N { get { return Y == null ? 0 : (Count < 0 ? Y.Length : Math.Min(Count, Y.Length)); } }
        public double XAt(int i) { return X != null ? X[i] : X0 + i * Dx; }
    }

    internal static class PlotUtil
    {
        public static readonly Color Grid = Color.FromArgb(232, 232, 232);
        public static readonly Color Axis = Color.FromArgb(150, 150, 150);
        public static readonly Color Text = Color.FromArgb(70, 70, 70);

        /// <summary>Bước lưới "đẹp" (1, 2, 5 × 10^k) cho khoảng range với khoảng maxTicks vạch.</summary>
        public static double NiceStep(double range, int maxTicks)
        {
            if (range <= 0 || double.IsNaN(range) || double.IsInfinity(range)) return 1;
            double raw = range / Math.Max(1, maxTicks);
            double mag = Math.Pow(10, Math.Floor(Math.Log10(raw)));
            double f = raw / mag;
            double nice = f <= 1 ? 1 : f <= 2 ? 2 : f <= 5 ? 5 : 10;
            return nice * mag;
        }

        public static string Fmt(double v, double step)
        {
            if (Math.Abs(v) < step * 1e-6) v = 0;
            int dec = step >= 1 ? 0 : (int)Math.Ceiling(-Math.Log10(step) - 1e-9);
            return v.ToString("F" + Math.Min(dec, 6), System.Globalization.CultureInfo.InvariantCulture);
        }

        public static float Clamp(double v) { return (float)Math.Max(-1e5, Math.Min(1e5, v)); }
    }

    public class PlotPanel : Control
    {
        public string Title = "";
        public string XLabel = "";
        public string YLabel = "";
        public double XMin = 0, XMax = 1, YMin = -1, YMax = 1;
        public bool AutoX, AutoY;
        public double AutoYMinSpan = 1e-9;
        public string Overlay;                       // chữ hiện giữa đồ thị (vd. "chưa có dữ liệu")
        public readonly List<Series> Series = new List<Series>();

        private PointF[] _pts = new PointF[0];

        public PlotPanel()
        {
            SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Color.White;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.Clear(BackColor);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Font f = Font;
            int fh = f.Height;

            Rectangle pr = new Rectangle(fh * 4 + 4, fh + 8, 0, 0);
            pr.Width = Math.Max(10, Width - pr.Left - 10);
            pr.Height = Math.Max(10, Height - pr.Top - fh * 2 - 8);

            double x0 = XMin, x1 = XMax, y0 = YMin, y1 = YMax;
            ComputeAuto(ref x0, ref x1, ref y0, ref y1);

            using (Brush tb = new SolidBrush(PlotUtil.Text))
            using (Pen gp = new Pen(PlotUtil.Grid))
            using (Pen ap = new Pen(PlotUtil.Axis))
            {
                using (Font bf = new Font(f, FontStyle.Bold)) g.DrawString(Title, bf, tb, pr.Left, 2);

                // Lưới và nhãn trục Y
                double ys = PlotUtil.NiceStep(y1 - y0, Math.Max(2, pr.Height / (fh * 2)));
                for (double v = Math.Ceiling(y0 / ys) * ys; v <= y1 + ys * 1e-9; v += ys)
                {
                    float py = (float)(pr.Bottom - (v - y0) / (y1 - y0) * pr.Height);
                    g.DrawLine(gp, pr.Left, py, pr.Right, py);
                    string s = PlotUtil.Fmt(v, ys);
                    SizeF sz = g.MeasureString(s, f);
                    g.DrawString(s, f, tb, pr.Left - sz.Width - 2, py - sz.Height / 2);
                }
                // Lưới và nhãn trục X
                double xs = PlotUtil.NiceStep(x1 - x0, Math.Max(2, pr.Width / (fh * 5)));
                for (double v = Math.Ceiling(x0 / xs) * xs; v <= x1 + xs * 1e-9; v += xs)
                {
                    float px = (float)(pr.Left + (v - x0) / (x1 - x0) * pr.Width);
                    g.DrawLine(gp, px, pr.Top, px, pr.Bottom);
                    string s = PlotUtil.Fmt(v, xs);
                    SizeF sz = g.MeasureString(s, f);
                    g.DrawString(s, f, tb, px - sz.Width / 2, pr.Bottom + 2);
                }
                g.DrawRectangle(ap, pr);

                if (XLabel.Length > 0)
                {
                    SizeF sz = g.MeasureString(XLabel, f);
                    g.DrawString(XLabel, f, tb, pr.Right - sz.Width, pr.Bottom + fh + 2);
                }
                if (YLabel.Length > 0)              // đơn vị trục y viết sau tiêu đề
                {
                    float tw;
                    using (Font bf = new Font(f, FontStyle.Bold)) tw = g.MeasureString(Title, bf).Width;
                    g.DrawString("(trục y: " + YLabel + ")", f, Brushes.Gray, pr.Left + tw + 4, 2);
                }

                // Dữ liệu
                g.SetClip(pr);
                foreach (Series s in Series) DrawSeries(g, s, pr, x0, x1, y0, y1);
                g.ResetClip();

                // Chú thích
                float lx = pr.Right - 6;
                for (int i = Series.Count - 1; i >= 0; i--)
                {
                    Series s = Series[i];
                    if (string.IsNullOrEmpty(s.Name)) continue;
                    SizeF sz = g.MeasureString(s.Name, f);
                    lx -= sz.Width;
                    g.DrawString(s.Name, f, tb, lx, pr.Top + 3);
                    using (Brush b = new SolidBrush(s.Color)) g.FillRectangle(b, lx - 12, pr.Top + 3 + sz.Height / 2 - 2, 10, 4);
                    lx -= 22;
                }

                if (!string.IsNullOrEmpty(Overlay))
                {
                    SizeF sz = g.MeasureString(Overlay, f);
                    g.DrawString(Overlay, f, Brushes.Gray, pr.Left + (pr.Width - sz.Width) / 2, pr.Top + (pr.Height - sz.Height) / 2);
                }
            }
        }

        private void ComputeAuto(ref double x0, ref double x1, ref double y0, ref double y1)
        {
            if (AutoX || AutoY)
            {
                double ax0 = double.MaxValue, ax1 = double.MinValue, ay0 = double.MaxValue, ay1 = double.MinValue;
                foreach (Series s in Series)
                    for (int i = 0; i < s.N; i++)
                    {
                        double x = s.XAt(i), y = s.Y[i];
                        if (double.IsNaN(y)) continue;
                        if (x < ax0) ax0 = x; if (x > ax1) ax1 = x;
                        if (y < ay0) ay0 = y; if (y > ay1) ay1 = y;
                    }
                if (AutoX && ax1 > ax0) { x0 = ax0; x1 = ax1; }
                if (AutoY && ay1 >= ay0)
                {
                    double span = Math.Max(ay1 - ay0, AutoYMinSpan);
                    double mid = (ay0 + ay1) / 2;
                    y0 = mid - span * 0.55; y1 = mid + span * 0.55;
                }
            }
            if (!(x1 > x0)) x1 = x0 + 1;
            if (!(y1 > y0)) y1 = y0 + 1;
        }

        private void DrawSeries(Graphics g, Series s, Rectangle pr, double x0, double x1, double y0, double y1)
        {
            int n = s.N;
            if (n == 0) return;
            if (_pts.Length < n) _pts = new PointF[n];
            double sx = pr.Width / (x1 - x0), sy = pr.Height / (y1 - y0);

            if (s.Line && n >= 2)
            {
                using (Pen p = new Pen(s.Color, s.Width))
                {
                    int m = 0;
                    for (int i = 0; i < n; i++)
                    {
                        double y = s.Y[i];
                        if (double.IsNaN(y))                  // NaN = ngắt đường
                        {
                            if (m >= 2) DrawPts(g, p, m);
                            m = 0;
                            continue;
                        }
                        _pts[m++] = new PointF(PlotUtil.Clamp(pr.Left + (s.XAt(i) - x0) * sx),
                                               PlotUtil.Clamp(pr.Bottom - (y - y0) * sy));
                    }
                    if (m >= 2) DrawPts(g, p, m);
                }
            }
            if (s.Markers)
            {
                for (int i = 0; i < n; i++)
                {
                    double y = s.Y[i];
                    if (double.IsNaN(y)) continue;
                    float px = PlotUtil.Clamp(pr.Left + (s.XAt(i) - x0) * sx);
                    float py = PlotUtil.Clamp(pr.Bottom - (y - y0) * sy);
                    Color c = s.PointColors != null && i < s.PointColors.Length ? s.PointColors[i] : s.Color;
                    using (Brush b = new SolidBrush(c)) g.FillEllipse(b, px - 3, py - 3, 6, 6);
                }
            }
        }

        private void DrawPts(Graphics g, Pen p, int m)
        {
            PointF[] seg = new PointF[m];
            Array.Copy(_pts, seg, m);
            g.DrawLines(p, seg);
        }
    }

    public sealed class WaterfallPanel : Control
    {
        public string Title = "";
        public double XMin = -4, XMax = 4;           // nhãn trục tần số (kHz)
        public double SecondsPerRow = 0.128;
        public double DbMin = -100, DbMax = 0;

        private readonly int _w, _h;
        private readonly int[] _pix;                 // _h hàng × _w cột, vòng tròn
        private int _head, _filled;
        private Bitmap _bmp;
        private static readonly int[] Lut = BuildLut();

        public WaterfallPanel(int bins, int rows)
        {
            _w = bins; _h = rows;
            _pix = new int[bins * rows];
            for (int i = 0; i < _pix.Length; i++) _pix[i] = Lut[0];
            SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Color.White;
        }

        public void Clear()
        {
            for (int i = 0; i < _pix.Length; i++) _pix[i] = Lut[0];
            _filled = 0;
        }

        public void AddRow(double[] db)
        {
            int off = _head * _w;
            double scale = 255.0 / Math.Max(1e-6, DbMax - DbMin);
            int n = Math.Min(_w, db.Length);
            for (int k = 0; k < n; k++)
            {
                int idx = (int)((db[k] - DbMin) * scale);
                if (idx < 0) idx = 0; else if (idx > 255) idx = 255;
                _pix[off + k] = Lut[idx];
            }
            _head = (_head + 1) % _h;
            if (_filled < _h) _filled++;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.Clear(BackColor);
            Font f = Font;
            int fh = f.Height;
            Rectangle pr = new Rectangle(fh * 4 + 4, fh + 8, 0, 0);
            pr.Width = Math.Max(10, Width - pr.Left - 20 - fh * 3);   // chừa chỗ cho thanh màu + nhãn dB
            pr.Height = Math.Max(10, Height - pr.Top - fh * 2 - 8);

            if (_bmp == null) _bmp = new Bitmap(_w, _h, PixelFormat.Format32bppRgb);
            BitmapData bd = _bmp.LockBits(new Rectangle(0, 0, _w, _h), ImageLockMode.WriteOnly, PixelFormat.Format32bppRgb);
            try
            {
                for (int r = 0; r < _h; r++)
                {
                    int src = ((_head - 1 - r) % _h + _h) % _h;     // hàng mới nhất lên trên
                    Marshal.Copy(_pix, src * _w, new IntPtr(bd.Scan0.ToInt64() + (long)r * bd.Stride), _w);
                }
            }
            finally { _bmp.UnlockBits(bd); }

            g.InterpolationMode = InterpolationMode.HighQualityBilinear;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            using (ImageAttributes ia = new ImageAttributes())
            {
                ia.SetWrapMode(WrapMode.TileFlipXY);
                g.DrawImage(_bmp, pr, 0, 0, _w, _h, GraphicsUnit.Pixel, ia);
            }
            g.PixelOffsetMode = PixelOffsetMode.Default;

            using (Brush tb = new SolidBrush(PlotUtil.Text))
            using (Pen ap = new Pen(PlotUtil.Axis))
            {
                using (Font bf = new Font(f, FontStyle.Bold)) g.DrawString(Title, bf, tb, pr.Left, 2);
                g.DrawRectangle(ap, pr);

                double xs = PlotUtil.NiceStep(XMax - XMin, Math.Max(2, pr.Width / (fh * 5)));
                for (double v = Math.Ceiling(XMin / xs) * xs; v <= XMax + 1e-9; v += xs)
                {
                    float px = (float)(pr.Left + (v - XMin) / (XMax - XMin) * pr.Width);
                    g.DrawLine(ap, px, pr.Bottom, px, pr.Bottom + 3);
                    string s = PlotUtil.Fmt(v, xs);
                    SizeF sz = g.MeasureString(s, f);
                    g.DrawString(s, f, tb, px - sz.Width / 2, pr.Bottom + 2);
                }
                g.DrawString("kHz", f, tb, pr.Right - g.MeasureString("kHz", f).Width, pr.Bottom + fh + 2);

                // Trục thời gian: 0 s ở trên, càng xuống càng cũ
                double total = _h * SecondsPerRow;
                double ts = PlotUtil.NiceStep(total, Math.Max(2, pr.Height / (fh * 2)));
                for (double v = 0; v <= total + 1e-9; v += ts)
                {
                    float py = (float)(pr.Top + v / total * pr.Height);
                    string s = "-" + PlotUtil.Fmt(v, ts);
                    SizeF sz = g.MeasureString(s, f);
                    g.DrawLine(ap, pr.Left - 3, py, pr.Left, py);
                    g.DrawString(s, f, tb, pr.Left - sz.Width - 3, py - sz.Height / 2);
                }
                
                // Thanh màu
                Rectangle cb = new Rectangle(pr.Right + 4, pr.Top, 10, pr.Height);
                for (int y = 0; y < cb.Height; y++)
                {
                    int idx = 255 - y * 255 / Math.Max(1, cb.Height - 1);
                    using (Pen p = new Pen(Color.FromArgb(Lut[idx]))) g.DrawLine(p, cb.Left, cb.Top + y, cb.Right, cb.Top + y);
                }
                g.DrawRectangle(ap, cb);
                string top = DbMax.ToString("0"), bot = DbMin.ToString("0");
                g.DrawString(top, f, tb, cb.Right + 2, cb.Top - 2);
                g.DrawString(bot, f, tb, cb.Right + 2, cb.Bottom - fh + 2);
                g.DrawString("dB", f, tb, cb.Right + 2, cb.Top + cb.Height / 2 - fh / 2);
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && _bmp != null) { _bmp.Dispose(); _bmp = null; }
            base.Dispose(disposing);
        }

        /// <summary>Bảng màu kiểu viridis: tím đậm (yếu) → xanh → vàng (mạnh).</summary>
        private static int[] BuildLut()
        {
            int[][] a = {
                new[] { 0x44, 0x01, 0x54 }, new[] { 0x3b, 0x52, 0x8b }, new[] { 0x21, 0x91, 0x8c },
                new[] { 0x5e, 0xc9, 0x62 }, new[] { 0xfd, 0xe7, 0x25 } };
            int[] lut = new int[256];
            for (int i = 0; i < 256; i++)
            {
                double t = i / 255.0 * (a.Length - 1);
                int k = Math.Min((int)t, a.Length - 2);
                double u = t - k;
                int r = (int)(a[k][0] + (a[k + 1][0] - a[k][0]) * u);
                int gg = (int)(a[k][1] + (a[k + 1][1] - a[k][1]) * u);
                int b = (int)(a[k][2] + (a[k + 1][2] - a[k][2]) * u);
                lut[i] = Color.FromArgb(255, r, gg, b).ToArgb();
            }
            return lut;
        }
    }
}

// MainForm.cs: cửa sổ chính.
//
// Mô hình luồng:
//   Receiver (luồng nền)  --gói-->  ConcurrentQueue  --bộ hẹn giờ 50 ms-->  MainForm (luồng giao diện)
// Mọi cập nhật đồ thị và nhãn chỉ diễn ra trong OnTick(). Không vẽ theo từng gói.

using System;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Text;
using System.Windows.Forms;

namespace Ofdm33Monitor
{
    public sealed class AppOptions
    {
        public string Host = "192.168.1.10";
        public int Port = 5000;
        public bool AutoConnect;
        public string RecordName;        // khác null: bắt đầu ghi ngay sau khi kết nối
        public string BaseDir;
        public double QuitAfterSec;      // > 0: tự dừng ghi và thoát (dùng để chạy thử tự động)
    }

    public sealed class MainForm : Form
    {
        private const int WaveLen = 4000;     // 0,5 s baseband
        private const int FftN = 1024;
        private const int WaterRows = 240;    // 240 × 128 ms ≈ 31 s
        private const int CfoLen = 300;       // 300 khung ≈ 108 s

        private readonly AppOptions _opt;
        private readonly Receiver _rx = new Receiver();
        private Recorder _rec;
        private readonly string _baseDir;

        // Điều khiển
        private TextBox _txtHost, _txtSession, _txtNotes, _txtLog;
        private NumericUpDown _numPort, _numDbMin, _numDbMax;
        private Button _btnConnect, _btnRecord, _btnFolder, _btnReset;
        private CheckBox _chkAuto;
        private ComboBox _cmbWave;
        private Label _lblStats;
        private PlotPanel _plotWave, _plotSpec, _plotCfo;
        private WaterfallPanel _water;
        private readonly Timer _timer = new Timer();

        // Dữ liệu hiển thị (kích thước cố định, không phình bộ nhớ)
        private readonly double[] _waveI = new double[WaveLen], _waveQ = new double[WaveLen], _waveA = new double[WaveLen];
        private readonly SpectrumProcessor _spec = new SpectrumProcessor(FftN);
        private readonly double[] _freqKHz = new double[FftN];
        private readonly double[] _cfoX = new double[CfoLen], _cfoY = new double[CfoLen];
        private readonly Color[] _cfoC = new Color[CfoLen];
        private int _cfoN;
        private Series _sWaveI, _sWaveQ, _sWaveA;

        // Trạng thái hiển thị
        private bool _userWantsLink;
        private readonly Stopwatch _sinceAttempt = Stopwatch.StartNew();
        private long _frames, _framesOk, _lastBytes;
        private double _rateKBs;
        private readonly Stopwatch _rateTimer = Stopwatch.StartNew();
        private bool _haveStatus;
        private FrameStatus _last;
        private bool _haveBb;
        // i2s_dropped / net_dropped trên bo là bộ đếm tích lũy từ lúc bo khởi động:
        // hiển thị phần tăng thêm kể từ lúc kết nối (hoặc bấm Xóa bộ đếm).
        private bool _haveBase;
        private uint _i2sBase, _netBase;
        private LinkState _prevState = LinkState.Idle;
        private readonly Stopwatch _quitTimer = new Stopwatch();
        private bool _dirtyWave, _dirtySpec, _dirtyCfo;

        public MainForm(AppOptions opt)
        {
            _opt = opt;
            _baseDir = opt.BaseDir ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "ofdm33_sessions");

            AutoScaleDimensions = new SizeF(96F, 96F);
            AutoScaleMode = AutoScaleMode.Dpi;
            Text = "Ofdm33Monitor: thu dữ liệu ZCU104 qua Ethernet";
            Font = new Font("Segoe UI", 9F);
            Size = new Size(1400, 900);
            MinimumSize = new Size(1000, 650);
            StartPosition = FormStartPosition.CenterScreen;

            for (int k = 0; k < FftN; k++) _freqKHz[k] = _spec.FreqHz[k] / 1000.0;
            for (int i = 0; i < WaveLen; i++) { _waveI[i] = double.NaN; _waveQ[i] = double.NaN; _waveA[i] = double.NaN; }

            BuildUi();
            _spec.RowReady += row => _water.AddRow(row);

            _timer.Interval = 50;
            _timer.Tick += (s, e) => OnTick();
            _timer.Start();

            if (opt.AutoConnect) Connect();
            if (opt.QuitAfterSec > 0) _quitTimer.Start();
        }

        // ================================================================= giao diện

        private void BuildUi()
        {
            SuspendLayout();

            // --- hàng điều khiển 1: kết nối + ghi
            FlowLayoutPanel bar = new FlowLayoutPanel();
            bar.Dock = DockStyle.Top;
            bar.AutoSize = true;
            bar.Padding = new Padding(6, 6, 6, 2);
            bar.WrapContents = true;

            _txtHost = new TextBox { Text = _opt.Host, Width = 110 };
            _numPort = new NumericUpDown { Minimum = 1, Maximum = 65535, Value = _opt.Port, Width = 65 };
            _btnConnect = new Button { Text = "Kết nối", Width = 95, Height = 26 };
            _btnConnect.Click += (s, e) => { if (_userWantsLink) Disconnect(); else Connect(); };
            _chkAuto = new CheckBox { Text = "Tự kết nối lại", Checked = true, AutoSize = true, Margin = new Padding(6, 6, 12, 0) };

            _txtSession = new TextBox { Width = 140, Text = _opt.RecordName ?? "" };
            _txtNotes = new TextBox { Width = 240 };
            _btnRecord = new Button { Text = "● Ghi", Width = 95, Height = 26 };
            _btnRecord.Click += (s, e) => { if (_rec == null) StartRecording(); else StopRecording(); };
            _btnFolder = new Button { Text = "Mở thư mục", Width = 95, Height = 26 };
            _btnFolder.Click += (s, e) => OpenFolder(_rec != null ? _rec.Folder : _baseDir);

            bar.Controls.Add(L("Bo:")); bar.Controls.Add(_txtHost);
            bar.Controls.Add(L("Cổng:")); bar.Controls.Add(_numPort);
            bar.Controls.Add(_btnConnect); bar.Controls.Add(_chkAuto);
            bar.Controls.Add(L("Tên phiên:")); bar.Controls.Add(_txtSession);
            bar.Controls.Add(L("Ghi chú:")); bar.Controls.Add(_txtNotes);
            bar.Controls.Add(_btnRecord); bar.Controls.Add(_btnFolder);

            // --- hàng điều khiển 2: hiển thị
            FlowLayoutPanel bar2 = new FlowLayoutPanel();
            bar2.Dock = DockStyle.Top;
            bar2.AutoSize = true;
            bar2.Padding = new Padding(6, 0, 6, 4);

            _cmbWave = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 90 };
            _cmbWave.Items.AddRange(new object[] { "I và Q", "Biên độ" });
            _cmbWave.SelectedIndex = 0;
            _cmbWave.SelectedIndexChanged += (s, e) => { ApplyWaveMode(); _plotWave.Invalidate(); };
            _numDbMin = new NumericUpDown { Minimum = -200, Maximum = 50, Value = -100, Width = 60 };
            _numDbMax = new NumericUpDown { Minimum = -190, Maximum = 60, Value = 0, Width = 60 };
            _numDbMin.ValueChanged += (s, e) => ApplyDbRange();
            _numDbMax.ValueChanged += (s, e) => ApplyDbRange();
            _btnReset = new Button { Text = "Xóa bộ đếm", Width = 95, Height = 26 };
            _btnReset.Click += (s, e) => ResetCounters();

            bar2.Controls.Add(L("Dạng sóng:")); bar2.Controls.Add(_cmbWave);
            bar2.Controls.Add(L("Thang phổ (dBFS) từ")); bar2.Controls.Add(_numDbMin);
            bar2.Controls.Add(L("đến")); bar2.Controls.Add(_numDbMax);
            bar2.Controls.Add(_btnReset);

            // --- 4 đồ thị
            _plotWave = new PlotPanel { Dock = DockStyle.Fill, Title = "Baseband 0,5 s gần nhất", XLabel = "s", YLabel = "LSB" };
            _plotWave.XMin = -WaveLen / Proto.SampleRate; _plotWave.XMax = 0;
            _plotWave.AutoY = true; _plotWave.AutoYMinSpan = 200;
            _sWaveI = new Series { Name = "I", Y = _waveI, X0 = -WaveLen / Proto.SampleRate, Dx = 1 / Proto.SampleRate, Color = Color.FromArgb(31, 119, 180), Width = 1f };
            _sWaveQ = new Series { Name = "Q", Y = _waveQ, X0 = _sWaveI.X0, Dx = _sWaveI.Dx, Color = Color.FromArgb(255, 127, 14), Width = 1f };
            _sWaveA = new Series { Name = "|x|", Y = _waveA, X0 = _sWaveI.X0, Dx = _sWaveI.Dx, Color = Color.FromArgb(44, 160, 44), Width = 1f };
            ApplyWaveMode();

            _plotSpec = new PlotPanel { Dock = DockStyle.Fill, Title = "Phổ trung bình (FFT 1024, Hann)", XLabel = "kHz", YLabel = "dBFS" };
            _plotSpec.XMin = -4; _plotSpec.XMax = 4;
            _plotSpec.Series.Add(new Series { Y = _spec.AvgDb, X = _freqKHz, Color = Color.FromArgb(31, 119, 180) });

            _water = new WaterfallPanel(FftN, WaterRows) { Dock = DockStyle.Fill, Title = "Thác phổ (trục dọc: giây trước)" };
            _water.SecondsPerRow = FftN / Proto.SampleRate;

            _plotCfo = new PlotPanel { Dock = DockStyle.Fill, Title = "CFO theo khung (xanh: CRC đúng, đỏ: CRC sai)", XLabel = "khung", YLabel = "Hz" };
            _plotCfo.AutoX = true; _plotCfo.AutoY = true; _plotCfo.AutoYMinSpan = 2;
            _plotCfo.Series.Add(new Series { Y = _cfoY, X = _cfoX, Count = 0, Color = Color.FromArgb(160, 160, 160), Width = 1f, Markers = true, PointColors = _cfoC });

            ApplyDbRange();

            TableLayoutPanel grid = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 2, BackColor = Color.FromArgb(245, 245, 245) };
            grid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            grid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            grid.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
            grid.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
            grid.Controls.Add(_plotWave, 0, 0);
            grid.Controls.Add(_plotSpec, 1, 0);
            grid.Controls.Add(_plotCfo, 0, 1);
            grid.Controls.Add(_water, 1, 1);

            // --- bảng trạng thái bên phải
            _lblStats = new Label { Dock = DockStyle.Right, Width = 300, Font = MonoFont(9F), Padding = new Padding(8), BackColor = Color.White, BorderStyle = BorderStyle.FixedSingle };

            // --- log bên dưới
            _txtLog = new TextBox { Dock = DockStyle.Bottom, Height = 140, Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, Font = MonoFont(8.5F), BackColor = Color.White, WordWrap = false };

            // Thứ tự thêm: Fill trước, các thanh Dock sau cùng nằm ngoài cùng
            Controls.Add(grid);
            Controls.Add(_lblStats);
            Controls.Add(_txtLog);
            Controls.Add(bar2);
            Controls.Add(bar);

            ResumeLayout(true);
            UpdateButtons();
        }

        private static Label L(string text)
        {
            return new Label { Text = text, AutoSize = true, Margin = new Padding(6, 7, 2, 0) };
        }

        private static Font MonoFont(float size)
        {
            Font f = new Font("Consolas", size);
            if (f.Name == "Consolas") return f;
            f.Dispose();
            return new Font(FontFamily.GenericMonospace, size);
        }

        private void ApplyWaveMode()
        {
            _plotWave.Series.Clear();
            if (_cmbWave.SelectedIndex == 1) _plotWave.Series.Add(_sWaveA);
            else { _plotWave.Series.Add(_sWaveI); _plotWave.Series.Add(_sWaveQ); }
        }

        private void ApplyDbRange()
        {
            double lo = (double)_numDbMin.Value, hi = (double)_numDbMax.Value;
            if (hi <= lo + 5) hi = lo + 5;
            _plotSpec.YMin = lo; _plotSpec.YMax = hi;
            _water.DbMin = lo; _water.DbMax = hi;
            _plotSpec.Invalidate(); _water.Invalidate();
        }

        // ================================================================= kết nối

        private void Connect()
        {
            _userWantsLink = true;
            _rx.Start(_txtHost.Text.Trim(), (int)_numPort.Value);
            _sinceAttempt.Restart();
            UpdateButtons();
        }

        private void Disconnect()
        {
            _userWantsLink = false;
            _rx.Stop();
            UpdateButtons();
        }

        private void UpdateButtons()
        {
            LinkState st = _rx.State;
            _btnConnect.Text = _userWantsLink ? "Ngắt" : "Kết nối";
            _txtHost.Enabled = _numPort.Enabled = !_userWantsLink;
            _btnRecord.Text = _rec == null ? "● Ghi" : "■ Dừng ghi";
            _btnRecord.ForeColor = _rec == null ? SystemColors.ControlText : Color.Firebrick;
            _txtSession.Enabled = _txtNotes.Enabled = _rec == null;
            _btnConnect.BackColor = st == LinkState.Connected ? Color.FromArgb(200, 235, 200) : SystemColors.Control;
        }

        // ================================================================= ghi phiên đo

        private void StartRecording()
        {
            try
            {
                SessionInfo info = new SessionInfo
                {
                    Name = _txtSession.Text,
                    Notes = _txtNotes.Text,
                    BoardHost = _txtHost.Text.Trim(),
                    BoardPort = (int)_numPort.Value
                };
                _rec = new Recorder(_baseDir, info);
                _rx.Recorder = _rec;
                AppendLog("Bắt đầu ghi: " + _rec.Folder);
            }
            catch (Exception ex)
            {
                _rec = null;
                MessageBox.Show(this, "Không tạo được phiên ghi:\n" + ex.Message, "Lỗi", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            UpdateButtons();
        }

        private void StopRecording()
        {
            Recorder r = _rec;
            if (r == null) return;
            _rx.Recorder = null;
            _rec = null;
            try
            {
                r.Stop();
                AppendLog(string.Format(CultureInfo.InvariantCulture,
                    "Đã ghi xong: {0}  ({1:0.0} s baseband, {2} khung, {3} chỗ hở)",
                    r.Folder, r.BasebandSamples / Proto.SampleRate, r.FrameCount, r.GapCount));
            }
            catch (Exception ex) { AppendLog("Lỗi khi đóng phiên ghi: " + ex.Message); }
            UpdateButtons();
        }

        private void OpenFolder(string path)
        {
            try
            {
                Directory.CreateDirectory(path);
                Process.Start(new ProcessStartInfo { FileName = path, UseShellExecute = true });
            }
            catch (Exception ex) { AppendLog("Không mở được thư mục: " + ex.Message); }
        }

        // ================================================================= bộ hẹn giờ

        private void OnTick()
        {
            // 1. Thông báo từ luồng nhận
            string msg;
            while (_rx.Messages.TryDequeue(out msg)) AppendLogRaw(msg);   // đã có giờ từ luồng nhận

            // 2. Lấy hết gói trong hàng đợi
            Packet p;
            int budget = 2000;
            while (budget-- > 0 && _rx.Packets.TryDequeue(out p)) HandlePacket(p);

            // 3. Tự kết nối lại
            if (_userWantsLink && !_rx.IsRunning && _chkAuto.Checked && _sinceAttempt.ElapsedMilliseconds > 2000)
            {
                _rx.Start(_txtHost.Text.Trim(), (int)_numPort.Value);
                _sinceAttempt.Restart();
            }
            else if (_userWantsLink && !_rx.IsRunning && !_chkAuto.Checked)
            {
                _userWantsLink = false;
            }

            // 4. Chế độ chạy thử tự động
            if (_opt.RecordName != null && !_autoRecordDone && _rec == null && _rx.PacketCount > 0)
            {
                _autoRecordDone = true;
                StartRecording();
            }
            if (_quitTimer.IsRunning && _quitTimer.Elapsed.TotalSeconds >= _opt.QuitAfterSec)
            {
                _quitTimer.Stop();
                Close();
                return;
            }

            // 5. Vẽ lại phần có thay đổi
            if (_dirtyWave) { _plotWave.Invalidate(); _dirtyWave = false; }
            if (_dirtySpec) { _plotSpec.Invalidate(); _water.Invalidate(); _dirtySpec = false; }
            if (_dirtyCfo) { _plotCfo.Invalidate(); _dirtyCfo = false; }

            if (_rateTimer.ElapsedMilliseconds >= 1000)
            {
                long b = _rx.ByteCount;
                _rateKBs = (b - _lastBytes) / 1000.0 / (_rateTimer.ElapsedMilliseconds / 1000.0);
                _lastBytes = b;
                _rateTimer.Restart();
            }
            LinkState now = _rx.State;
            if (now == LinkState.Connected && _prevState != LinkState.Connected) _haveBase = false;
            _prevState = now;

            UpdateButtons();
            _lblStats.Text = StatsText();
        }

        private bool _autoRecordDone;

        private void HandlePacket(Packet p)
        {
            switch (p.Type)
            {
                case Proto.TypeBaseband:
                    _haveBb = true;
                    PushWave(p.Payload);
                    _spec.Push(p.Payload);
                    _dirtyWave = _dirtySpec = true;
                    break;

                case Proto.TypeStatus:
                    FrameStatus st;
                    if (!FrameStatus.TryParse(p.Payload, out st)) { AppendLog("Gói trạng thái sai độ dài: " + p.Payload.Length); break; }
                    _haveStatus = true;
                    _last = st;
                    if (!_haveBase || st.I2sDropped < _i2sBase || st.NetDropped < _netBase)
                    {
                        _haveBase = true; _i2sBase = st.I2sDropped; _netBase = st.NetDropped;
                    }
                    _frames++;
                    if (st.CrcOk != 0) _framesOk++;
                    PushCfo(st);
                    _dirtyCfo = true;
                    break;

                case Proto.TypeFramePayload:
                    AppendLog("khung: \"" + Recorder.Printable(p.Payload) + "\"");
                    break;

                case Proto.TypeLog:
                    AppendLog("[bo] " + p.PayloadText());
                    break;

                default:
                    AppendLog("Gói loại " + p.Type + " (" + p.Payload.Length + " byte): chưa hỗ trợ");
                    break;
            }
        }

        private void PushWave(byte[] iq)
        {
            int n = iq.Length / 4;
            int keep = Math.Max(0, WaveLen - n);
            if (keep > 0)
            {
                Array.Copy(_waveI, WaveLen - keep, _waveI, 0, keep);
                Array.Copy(_waveQ, WaveLen - keep, _waveQ, 0, keep);
                Array.Copy(_waveA, WaveLen - keep, _waveA, 0, keep);
            }
            int start = n - (WaveLen - keep);       // bỏ phần đầu gói nếu gói dài hơn bộ đệm
            for (int s = start, d = keep; s < n; s++, d++)
            {
                double i = BitConverter.ToInt16(iq, 4 * s), q = BitConverter.ToInt16(iq, 4 * s + 2);
                _waveI[d] = i; _waveQ[d] = q; _waveA[d] = Math.Sqrt(i * i + q * q);
            }
        }

        private void PushCfo(FrameStatus st)
        {
            if (_cfoN > 0 && st.FrameNo < _cfoX[_cfoN - 1])
            {
                _cfoN = 0;                           // frame_no lùi: bo khởi động lại, vẽ lại từ đầu
                AppendLog("frame_no lùi về " + st.FrameNo + ": xóa đồ thị CFO");
            }
            if (_cfoN == CfoLen)
            {
                Array.Copy(_cfoX, 1, _cfoX, 0, CfoLen - 1);
                Array.Copy(_cfoY, 1, _cfoY, 0, CfoLen - 1);
                Array.Copy(_cfoC, 1, _cfoC, 0, CfoLen - 1);
                _cfoN--;
            }
            _cfoX[_cfoN] = st.FrameNo;
            _cfoY[_cfoN] = st.CfoHz;
            _cfoC[_cfoN] = st.CrcOk != 0 ? Color.FromArgb(44, 160, 44) : Color.FromArgb(214, 39, 40);
            _cfoN++;
            _plotCfo.Series[0].Count = _cfoN;
        }

        private void ResetCounters()
        {
            _rx.ResetCounters();
            _lastBytes = 0;
            _frames = _framesOk = 0;
            _haveBase = false;
            _cfoN = 0;
            _plotCfo.Series[0].Count = 0;
            _spec.Reset();
            _water.Clear();
            _dirtyCfo = _dirtySpec = true;
            AppendLog("Đã xóa bộ đếm");
        }

        private string StatsText()
        {
            CultureInfo ci = CultureInfo.InvariantCulture;
            StringBuilder b = new StringBuilder();
            LinkState st = _rx.State;
            string link = st == LinkState.Connected ? "đã kết nối" : st == LinkState.Connecting ? "đang kết nối..." : (_userWantsLink ? "chờ thử lại" : "chưa kết nối");

            b.AppendLine("MẠNG");
            b.AppendLine("  trạng thái  " + link);
            b.AppendLine("  gói nhận    " + _rx.PacketCount.ToString("N0", ci));
            b.AppendLine("  tốc độ      " + _rateKBs.ToString("0.0", ci) + " kB/s");
            b.AppendLine("  hở seq      " + _rx.SeqGaps + " lần, mất " + _rx.LostPackets + " gói");
            b.AppendLine("  hở mẫu      " + _rx.SampleGaps + " lần");
            if (_rx.UiDropped > 0) b.AppendLine("  bỏ hiển thị " + _rx.UiDropped);
            b.AppendLine();

            b.AppendLine("KHUNG");
            if (_haveStatus)
            {
                double pct = _frames > 0 ? 100.0 * _framesOk / _frames : 0;
                b.AppendLine("  đã nhận     " + _frames + "  (OK " + _framesOk + ", BAD " + (_frames - _framesOk) + ")");
                b.AppendLine("  tỉ lệ OK    " + pct.ToString("0.0", ci) + " %");
                b.AppendLine("  khung cuối  #" + _last.FrameNo + "  " + (_last.CrcOk != 0 ? "CRC OK" : "CRC BAD"));
                b.AppendLine("  CFO         " + _last.CfoHz.ToString("+0.00;-0.00", ci) + " Hz (" + _last.CfoPhase + ")");
                b.AppendLine("  Viterbi sửa " + _last.ViterbiFixed + " bit");
                b.AppendLine("  gain / rmin " + _last.GainShift + " / " + _last.Rmin);
                uint di = _last.I2sDropped - _i2sBase, dn = _last.NetDropped - _netBase;
                b.AppendLine("  I2S rơi     " + di + (di > 0 ? " <-- !" : "") + "  (tổng " + _last.I2sDropped + ")");
                b.AppendLine("  bo bỏ gói   " + dn + (dn > 0 ? " <-- !" : "") + "  (tổng " + _last.NetDropped + ")");
            }
            else b.AppendLine("  (chưa có gói trạng thái)");
            b.AppendLine();

            b.AppendLine("BASEBAND");
            b.AppendLine(_haveBb ? "  đang nhận   8000 mẫu/s" : "  (chưa có gói baseband)");
            b.AppendLine();

            b.AppendLine("GHI");
            Recorder r = _rec;
            if (r != null)
            {
                TimeSpan d = DateTime.UtcNow - r.StartUtc;
                b.AppendLine("  đang ghi    " + ((int)d.TotalHours).ToString("00") + d.ToString(@"\:mm\:ss"));
                b.AppendLine("  phiên:");
                b.AppendLine("  " + r.SessionId);
                b.AppendLine("  baseband    " + (r.BasebandSamples / Proto.SampleRate).ToString("0.0", ci) + " s, " + (r.BasebandBytes / 1e6).ToString("0.00", ci) + " MB");
                b.AppendLine("  khung       " + r.FrameCount);
                b.AppendLine("  chỗ hở      " + r.GapCount);
            }
            else
            {
                b.AppendLine("  không ghi");
                b.AppendLine("  thư mục gốc:");
                b.AppendLine("  " + _baseDir);
            }
            return b.ToString();
        }

        private void AppendLog(string s)
        {
            AppendLogRaw(DateTime.Now.ToString("HH:mm:ss.fff") + "  " + s);
        }

        private void AppendLogRaw(string s)
        {
            if (_txtLog.TextLength > 200000)        // giữ log trong giới hạn để không phình bộ nhớ
                _txtLog.Text = _txtLog.Text.Substring(_txtLog.TextLength - 100000);
            _txtLog.AppendText(s + Environment.NewLine);
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            _timer.Stop();
            StopRecording();
            _userWantsLink = false;
            _rx.Stop();
            base.OnFormClosing(e);
        }
    }
}

// Recorder.cs: ghi một phiên đo vào một thư mục (mục "Ghi phiên đo" của M5).
//
//   <tên phiên>/
//   ├── meta.json        cấu hình + ghi chú; ghi ngay lúc bắt đầu, cập nhật lúc dừng
//   ├── baseband.bin     int16 I/Q xen kẽ, little-endian, 8000 mẫu/s (chỉ payload gói loại 1)
//   ├── packets.csv      seq, sample_counter, thời gian PC của từng gói baseband
//   ├── frames.csv       gói trạng thái (loại 3) của từng khung
//   ├── payloads.csv     payload khung sau Viterbi (loại 2), dạng hex + chữ
//   ├── log.txt          log chữ từ bo (loại 4)
//   └── gaps.log         chỗ hở seq / sample_counter
//
// Write() được gọi từ luồng nhận; Start/Stop từ luồng giao diện. Mọi thao tác đều khóa _lock.

using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;

namespace Ofdm33Monitor
{
    public sealed class SessionInfo
    {
        public string Name;          // phần chữ người dùng đặt, ví dụ "be_dichuyen"
        public string Notes;
        public string BoardHost;
        public int BoardPort;
    }

    public sealed class Recorder
    {
        private readonly object _lock = new object();
        private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

        public string Folder { get; private set; }
        public string SessionId { get; private set; }
        public DateTime StartUtc { get; private set; }

        private readonly SessionInfo _info;
        private FileStream _bb;
        private StreamWriter _packets, _frames, _payloads, _log, _gaps;
        private readonly Stopwatch _flushTimer = Stopwatch.StartNew();
        private bool _closed;

        // Thống kê của phiên (đọc từ giao diện chỉ để hiển thị, không cần chính xác tuyệt đối)
        public long BasebandSamples;
        public long PacketCount;
        public long FrameCount;
        public long FramesOk;
        public long GapCount;
        public bool HaveStatus;
        public FrameStatus LastStatus;
        public bool HaveFirstSample;
        public ulong FirstSampleCounter;

        public long BasebandBytes { get { return BasebandSamples * 4; } }

        public Recorder(string baseDir, SessionInfo info)
        {
            _info = info;
            StartUtc = DateTime.UtcNow;
            string name = SafeName(info.Name);
            SessionId = DateTime.Now.ToString("yyyy-MM-dd_HHmmss", Inv) + (name.Length > 0 ? "_" + name : "");
            Folder = Path.Combine(baseDir, SessionId);
            Directory.CreateDirectory(Folder);

            _bb = new FileStream(Path.Combine(Folder, "baseband.bin"), FileMode.CreateNew, FileAccess.Write, FileShare.Read, 1 << 20);
            _packets = Open("packets.csv", "seq,sample_counter,n_samples,pc_time_utc");
            _frames = Open("frames.csv", "seq,sample_counter,pc_time_utc,frame_no,crc_ok,cfo_phase,cfo_hz,viterbi_fixed,gain_shift,rmin,i2s_dropped,net_dropped");
            _payloads = Open("payloads.csv", "seq,sample_counter,pc_time_utc,length,hex,text");
            _log = Open("log.txt", null);
            _gaps = Open("gaps.log", null);

            WriteMeta(false);   // ghi ngay để app tắt đột ngột vẫn còn meta.json
        }

        private StreamWriter Open(string file, string header)
        {
            StreamWriter w = new StreamWriter(new FileStream(Path.Combine(Folder, file), FileMode.CreateNew,
                FileAccess.Write, FileShare.Read, 1 << 16), new UTF8Encoding(false));
            w.NewLine = "\n";
            if (header != null) w.WriteLine(header);
            return w;
        }

        public void Write(Packet p)
        {
            lock (_lock)
            {
                if (_closed) return;
                PacketCount++;
                string t = p.PcTimeUtc.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", Inv);

                switch (p.Type)
                {
                    case Proto.TypeBaseband:
                        if (!HaveFirstSample) { HaveFirstSample = true; FirstSampleCounter = p.SampleCounter; }
                        _bb.Write(p.Payload, 0, p.Payload.Length);
                        BasebandSamples += p.SampleCount;
                        _packets.WriteLine(p.Seq + "," + p.SampleCounter + "," + p.SampleCount + "," + t);
                        break;

                    case Proto.TypeStatus:
                        FrameStatus st;
                        if (FrameStatus.TryParse(p.Payload, out st))
                        {
                            FrameCount++;
                            if (st.CrcOk != 0) FramesOk++;
                            HaveStatus = true;
                            LastStatus = st;
                            _frames.WriteLine(string.Join(",", new string[] {
                                p.Seq.ToString(Inv), p.SampleCounter.ToString(Inv), t,
                                st.FrameNo.ToString(Inv), st.CrcOk.ToString(Inv), st.CfoPhase.ToString(Inv),
                                st.CfoHz.ToString("0.000", Inv), st.ViterbiFixed.ToString(Inv),
                                st.GainShift.ToString(Inv), st.Rmin.ToString(Inv),
                                st.I2sDropped.ToString(Inv), st.NetDropped.ToString(Inv) }));
                        }
                        break;

                    case Proto.TypeFramePayload:
                        _payloads.WriteLine(p.Seq + "," + p.SampleCounter + "," + t + "," + p.Payload.Length + "," +
                                            ToHex(p.Payload) + "," + CsvQuote(Printable(p.Payload)));
                        break;

                    case Proto.TypeLog:
                        _log.WriteLine(t + "  " + p.PayloadText());
                        break;

                    default:
                        _log.WriteLine(t + "  [gói loại " + p.Type + ", " + p.Payload.Length + " byte, bỏ qua]");
                        break;
                }

                if (_flushTimer.ElapsedMilliseconds >= 1000) FlushLocked();
            }
        }

        public void LogGap(string msg)
        {
            lock (_lock)
            {
                if (_closed) return;
                GapCount++;
                _gaps.WriteLine(DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", Inv) + "  " + msg);
            }
        }

        private void FlushLocked()
        {
            _bb.Flush();
            _packets.Flush(); _frames.Flush(); _payloads.Flush(); _log.Flush(); _gaps.Flush();
            _flushTimer.Restart();
        }

        public void Stop()
        {
            lock (_lock)
            {
                if (_closed) return;
                _closed = true;
                FlushLocked();
                _bb.Dispose();
                _packets.Dispose(); _frames.Dispose(); _payloads.Dispose(); _log.Dispose(); _gaps.Dispose();
                WriteMeta(true);
            }
        }

        // ---------- meta.json (viết tay để không phụ thuộc thư viện JSON) ----------

        private void WriteMeta(bool final)
        {
            StringBuilder j = new StringBuilder();
            j.Append("{\n");
            Kv(j, 1, "session", Q(SessionId), true);
            Kv(j, 1, "start_utc", Q(Iso(StartUtc)), true);
            Kv(j, 1, "stop_utc", final ? Q(Iso(DateTime.UtcNow)) : "null", true);
            Kv(j, 1, "app", Q("Ofdm33Monitor " + Proto.AppVersion), true);
            Kv(j, 1, "protocol_version", Proto.Version.ToString(Inv), true);
            Kv(j, 1, "board_addr", Q(_info.BoardHost + ":" + _info.BoardPort), true);

            j.Append("  \"board\": {\n");
            if (HaveStatus)
            {
                Kv(j, 2, "gain_shift", LastStatus.GainShift.ToString(Inv), true);
                Kv(j, 2, "rmin", LastStatus.Rmin.ToString(Inv), true);
                Kv(j, 2, "i2s_dropped_last", LastStatus.I2sDropped.ToString(Inv), true);
                Kv(j, 2, "net_dropped_last", LastStatus.NetDropped.ToString(Inv), false);
            }
            else
            {
                Kv(j, 2, "note", Q("chưa nhận gói trạng thái nào"), false);
            }
            j.Append("  },\n");

            j.Append("  \"baseband\": {\n");
            Kv(j, 2, "file", Q("baseband.bin"), true);
            Kv(j, 2, "format", Q("int16 IQ interleaved LE"), true);
            Kv(j, 2, "fs_hz", "8000", true);
            Kv(j, 2, "first_sample_counter", HaveFirstSample ? FirstSampleCounter.ToString(Inv) : "null", true);
            Kv(j, 2, "samples", BasebandSamples.ToString(Inv), true);
            Kv(j, 2, "seconds", (BasebandSamples / Proto.SampleRate).ToString("0.000", Inv), false);
            j.Append("  },\n");

            j.Append("  \"counts\": {\n");
            Kv(j, 2, "packets", PacketCount.ToString(Inv), true);
            Kv(j, 2, "frames", FrameCount.ToString(Inv), true);
            Kv(j, 2, "frames_crc_ok", FramesOk.ToString(Inv), true);
            Kv(j, 2, "gaps", GapCount.ToString(Inv), false);
            j.Append("  },\n");

            // Các mục bên phát và bối cảnh đo điền tay sau (hoặc thêm ô nhập trong app)
            j.Append("  \"tx\": {},\n");
            j.Append("  \"setup\": {},\n");
            Kv(j, 1, "notes", Q(_info.Notes ?? ""), false);
            j.Append("}\n");

            string path = Path.Combine(Folder, "meta.json");
            string tmp = path + ".tmp";
            File.WriteAllText(tmp, j.ToString(), new UTF8Encoding(false));
            if (File.Exists(path)) File.Delete(path);
            File.Move(tmp, path);
        }

        private static void Kv(StringBuilder j, int indent, string key, string value, bool comma)
        {
            j.Append(new string(' ', 2 * indent)).Append('"').Append(key).Append("\": ").Append(value);
            j.Append(comma ? ",\n" : "\n");
        }

        private static string Iso(DateTime utc) { return utc.ToString("yyyy-MM-ddTHH:mm:ssZ", Inv); }

        private static string Q(string s)
        {
            StringBuilder b = new StringBuilder("\"");
            foreach (char c in s)
            {
                if (c == '"') b.Append("\\\"");
                else if (c == '\\') b.Append("\\\\");
                else if (c == '\n') b.Append("\\n");
                else if (c == '\r') b.Append("\\r");
                else if (c == '\t') b.Append("\\t");
                else if (c < 0x20) b.Append("\\u").Append(((int)c).ToString("x4"));
                else b.Append(c);
            }
            return b.Append('"').ToString();
        }

        // ---------- tiện ích ----------

        private static string SafeName(string s)
        {
            if (string.IsNullOrWhiteSpace(s)) return "";
            StringBuilder b = new StringBuilder();
            foreach (char c in s.Trim())
            {
                if (char.IsLetterOrDigit(c) || c == '-' || c == '_') b.Append(c);
                else if (c == ' ') b.Append('_');
            }
            return b.ToString();
        }

        private static string ToHex(byte[] d)
        {
            StringBuilder b = new StringBuilder(d.Length * 2);
            foreach (byte x in d) b.Append(x.ToString("X2"));
            return b.ToString();
        }

        public static string Printable(byte[] d)
        {
            StringBuilder b = new StringBuilder(d.Length);
            foreach (byte x in d) b.Append(x >= 0x20 && x < 0x7F ? (char)x : '.');
            return b.ToString();
        }

        private static string CsvQuote(string s) { return "\"" + s.Replace("\"", "\"\"") + "\""; }
    }
}

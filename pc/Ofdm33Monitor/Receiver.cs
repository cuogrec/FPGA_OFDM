// Receiver.cs: luồng nền nhận gói TCP.
//
// Nguyên tắc (mục M5 trong lộ trình):
//  - Luồng này CHỈ đọc socket, kiểm tra seq/sample_counter, ghi file và đẩy gói vào hàng đợi.
//  - Không bao giờ chạm vào giao diện. MainForm lấy gói ra bằng bộ hẹn giờ.
//  - TCP là luồng byte: luôn đọc ĐỦ 24 byte header, rồi đọc ĐỦ `length` byte payload.

using System;
using System.Collections.Concurrent;
using System.IO;
using System.Net.Sockets;
using System.Threading;

namespace Ofdm33Monitor
{
    public enum LinkState { Idle, Connecting, Connected }

    public sealed class Receiver
    {
        public const int MaxQueuedForUi = 4000;    // ~30 phút gói trạng thái; quá thì bỏ gói cũ (chỉ ảnh hưởng hiển thị)

        public readonly ConcurrentQueue<Packet> Packets = new ConcurrentQueue<Packet>();
        public readonly ConcurrentQueue<string> Messages = new ConcurrentQueue<string>();

        // Bộ đếm (đọc từ luồng giao diện, ghi từ luồng nhận)
        private long _packets, _bytes, _seqGaps, _lostPackets, _sampleGaps, _uiDropped;
        public long PacketCount { get { return Interlocked.Read(ref _packets); } }
        public long ByteCount { get { return Interlocked.Read(ref _bytes); } }
        public long SeqGaps { get { return Interlocked.Read(ref _seqGaps); } }
        public long LostPackets { get { return Interlocked.Read(ref _lostPackets); } }
        public long SampleGaps { get { return Interlocked.Read(ref _sampleGaps); } }
        public long UiDropped { get { return Interlocked.Read(ref _uiDropped); } }

        private volatile LinkState _state = LinkState.Idle;
        public LinkState State { get { return _state; } }

        /// <summary>Bộ ghi phiên đo hiện tại (null nếu không ghi). Đặt từ luồng giao diện.</summary>
        public volatile Recorder Recorder;

        private Thread _thread;
        private volatile bool _stopRequested;
        private TcpClient _client;
        private readonly object _clientLock = new object();

        // Theo dõi tính liên tục, chỉ dùng trong luồng nhận
        private bool _haveSeq;
        private uint _lastSeq;
        private bool _haveBb;
        private ulong _nextSample;
        private bool _versionWarned;
        private bool _firstAfterConnect;

        public bool IsRunning { get { Thread t = _thread; return t != null && t.IsAlive; } }

        public void ResetCounters()
        {
            Interlocked.Exchange(ref _packets, 0);
            Interlocked.Exchange(ref _bytes, 0);
            Interlocked.Exchange(ref _seqGaps, 0);
            Interlocked.Exchange(ref _lostPackets, 0);
            Interlocked.Exchange(ref _sampleGaps, 0);
            Interlocked.Exchange(ref _uiDropped, 0);
        }

        public void Start(string host, int port)
        {
            if (IsRunning) return;
            _stopRequested = false;
            _thread = new Thread(() => Run(host, port));
            _thread.IsBackground = true;
            _thread.Name = "OF33 receiver";
            _thread.Start();
        }

        /// <summary>Ngắt kết nối. Đóng socket làm lệnh Read đang chờ ném ngoại lệ, luồng tự thoát.</summary>
        public void Stop()
        {
            _stopRequested = true;
            lock (_clientLock)
            {
                if (_client != null)
                {
                    try { _client.Close(); } catch { }
                }
            }
        }

        private void Log(string s)
        {
            Messages.Enqueue(DateTime.Now.ToString("HH:mm:ss.fff") + "  " + s);
        }

        private void Run(string host, int port)
        {
            _state = LinkState.Connecting;
            TcpClient client = new TcpClient();
            client.NoDelay = true;
            client.ReceiveBufferSize = 1 << 20;
            lock (_clientLock) _client = client;
            bool connected = false;

            try
            {
                Log("Đang kết nối tới " + host + ":" + port + " ...");
                var connect = client.ConnectAsync(host, port);
                if (!connect.Wait(3000) || !client.Connected)
                    throw new IOException("không kết nối được sau 3 s");

                _state = LinkState.Connected;
                connected = true;
                Log("Đã kết nối " + host + ":" + port);

                // Vẫn so seq/sample_counter với kết nối trước: nếu đang ghi, chỗ hở do mất kết nối
                // phải được ghi vào gaps.log.
                _firstAfterConnect = true;

                NetworkStream s = client.GetStream();
                byte[] hdrBuf = new byte[Proto.HeaderSize];

                while (!_stopRequested)
                {
                    ReadExact(s, hdrBuf, Proto.HeaderSize);
                    PacketHeader h = PacketHeader.Parse(hdrBuf);

                    if (!h.MagicOk)
                        throw new ProtocolException(string.Format(
                            "mất đồng bộ header (4 byte đầu = {0:X2} {1:X2} {2:X2} {3:X2}, cần \"OF33\")",
                            hdrBuf[0], hdrBuf[1], hdrBuf[2], hdrBuf[3]));
                    if (h.Length > Proto.MaxPayload)
                        throw new ProtocolException("length = " + h.Length + " quá lớn, có thể mất đồng bộ");
                    if (h.Version != Proto.Version && !_versionWarned)
                    {
                        _versionWarned = true;
                        Log("CẢNH BÁO: version = " + h.Version + ", app viết cho version " + Proto.Version);
                    }

                    byte[] payload = new byte[h.Length];
                    ReadExact(s, payload, (int)h.Length);

                    Packet p = new Packet();
                    p.Header = h;
                    p.Payload = payload;
                    p.PcTimeUtc = DateTime.UtcNow;

                    Interlocked.Increment(ref _packets);
                    Interlocked.Add(ref _bytes, Proto.HeaderSize + h.Length);

                    CheckContinuity(p);

                    Recorder rec = Recorder;
                    if (rec != null) rec.Write(p);

                    Packets.Enqueue(p);
                    Packet dummy;
                    while (Packets.Count > MaxQueuedForUi && Packets.TryDequeue(out dummy))
                        Interlocked.Increment(ref _uiDropped);
                }
            }
            catch (Exception ex)
            {
                if (_stopRequested) Log("Đã ngắt kết nối");
                else if (connected) Log("Mất kết nối: " + Describe(ex));
                else Log("Không kết nối được: " + Describe(ex));
            }
            finally
            {
                lock (_clientLock)
                {
                    try { client.Close(); } catch { }
                    _client = null;
                }
                _state = LinkState.Idle;
            }
        }

        private void CheckContinuity(Packet p)
        {
            uint seq = p.Seq;
            string when = _firstAfterConnect ? " [sau khi kết nối lại]" : "";
            if (_firstAfterConnect)
            {
                Log("Gói đầu tiên của kết nối: seq = " + seq);
                _firstAfterConnect = false;
            }
            if (_haveSeq && seq != unchecked(_lastSeq + 1))
            {
                uint lost = unchecked(seq - _lastSeq - 1);          // phép trừ không dấu xử lý được tràn 32 bit
                string msg;
                if (lost < 0x80000000u)
                {
                    Interlocked.Add(ref _lostPackets, lost);
                    msg = "HỞ seq: " + _lastSeq + " -> " + seq + " (mất " + lost + " gói)" + when;
                }
                else
                {
                    msg = "seq lùi: " + _lastSeq + " -> " + seq + " (bo đã khởi động lại?)" + when;
                }
                Interlocked.Increment(ref _seqGaps);
                Log(msg);
                Recorder rec = Recorder;
                if (rec != null) rec.LogGap(msg);
            }
            _haveSeq = true;
            _lastSeq = seq;

            if (p.Type == Proto.TypeBaseband)
            {
                ulong sc = p.SampleCounter;
                if (_haveBb && sc != _nextSample)
                {
                    long diff = (long)(sc - _nextSample);
                    Interlocked.Increment(ref _sampleGaps);
                    string msg = "HỞ sample_counter: chờ " + _nextSample + ", nhận " + sc +
                                 " (lệch " + diff + " mẫu = " + (diff / Proto.SampleRate).ToString("0.000") + " s)" + when;
                    Log(msg);
                    Recorder rec = Recorder;
                    if (rec != null) rec.LogGap(msg);
                }
                _haveBb = true;
                _nextSample = sc + (ulong)p.SampleCount;
            }
        }

        /// <summary>Đọc đúng n byte. Một lần Read có thể trả về ít hơn n: đó là bản chất của TCP.</summary>
        private static void ReadExact(Stream s, byte[] buf, int n)
        {
            int got = 0;
            while (got < n)
            {
                int k = s.Read(buf, got, n - got);
                if (k <= 0) throw new EndOfStreamException("bo đóng kết nối");
                got += k;
            }
        }

        private static string Describe(Exception ex)
        {
            AggregateException ae = ex as AggregateException;
            if (ae != null && ae.InnerException != null) ex = ae.InnerException;
            if (ex.InnerException is SocketException) ex = ex.InnerException;
            return ex.Message;
        }
    }
}

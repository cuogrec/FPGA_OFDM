// Protocol.cs: giao thức OF33 bản 1 (Phụ lục A của ofdm33_ethernet_lwip.md)
//
// Mỗi gói = header 24 byte + payload `length` byte. Mọi số nguyên little-endian.
//
//   offset  byte  trường
//   0       4     magic           "OF33"
//   4       1     version         1
//   5       1     type            1 baseband, 2 payload khung, 3 trạng thái, 4 log chữ
//   6       2     flags           0
//   8       4     seq             tăng 1 mỗi gói, mọi loại chung một bộ đếm
//   12      4     length          số byte payload
//   16      8     sample_counter  baseband: chỉ số mẫu đầu tiên; loại khác: giá trị bộ đếm lúc tạo gói

using System;
using System.Text;

namespace Ofdm33Monitor
{
    public static class Proto
    {
        public const string AppVersion = "0.1.0";
        public const int HeaderSize = 24;
        public const byte Version = 1;
        public const int MaxPayload = 1 << 20;     // gói lớn hơn 1 MB coi như mất đồng bộ

        public const byte TypeBaseband = 1;
        public const byte TypeFramePayload = 2;
        public const byte TypeStatus = 3;
        public const byte TypeLog = 4;

        public const double SampleRate = 8000.0;   // baseband phức 8 kHz
        public const int StatusSize = 24;

        // cfo_phase: 2^13 = pi. Quy đổi sang Hz giống script Python ở M3.
        // Nếu firmware dùng quy ước khác thì chỉ sửa hằng số này.
        public const double CfoHzPerLsb = 62.5 / 8192.0;

        public static string TypeName(byte t)
        {
            switch (t)
            {
                case TypeBaseband: return "baseband";
                case TypeFramePayload: return "payload";
                case TypeStatus: return "status";
                case TypeLog: return "log";
                default: return "type" + t;
            }
        }
    }

    public struct PacketHeader
    {
        public bool MagicOk;
        public byte Version;
        public byte Type;
        public ushort Flags;
        public uint Seq;
        public uint Length;
        public ulong SampleCounter;

        public static PacketHeader Parse(byte[] b)
        {
            PacketHeader h;
            h.MagicOk = b[0] == (byte)'O' && b[1] == (byte)'F' && b[2] == (byte)'3' && b[3] == (byte)'3';
            h.Version = b[4];
            h.Type = b[5];
            h.Flags = BitConverter.ToUInt16(b, 6);
            h.Seq = BitConverter.ToUInt32(b, 8);
            h.Length = BitConverter.ToUInt32(b, 12);
            h.SampleCounter = BitConverter.ToUInt64(b, 16);
            return h;
        }
    }

    public sealed class Packet
    {
        public PacketHeader Header;
        public byte[] Payload;
        public DateTime PcTimeUtc;

        public byte Type { get { return Header.Type; } }
        public uint Seq { get { return Header.Seq; } }
        public ulong SampleCounter { get { return Header.SampleCounter; } }

        /// <summary>Số mẫu phức trong gói baseband (mỗi mẫu 4 byte: int16 I, int16 Q).</summary>
        public int SampleCount { get { return Payload.Length / 4; } }

        public string PayloadText()
        {
            return Encoding.UTF8.GetString(Payload).TrimEnd('\0', '\r', '\n');
        }
    }

    /// <summary>Payload loại 3 (status_t, 24 byte).</summary>
    public struct FrameStatus
    {
        public uint FrameNo;        // số khung đã sync
        public uint I2sDropped;     // số mẫu I2S bị rơi
        public uint NetDropped;     // số gói bo bỏ vì bộ đệm vòng đầy
        public short CfoPhase;      // 2^13 = pi
        public byte CrcOk;          // 1 = CRC đúng
        public byte GainShift;
        public ushort ViterbiFixed; // số bit kênh Viterbi đã sửa
        public ushort Reserved;
        public uint Rmin;

        public double CfoHz { get { return CfoPhase * Proto.CfoHzPerLsb; } }

        public static bool TryParse(byte[] p, out FrameStatus s)
        {
            s = new FrameStatus();
            if (p == null || p.Length < Proto.StatusSize) return false;
            s.FrameNo = BitConverter.ToUInt32(p, 0);
            s.I2sDropped = BitConverter.ToUInt32(p, 4);
            s.NetDropped = BitConverter.ToUInt32(p, 8);
            s.CfoPhase = BitConverter.ToInt16(p, 12);
            s.CrcOk = p[14];
            s.GainShift = p[15];
            s.ViterbiFixed = BitConverter.ToUInt16(p, 16);
            s.Reserved = BitConverter.ToUInt16(p, 18);
            s.Rmin = BitConverter.ToUInt32(p, 20);
            return true;
        }
    }

    public sealed class ProtocolException : Exception
    {
        public ProtocolException(string msg) : base(msg) { }
    }
}

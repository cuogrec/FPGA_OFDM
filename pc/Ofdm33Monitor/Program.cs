// Program.cs: điểm vào.
//
// Tham số dòng lệnh (đều tùy chọn):
//   --host 192.168.1.10   địa chỉ bo
//   --port 5000           cổng
//   --connect             kết nối ngay khi mở
//   --record TEN          ghi phiên tên TEN ngay khi có gói đầu tiên
//   --basedir THU_MUC     thư mục gốc chứa các phiên (mặc định Documents\ofdm33_sessions)
//   --quit-after GIAY     tự dừng ghi và thoát sau GIAY giây (để chạy thử tự động)
//
// Ví dụ thử với bo giả trên cùng máy:
//   Ofdm33Monitor.exe --host 127.0.0.1 --connect

using System;
using System.Globalization;
using System.Windows.Forms;

namespace Ofdm33Monitor
{
    internal static class Program
    {
        [STAThread]
        private static void Main(string[] args)
        {
            AppOptions opt = new AppOptions();
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                string next = i + 1 < args.Length ? args[i + 1] : null;
                switch (a)
                {
                    case "--host": opt.Host = next; i++; break;
                    case "--port": opt.Port = int.Parse(next, CultureInfo.InvariantCulture); i++; break;
                    case "--connect": opt.AutoConnect = true; break;
                    case "--record": opt.RecordName = next; i++; break;
                    case "--basedir": opt.BaseDir = next; i++; break;
                    case "--quit-after": opt.QuitAfterSec = double.Parse(next, CultureInfo.InvariantCulture); i++; break;
                }
            }

#if NET5_0_OR_GREATER
            Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
#endif
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm(opt));
        }
    }
}

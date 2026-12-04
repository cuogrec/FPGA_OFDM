@echo off
rem Build Ofdm33Monitor.exe bang trinh bien dich C# co san trong Windows (.NET Framework 4.x).
rem Khong can cai .NET SDK. Chay trong thu muc chua file nay:  build_netfx.bat
rem Cach chinh thuc van la "dotnet run" (can .NET 8 SDK).

cd /d "%~dp0"
set CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe
if not exist "%CSC%" set CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe
if not exist "%CSC%" (
  echo Khong tim thay csc.exe cua .NET Framework 4.x
  exit /b 1
)

"%CSC%" /nologo /codepage:65001 /optimize+ /target:winexe /out:Ofdm33Monitor.exe ^
  /r:System.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Net.dll ^
  Program.cs MainForm.cs Plots.cs Protocol.cs Receiver.cs Recorder.cs Dsp.cs
if errorlevel 1 (
  echo.
  echo BUILD LOI - dan thong bao loi o tren cho Claude
  exit /b 1
)
echo.
echo Da tao Ofdm33Monitor.exe  -  chay:  .\Ofdm33Monitor.exe

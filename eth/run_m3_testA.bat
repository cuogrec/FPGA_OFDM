@echo off
rem M3 giai doan A (chi co bo): nap ofdm33_eth len ZCU104, build Ofdm33Monitor,
rem mo Ofdm33Monitor ket noi 192.168.1.10:5000 va ghi 45 s vao eth\test_sessions.
rem Ket qua: eth\run_on_board.log, eth\build_monitor.log, eth\test_sessions\...\log.txt
cd /d "%~dp0"
set XSDB=C:\Xilinx2\Vitis\2024.2\bin\xsdb.bat

echo [1/3] Nap bitstream + FSBL + ofdm33_eth.elf qua JTAG (khoang 20 s)...
call "%XSDB%" vitis\run_on_board.tcl ofdm33_eth > run_on_board.log 2>&1
findstr /c:"RUN_OK" run_on_board.log >nul
if errorlevel 1 (
  echo LOI khi nap bo:
  type run_on_board.log
  pause
  exit /b 1
)
echo      OK

echo [2/3] Build Ofdm33Monitor...
dotnet build ..\pc\Ofdm33Monitor\Ofdm33Monitor.csproj -c Release -o ..\pc\Ofdm33Monitor\bin\m3 > build_monitor.log 2>&1
if errorlevel 1 (
  echo LOI build Ofdm33Monitor:
  type build_monitor.log
  pause
  exit /b 1
)
echo      OK

echo [3/3] Cho bo khoi dong 8 s roi mo Ofdm33Monitor (ghi 45 s, tu dong lai)...
timeout /t 8 /nobreak >nul
if not exist test_sessions mkdir test_sessions
start "" "..\pc\Ofdm33Monitor\bin\m3\Ofdm33Monitor.exe" --host 192.168.1.10 --connect --record m3_testA --basedir "%~dp0test_sessions" --quit-after 45
echo Xong. Cua so nay tu dong sau 5 s.
timeout /t 5 >nul

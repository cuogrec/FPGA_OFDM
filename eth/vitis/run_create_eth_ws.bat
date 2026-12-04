@echo off
rem Tao workspace Vitis cho M1 (lwIP Echo Server). Dong Vitis IDE truoc khi chay.
rem Ket qua ghi ca ra man hinh va file create_eth_ws.log cung thu muc.
cd /d "%~dp0"
rem Ban cai day du nam o C:\Xilinx2 (C:\Xilinx\Vitis chi la ban thieu). Thu lan luot:
set VITIS=C:\Xilinx2\Vitis\2024.2\bin\vitis.bat
if not exist "%VITIS%" set VITIS=C:\Xilinx\Vitis\2024.2\bin\vitis.bat
if not exist "%VITIS%" (
  echo Khong thay %VITIS% - sua duong dan trong file nay
  pause
  exit /b 1
)
call "%VITIS%" -s create_eth_ws.py > create_eth_ws.log 2>&1
type create_eth_ws.log
echo.
echo Log da luu o: %~dp0create_eth_ws.log
pause

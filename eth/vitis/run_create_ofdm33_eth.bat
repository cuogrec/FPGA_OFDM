@echo off
rem Tao / cap nhat app ofdm33_eth (M3) trong ofdm33_eth_ws. Dong Vitis IDE truoc khi chay.
rem Chay lai sau moi lan sua nguon trong sw\ (script chep de nguon vao workspace).
cd /d "%~dp0"
set VITIS=C:\Xilinx2\Vitis\2024.2\bin\vitis.bat
if not exist "%VITIS%" set VITIS=C:\Xilinx\Vitis\2024.2\bin\vitis.bat
if not exist "%VITIS%" (
  echo Khong thay %VITIS% - sua duong dan trong file nay
  pause
  exit /b 1
)
call "%VITIS%" -s create_ofdm33_eth.py > create_ofdm33_eth.log 2>&1
type create_ofdm33_eth.log
echo.
echo Log da luu o: %~dp0create_ofdm33_eth.log
pause

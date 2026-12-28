@echo off
rem Nap bitstream rev 5 + app len ZCU104, khong can mo Vitis (xem nap_app.tcl).
set XSDB=C:\Xilinx2\Vitis\2024.2\bin\xsdb.bat
if not exist "%XSDB%" (echo LOI: khong thay %XSDB% & pause & exit /b 1)
call "%XSDB%" "%~dp0nap_app.tcl" %*
echo.
echo Phai co dong NAP_OK o tren. Khong co thi doc dong LOI.
pause

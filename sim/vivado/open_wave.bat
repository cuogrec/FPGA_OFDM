@echo off
rem open_wave.bat <case> : opens build\xsim2\out\<case>\<case>.wdb + wcfg\xsim2_<case>.wcfg in the Vivado GUI
setlocal
set HERE=%~dp0
set VIV=vivado
where vivado >nul 2>nul || set VIV=C:\Xilinx2\Vivado\2024.2\bin\vivado.bat
call "%VIV%" -mode gui -nojournal -nolog -source "%HERE%open_wave.tcl" -tclargs %1

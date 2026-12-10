@echo off
REM Build and run the store testbench with a VCD for the collision window.
REM Requires Icarus Verilog and (optionally) GTKWave on PATH.
setlocal
cd /d "%~dp0\.."
if not exist sim\build mkdir sim\build
iverilog -g2005 -I tb -o sim\build\tb_ecc_store.out ^
    tb\tb_ecc_store.v rtl\ecc_secded.v rtl\ecc_store.v
if errorlevel 1 exit /b 1
vvp sim\build\tb_ecc_store.out +WAVE
echo Waveform: sim\build\tb_ecc_store.vcd
where gtkwave >nul 2>nul && start "" gtkwave sim\build\tb_ecc_store.vcd
exit /b 0

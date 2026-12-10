@echo off
REM ============================================================================
REM  Windows simulation regression for the ECC store deliverable.
REM  Requires Icarus Verilog (iverilog + vvp) on PATH.  Installs nothing.
REM
REM  Usage:
REM     sim\run_sim.bat              run both testbenches
REM     sim\run_sim.bat +WAVE        also dump the store testbench waveform
REM                                  (sim\build\tb_ecc_store.vcd)
REM ============================================================================
setlocal enabledelayedexpansion
cd /d "%~dp0\.."
if not exist sim\build mkdir sim\build
set RC=0

echo == ECC codec exhaustive test ==
iverilog -g2005 -I tb -o sim\build\tb_ecc_secded.out ^
    tb\tb_ecc_secded.v rtl\ecc_secded.v
if errorlevel 1 (
  echo ECC codec: COMPILE FAIL
  set RC=1
) else (
  vvp sim\build\tb_ecc_secded.out > sim\build\ecc_secded.log
  type sim\build\ecc_secded.log
  findstr /C:"RESULT: PASS" sim\build\ecc_secded.log >nul
  if errorlevel 1 set RC=1
)

echo == Store / scrubber directed + random test ==
iverilog -g2005 -I tb -o sim\build\tb_ecc_store.out ^
    tb\tb_ecc_store.v rtl\ecc_secded.v rtl\ecc_store.v
if errorlevel 1 (
  echo Store testbench: COMPILE FAIL
  set RC=1
) else (
  vvp sim\build\tb_ecc_store.out %1 > sim\build\ecc_store.log
  type sim\build\ecc_store.log
  findstr /C:"RESULT: PASS" sim\build\ecc_store.log >nul
  if errorlevel 1 set RC=1
)

if "%RC%"=="0" (echo REGRESSION: PASS) else (echo REGRESSION: FAIL)
exit /b %RC%

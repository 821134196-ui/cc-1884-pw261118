@echo off
REM Windows synthesis + latch check with Yosys (yosys on PATH).
setlocal
cd /d "%~dp0\.."
yosys -q syn\synth.ys > syn\synth.log 2>&1
if errorlevel 1 (
  echo SYNTHESIS: FAIL (see syn\synth.log)
  exit /b 1
)
findstr /C:"Number of cells" syn\synth.log
echo SYNTHESIS: PASS  ^(netlist: syn\top_ecc_mem_netlist.v, no latches^)
exit /b 0

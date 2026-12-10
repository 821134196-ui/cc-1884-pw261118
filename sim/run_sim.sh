#!/usr/bin/env bash
# Linux regression: compile + run both testbenches with Icarus Verilog.
set -u
cd "$(dirname "$0")/.."
mkdir -p sim/build
rc=0
echo "== ECC codec exhaustive test =="
iverilog -g2005 -I tb -o sim/build/tb_ecc_secded.out \
    tb/tb_ecc_secded.v rtl/ecc_secded.v || rc=1
vvp sim/build/tb_ecc_secded.out | tee sim/build/ecc_secded.log
grep -q "RESULT: PASS" sim/build/ecc_secded.log || rc=1

echo "== Store / scrubber directed + random test =="
iverilog -g2005 -I tb -o sim/build/tb_ecc_store.out \
    tb/tb_ecc_store.v rtl/ecc_secded.v rtl/ecc_store.v || rc=1
vvp sim/build/tb_ecc_store.out | tee sim/build/ecc_store.log
grep -q "RESULT: PASS" sim/build/ecc_store.log || rc=1

if [ "$rc" -eq 0 ]; then echo "REGRESSION: PASS"; else echo "REGRESSION: FAIL"; fi
exit "$rc"

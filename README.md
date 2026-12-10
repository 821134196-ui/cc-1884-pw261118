# ECC store: front-end port + background scrubber (single data store)

Deliverable for the "single-bit / double-bit error, front-end vs patrol
collision" task. Synthesizable Verilog-2005, a self-checking testbench, and
Windows + Linux scripts for simulation and synthesis.

## What is delivered

| File | Role |
|---|---|
| `rtl/ecc_secded.v` | SECDED(39,32) encoder and decoder (32 data + 6 check + 1 overall parity) |
| `rtl/ecc_store.v` | 16 x 39 codeword store, front-end port, scrubber, repair/write-back, arbitration |
| `rtl/top_ecc_mem.v` | synthesizable top wrapper (default 16x32 configuration) |
| `tb/tb_ecc_secded.v` | exhaustive codec test: every single- and double-bit pattern |
| `tb/tb_ecc_store.v` | directed + randomized self-checking store test |
| `tb/ecc_ref.vh` | independent reference codec used by the testbenches |
| `tools/gen_ecc.py` | generates/verifies the code constants |
| `sim/run_sim.sh`, `sim/run_sim.bat` | regression (Icarus Verilog) |
| `sim/wave.bat` | build + run with VCD for the collision window |
| `syn/synth.ys`, `syn/synth.bat` | synthesis + latch check (Yosys) |

## Interface (ecc_store)

Front end, one request per cycle:

```
fe_rd, fe_wr, fe_addr[3:0], fe_wdata[31:0]   -> accepted every cycle
fe_rvalid, fe_rdata[31:0], fe_sb_err, fe_db_err   (read reply, next cycle)
fe_wack                                          (write ack, next cycle)
fe_rd_busy                                       (advisory)
```

Scrubber / repair status:

```
scan_en, scan_addr[3:0], scan_valid, scan_wrapped,
repair_busy, repair_commit, repair_abort
```

A request presented in cycle N is answered in cycle N+1; the port sustains one
request per cycle with no bubbles. There is exactly one codeword array and one
write port; it is never duplicated into a shadow copy.

## Behaviour required by the task, and where it is checked

| Requirement | Implementation | Test |
|---|---|---|
| Front end gets a complete, correct reply | registered 1-cycle reply, corrected data | T1, T2, T7, T9 |
| Double-bit error reported, not correctable, never written back | `db_err` report, data forced to 0, repair write suppressed; pending bit dropped | T4 |
| Normal write cannot be broken by an older patrol result | front-end-first write arbitration plus re-read/stale comparison at commit | T5 |
| One data store only | single `mem` array | all |
| 1 request/cycle when no conflict | back-to-back accept/reply | T2, T7 |
| Patrol may wait while front end is busy | scan only in idle cycles | T2, T7b |
| Patrol must progress when the front end is idle | full pass in ~30 cycles | T6, T8 |
| Read replies also trigger maintenance of the same line | `pend` set by front-end read hits | T3, T8 |
| Collision visible in a fault-injection waveform | `+WAVE` VCD, `repair_commit`/`repair_abort` pulses | T5 (`vvp ... +WAVE`) |
| No latches after synthesis | fully assigned combinational blocks | `syn/list_latches.ys` |

## Front-end / patrol collision

A scrubber or front-end read that sees a correctable error queues the line. The
repair FSM re-reads it, corrects and re-encodes it, holds the new codeword, and
writes it back. Two independent guards prevent the held value from overwriting
a newer one:

1. the held codeword is tagged with the raw line it came from; at commit the
   array is compared against that tag and any change cancels the write;
2. the write port is arbitrated front-end-first, and a front-end write to the
   repair target aborts the hold in the same cycle.

T5 drives the scrubber to find a fault, waits until the repair is holding the
corrected *old* value on the verge of committing, then accepts a new front-end
write to the same line in that exact cycle. The test asserts the held value is
the old data, that the new write is acked, that no repair commit occurred, that
`repair_abort` pulsed, and that later reads return the new value.

## Error injection

No error is ever preloaded from a file. The testbench pokes the single array
through a hierarchical reference (`dut.mem[a] ^= mask`) while the design is
running. The same address is used first for a single-bit fault, then, after
repair, for a double-bit fault (T3 then T4).

## Windows commands

Prerequisites: Icarus Verilog (`iverilog`, `vvp`) and Yosys (`yosys`) on PATH.
Nothing is installed by these scripts.

```
sim\run_sim.bat          :: both testbenches, PASS/FAIL
sim\run_sim.bat +WAVE    :: same, and dump the store waveform
sim\wave.bat             :: build + dump, opens GTKWave if available
syn\synth.bat            :: synthesis + latch count
```

Waveform for the collision case (Windows):

```
iverilog -g2005 -I tb -o sim\build\tb_store.out tb\tb_ecc_store.v rtl\ecc_secded.v rtl\ecc_store.v
vvp sim\build\tb_store.out +WAVE
:: opens sim\build\tb_ecc_store.vcd in GTKWave
```

The seed for the randomized phase can be chosen with `+SEED=<n>`; the default
is 1 and the run is reproducible either way.

## Linux commands (used here)

```
./sim/run_sim.sh
yosys -q syn/synth.ys
yosys -q syn/list_latches.ys     # asserts zero $dlatch
```

## Test inventory (tb_ecc_store, 741 checks)

| Test | What it proves |
|---|---|
| T1 | clean write/ack and read/reply on all 16 lines |
| T2 | 128-cycle sustained read stream, scan enabled, zero scrubber steps |
| T3 | single-bit fault on line 5 corrected, repaired in background |
| T4 | double-bit fault on the same line 5 reported, data zeroed, no write-back even after the scrubber walks over it |
| T5 | scrubber-driven stale repair vs same-cycle new write: new value wins, repair aborts |
| T6 | two consecutive full idle scan passes |
| T7 | 64-write burst, 128-read stream, 128 mixed cycles: no request lost |
| T8 | read-triggered maintenance completes and the walk still finishes |
| T9 | 200-cycle full-rate random mix scored against a shadow model |

`tb_ecc_secded` adds 3822 checks: encoder vs reference, all 39 single-bit
patterns, all 741 double-bit patterns, and 2000 random two-bit patterns.

## Tool status in this environment

Verified locally with Icarus Verilog 11.0 and Yosys 0.23: both testbenches
PASS, synthesis completes, and the latch assertion holds. Vivado, Quartus,
Verilator and GHDL are not installed here, so a vendor-tool timing run, a
Verilator lint pass and a VHDL port are **not verified**; the RTL is plain
Verilog-2005 and the synthesis script targets generic gates.

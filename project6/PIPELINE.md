# Project 5 Pipelining: Forwarding and Branch Prediction

Living document. Tracks what we plan to do, what is in progress, and what is
finished. Update the status table as work lands.

Baseline is the Project 4 pipelined hart, copied unchanged into `project5/`. The
Project 4 timing reference lives in `project4_final/PIPELINE.md`.

---

## 1. Status

| # | Item | Status | Notes |
|---|---|---|---|
| 1 | EX-EX forwarding (producer in MEM, consumer in EX) | DONE | Verified, section 6 |
| 2 | MEM-EX forwarding (producer in WB, consumer in EX) | DONE | Verified, section 6 |
| 3 | Branches predicted not taken | DONE, inherited from Project 4 | No code change needed, see grid 3.10 |
| 4 | Load-use interlock cut from 2 cycles to 1 | DONE | Only remaining data stall, grid 3.5 |
| 5 | Updated schematic (Problem 1) | NOT STARTED | `rv32i_pipeline.drawio` |
| 6 | Verification against single cycle reference | DONE | 18 of 18 programs pass, section 6 |
| 7 | Optional: resolve `jal` in ID | NOT STARTED | Section 7 |
| 8 | Optional: make traps flush younger instructions | NOT STARTED | Section 7 |
| 9 | Optional: zero cycle load-use | NOT STARTED | Section 7 |

Measured result: CPI on the repo's own `hazards.asm` went from 1.90 to 1.38, and
the program finished in 99 cycles instead of 137.

---

## 2. Why these changes

Project 4 had no forwarding network at all. The only data hazard relief was the
register file write port bypass (`rf #(.BYPASS_EN(1))`). That meant a producer's
value was visible to a consumer only once the producer reached WB, so the hazard
unit had to stall the consumer in ID until that happened.

Measured cost of that in Project 4:

| Dependency distance | Producer is in, when consumer is in EX | Project 4 cost |
|---|---|---|
| 1 | MEM | 2 bubbles |
| 2 | WB | 1 bubble |
| 3 or more | already retired | 0, handled by the RF bypass |

Forwarding closes the first two rows. The third row was already free and stays
that way.

Measured cost now:

| Dependency distance | Mechanism | Cost |
|---|---|---|
| 1, producer is not a load | EX-EX forward from `ex_mem_result` | 0 |
| 1, producer is a load | 1 stall, then MEM-EX forward | 1 bubble |
| 2 | MEM-EX forward from `rd_wdata` | 0 |
| 3 or more | RF write port bypass in ID | 0 |

The register file bypass is still load bearing. Nothing about forwarding made it
redundant, and section 6 includes a regression that proves it.

---

## 3. FDXMW grids

Legend: `F D X M W` is stage occupancy. A repeated letter means the instruction
is physically held in that stage. `.` means not in the pipe.

Every grid below is measured on this build, not predicted. Project 4 columns are
shown alongside wherever the behavior changed.

### 3.1 No hazards, unchanged

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 1        F  D  X  M  W  .  .  .  .
addi x2, x0, 2        .  F  D  X  M  W  .  .  .
addi x3, x0, 3        .  .  F  D  X  M  W  .  .
addi x4, x0, 4        .  .  .  F  D  X  M  W  .
ebreak                .  .  .  .  F  D  X  M  W
```

Five instructions in nine cycles, which is N+4. Identical in both versions.

### 3.2 ALU RAW at distance 1: 2 bubbles became 0

Project 4:
```
                      1  2  3  4  5  6  7  8
addi x1, x0, 5        F  D  X  M  W  .  .  .
addi x2, x1, 1        .  F  D  D  D  X  M  W
```

Project 5:
```
                      1  2  3  4  5  6
addi x1, x0, 5        F  D  X  M  W  .
addi x2, x1, 1        .  F  D  X  M  W
```

At cycle 4 the consumer is in X and the producer is in M. `ex_mem_result` holds
5, EX-EX forwards it. Verified `x2 = 6`.

### 3.3 ALU RAW at distance 2: 1 bubble became 0

Project 4:
```
                      1  2  3  4  5  6  7  8
addi x1, x0, 5        F  D  X  M  W  .  .  .
addi x8, x0, 8        .  F  D  X  M  W  .  .
addi x2, x1, 1        .  .  F  D  D  X  M  W
```

Project 5:
```
                      1  2  3  4  5  6  7
addi x1, x0, 5        F  D  X  M  W  .  .
addi x8, x0, 8        .  F  D  X  M  W  .
addi x2, x1, 1        .  .  F  D  X  M  W
```

At cycle 5 the consumer is in X and the producer is in W. MEM-EX forwards
`rd_wdata`. Verified `x2 = 6`.

### 3.4 ALU RAW at distance 3: already free, unchanged

```
                      1  2  3  4  5  6  7  8
addi x1, x0, 5        F  D  X  M  W  .  .  .
addi x8, x0, 8        .  F  D  X  M  W  .  .
addi x7, x0, 7        .  .  F  D  X  M  W  .
addi x2, x1, 1        .  .  .  F  D  X  M  W
```

At cycle 5 the consumer is in D while the producer is in W, so the register file
write port bypass hands the value over. No forwarding path is involved.

### 3.5 Load-use at distance 1: 2 bubbles became 1

Project 4:
```
                      1  2  3  4  5  6  7  8
lw   x1, 0(x0)        F  D  X  M  W  .  .  .
add  x2, x1, x1       .  F  D  D  D  X  M  W
```

Project 5:
```
                      1  2  3  4  5  6  7
lw   x1, 0(x0)        F  D  X  M  W  .  .
add  x2, x1, x1       .  F  D  D  X  M  W
```

Cycle 3: load in X, the load-use interlock fires. Cycle 4: load in M, consumer
still in D, no stall. Cycle 5: consumer in X, load in W, MEM-EX forwards
`rd_wdata`, which selects the loaded data for a load. Verified
`x1 = 0x44332211` and `x2 = 0x88664422`.

This is the only remaining data stall in the design.

### 3.6 Load at distance 2: 1 bubble became 0

```
                      1  2  3  4  5  6  7
lw   x1, 0(x0)        F  D  X  M  W  .  .
addi x8, x0, 8        .  F  D  X  M  W  .
add  x2, x1, x1       .  .  F  D  X  M  W
```

The load reaches W exactly as the consumer reaches X, so MEM-EX covers it with no
stall at all.

### 3.7 Store data from an ALU producer at distance 1: 2 bubbles became 0

```
                      1  2  3  4  5  6  7  8
addi x1, x0, 5        F  D  X  M  W  .  .  .
sw   x1, 32(x0)       .  F  D  X  M  W  .  .
lw   x3, 32(x0)       .  .  F  D  X  M  W  .
```

This grid only works because the forwarded value is latched into
`ex_mem_rs2_rdata`, which is what `store_data` builds the stored word from in
MEM. Verified end to end: the store wrote 5 and the load back read 5.

### 3.8 Store data from a load at distance 1: 2 bubbles became 1

```
                      1  2  3  4  5  6  7
lw   x1, 0(x0)        F  D  X  M  W  .  .
sw   x1, 16(x0)       .  F  D  D  X  M  W
```

Same shape as 3.5. S format reads rs2, so the load-use detector catches it.

### 3.9 Taken branch: unchanged at 2 flushed instructions

```
                      1  2  3  4  5  6  7  8  9
addi x5, x0, 0        F  D  X  M  W  .  .  .  .
beq  x0, x0, TGT      .  F  D  X  M  W  .  .  .
addi x6, x0, 66       .  .  F  D  .  .  .  .  .    KILLED in ID
addi x7, x0, 77       .  .  .  F  .  .  .  .  .    KILLED in IF
TGT: addi x8, x0, 88  .  .  .  .  F  D  X  M  W
```

Forwarding does not help here. The cost is the two cycle latency of deciding the
branch in EX.

### 3.10 Not taken branch: unchanged at zero cost

```
                      1  2  3  4  5  6  7  8
addi x5, x0, 0        F  D  X  M  W  .  .  .
bne  x0, x0, TGT      .  F  D  X  M  W  .  .
addi x6, x0, 66       .  .  F  D  X  M  W  .
addi x7, x0, 77       .  .  .  F  D  X  M  W
```

This is predict not taken working as intended, and it is why item 3 in the
status table needed no code change. The front end always runs the fall through
path and only a taken outcome pays.

### 3.11 Branch with its operand at distance 1: 4 lost cycles became 2

Project 4:
```
                      1  2  3  4  5  6  7  8  9  10 11
addi x1, x0, 0        F  D  X  M  W  .  .  .  .  .  .
beq  x1, x0, TGT      .  F  D  D  D  X  M  W  .  .  .
addi x6, x0, 66       .  .  F  F  F  D  .  .  .  .  .    KILLED
addi x7, x0, 77       .  .  .  .  .  F  .  .  .  .  .    KILLED
TGT: addi x8, x0, 88  .  .  .  .  .  .  F  D  X  M  W
```

Project 5:
```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 0        F  D  X  M  W  .  .  .  .
beq  x1, x0, TGT      .  F  D  X  M  W  .  .  .
addi x6, x0, 66       .  .  F  D  .  .  .  .  .         KILLED
addi x7, x0, 77       .  .  .  F  .  .  .  .  .         KILLED
TGT: addi x8, x0, 88  .  .  .  .  F  D  X  M  W
```

The stall half disappeared because EX-EX feeds the comparison. Only the two cycle
branch resolution penalty remains. This is the single biggest win in the design,
because compare then branch is the most common pattern in a loop.

### 3.12 JALR with rs1 at distance 1: 4 lost cycles became 2

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 20       F  D  X  M  W  .  .  .  .
jalr x2, 0(x1)        .  F  D  X  M  W  .  .  .
addi x6, x0, 66       .  .  F  D  .  .  .  .  .         KILLED
addi x7, x0, 77       .  .  .  F  .  .  .  .  .         KILLED
target                .  .  .  .  F  D  X  M  W
```

Same shape as 3.11. The `jalr` target comes out of the ALU, so forwarding the
first operand fixes it.

### 3.13 JAL: unchanged at 2 flushed instructions

```
                      1  2  3  4  5  6  7  8
jal  x1, TGT          F  D  X  M  W  .  .  .
addi x6, x0, 66       .  F  D  .  .  .  .  .            KILLED
addi x7, x0, 77       .  .  F  .  .  .  .  .            KILLED
TGT: addi x8, x0, 88  .  .  .  F  D  X  M  W
```

`jal` reads no registers, so forwarding was never going to help. It still
redirects from EX even though its target is knowable in ID, which is the
optional optimization in section 7.

### 3.14 Branch whose operand is a load at distance 1: 4 became 3

```
                      1  2  3  4  5  6  7  8  9  10
lw   x1, 64(x0)       F  D  X  M  W  .  .  .  .  .
beq  x1, x0, TGT      .  F  D  D  X  M  W  .  .  .
addi x6, x0, 66       .  .  F  F  D  .  .  .  .  .      KILLED
addi x7, x0, 77       .  .  .  .  F  .  .  .  .  .      KILLED
TGT: addi x8, x0, 88  .  .  .  .  .  F  D  X  M  W
```

One load-use stall plus the two cycle branch penalty. This is the worst remaining
case in the design.

### 3.15 x0 as destination is never a producer, unchanged

```
                      1  2  3  4  5  6  7
addi x0, x0, 5        F  D  X  M  W  .  .      rd = x0, ignored
addi x2, x0, 1        .  F  D  X  M  W  .
add  x3, x2, x2       .  .  F  D  X  M  W      EX-EX on x2, nothing from x0
```

The `rd != 5'd0` term in both forwarding validity checks handles this, matching
the behavior the Project 4 hazard unit already had.

### 3.16 U format and J format are never consumers, unchanged

```
                      1  2  3  4  5  6  7  8
addi x1, x0, 5        F  D  X  M  W  .  .  .
lui  x2, 0x12345      .  F  D  X  M  W  .  .     reads nothing
auipc x3, 0           .  .  F  D  X  M  W  .     reads nothing
add  x4, x1, x1       .  .  .  F  D  X  M  W
```

`id_ex_reads_rs1` and `id_ex_reads_rs2` are both low for these, so the
forwarding comparators stay held off even though their instruction fields carry
immediate bits that could coincidentally match a producer's `rd`.

### 3.17 Back to back dependency chain now runs at full rate

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 1        F  D  X  M  W  .  .  .  .
add  x2, x1, x1       .  F  D  X  M  W  .  .  .
add  x3, x2, x2       .  .  F  D  X  M  W  .  .
add  x4, x3, x3       .  .  .  F  D  X  M  W  .
add  x5, x4, x4       .  .  .  .  F  D  X  M  W
```

Every link is a distance 1 dependency, all served by EX-EX. Results verified as
1, 2, 4, 8, 16. On Project 4 this same program took 18 cycles at CPI 3.00; it now
takes 10 cycles at CPI 1.67.

### 3.18 EBREAK, unchanged

```
                      1  2  3  4  5  6  7
addi x1, x0, 1        F  D  X  M  W  .  .
addi x2, x0, 2        .  F  D  X  M  W  .
ebreak                .  .  F  D  X  M  W      ex_stop at its X cycle
```

`ex_stop` latches `halted`, which freezes the PC and holds `flush_front`
asserted. EBREAK and everything older drain normally.

### 3.19 Trap, unchanged and still does not flush

```
                      1  2  3  4  5  6  7  8
addi x1, x0, 5        F  D  X  M  W  .  .  .
.word 0x00000000      .  F  D  X  M  W  .  .     retires with TRAP
addi x2, x0, 7        .  .  F  D  X  M  W  .     still executes, writes x2
addi x3, x0, 9        .  .  .  F  D  X  M  W     still executes, writes x3
```

Carried over from Project 4. See section 7.

### 3.20 Loop steady state: 7 cycles per iteration became 5

Project 4, one iteration:
```
                      12 13 14 15 16 17 18 19
add  x1, x1, x2       F  D  X  M  W  .  .  F
addi x2, x2, 1        .  F  D  X  M  W  .  .
blt  x2, x3, LOOP     .  .  F  D  D  D  X  .    2 stalls, redirect at 18
fall through          .  .  .  F  F  F  D  .    KILLED
```

Project 5, one iteration:
```
                      4  5  6  7  8  9
add  x1, x1, x2       F  D  X  M  W  F
addi x2, x2, 1        .  F  D  X  M  .
blt  x2, x3, LOOP     .  .  F  D  X  .          EX-EX on x2, redirect at cycle 8
fall through          .  .  .  F  D  .          KILLED
fall through +4       .  .  .  .  F  .          KILLED
```

Five cycles for three instructions instead of seven. The whole program went from
35 cycles at CPI 2.19 to 26 cycles at CPI 1.63.

---

## 4. Measured cost summary

| Situation | Project 4 | Project 5 |
|---|---|---|
| RAW distance 1, ALU producer | 2 | 0 |
| RAW distance 1, load producer | 2 | 1 |
| RAW distance 2, any producer | 1 | 0 |
| RAW distance 3 or more | 0 | 0 |
| Store data dependency, distance 1, ALU producer | 2 | 0 |
| Store data dependency, distance 1, load producer | 2 | 1 |
| Not taken branch | 0 | 0 |
| Taken branch, `jal` | 2 | 2 |
| Taken branch with operand at distance 1 | 4 | 2 |
| Taken branch with operand from a load at distance 1 | 4 | 3 |
| `jalr` with rs1 at distance 1 | 4 | 2 |
| Trap | 0 | 0 |
| EBREAK | 2 cycle drain | 2 cycle drain |

### CPI measured on whole programs

| Program | Retires | P4 cycles | P5 cycles | P4 CPI | P5 CPI |
|---|---|---|---|---|---|
| `hazards.asm` (the repo's hazard suite) | 72 | 137 | 99 | 1.903 | 1.375 |
| 4 iteration loop | 16 | 35 | 26 | 2.188 | 1.625 |
| 5 deep dependency chain | 6 | 18 | 10 | 3.000 | 1.667 |
| No hazards at all | 5 | 9 | 9 | 1.800 | 1.800 |

The last row is the control: a program with no hazards was already optimal and
did not change, which is what we want to see.

---

## 5. Files touched

| File | Change |
|---|---|
| `hazard_detection.v` | Rewritten as a load-use detector. Dropped the three MEM ports, gained `i_ex_mem_read` |
| `hart.v` declarations | Added the forwarding wires, added `id_ex_reads_rs1` and `id_ex_reads_rs2`, retired the now unused `mem_writes_rd` |
| `hart.v` ID/EX register | Latches the two new `reads` bits |
| `hart.v` EX stage | New forwarding validity terms, four comparators, two operand muxes |
| `hart.v` EX/MEM register | Latches the forwarded operands instead of the ID read values |
| `hart.v` hazard instantiation | Rewired to the new port list |
| `rv32i_pipeline.drawio` | Still to do: draw the two forwarding paths and the flush path |

Not touched: `alu.v`, `rf.v`, `imm.v`, `inst_decode.v`.

---

## 6. Verification, and what it found

All of this was run with Icarus Verilog against the six `project5/*.v` files, using
a per cycle pipeline tracer that samples all four pipeline registers plus the
stall and flush signals, plus the course testbench. No test files were added to
`project5/`, which holds submission sources only.

| Check | Result |
|---|---|
| Compiles clean under `iverilog -g2005` | PASS, no RTL warnings |
| Every grid in section 3 re-measured | PASS, all 20 match the intended behavior |
| Retire traces identical to Project 4 across 21 programs | PASS, byte for byte |
| Retire traces versus the Project 3 single cycle golden reference | PASS, 18 of 18 programs |
| `hazards.asm`, 71 retires, versus golden reference | PASS |
| `hazards.asm` reaches the good exit, `a0 = 0x1000` not `0xbad000` | PASS, no wrong path taken |
| Store data from a forwarded operand writes the right bytes | PASS, store wrote 5, load back read 5 |
| Register file bypass regression | PASS, still load bearing |

The equivalence check is the important one. Forwarding is allowed to change
timing but must never change architectural results, so the retire traces from
Project 4 and Project 5 have to be byte identical on every program. They are.

The bypass regression is worth keeping around. Setting `BYPASS_EN` to 0 makes the
distance 3 case read a stale register and compute 1 instead of 6, which proves
the bypass has not been made redundant by the new forwarding paths. Nothing
covers the window where the producer is in WB while the consumer is still in ID.

One thing to be aware of when reading traces by hand: a nop behind a taken branch
retires on the pipeline but not on the single cycle reference, so the comparison
drops `00000013` lines. That is a property of the reference model, not a bug here.

---

## 7. Optional extras, not yet scheduled

**Resolve `jal` in ID.** `jal` redirects from EX even though its target is just
`pc + immediate`, both available in ID. Moving the decision one stage earlier
kills one of the two flushed instructions, saving a cycle on every unconditional
jump. Low risk, clear win, does not interact with forwarding. See grid 3.13.

**Make traps flush younger instructions.** Confirmed on a real trace that an
illegal instruction retires with `trap = 1` while the instructions behind it
still execute and commit register writes, as shown in grid 3.19. Benign against
the course harness, which stops at the first trap, but it is not precise
exception behavior and we are scored on accuracy. The fix is to add a trap term
to `flush_front` and freeze the PC the same way `ex_stop` does.

**Zero cycle load-use.** The data memory in this course's testbench is
combinational, so a load's `read_data` is actually valid during the same cycle
the load sits in MEM, which is the same cycle a distance 1 consumer sits in EX.
Forwarding `read_data` directly into EX would remove the last data stall in the
design, worth roughly the difference between grid 3.5 and grid 3.6 on every
load-use pair. The cost is a long combinational path: memory read, then byte
align and sign extend, then forward mux, then ALU, all inside one cycle. The one
cycle interlock we built is the safer default.

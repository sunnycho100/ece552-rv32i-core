# Project 4 : Pipelined RV32I Hart: Architecture and Timing

Reference for how this core is pipelined: stage boundaries, the hazard and flush
mechanisms, and a measured cycle-by-cycle grid for every instruction combination
that costs something.

All timing in this document was measured by simulating the RTL in this directory
(`hart.v`, `alu.v`, `rf.v`, `imm.v`, `inst_decode.v`, `hazard_detection.v`) under
Icarus Verilog, using a tracer testbench that samples all four pipeline registers
plus `id_stall`, `ex_redirect`, `ex_stop`, `halted` and `flush_front` once per
cycle. Cycle 1 is the first cycle after reset deasserts, which matches the course
testbench's own cycle counter exactly, i.e. a program of N hazard-free instructions
retires in N+4 cycles on both.

---

## 1. The shape of the design

Five stages, four pipeline registers:

| Register | Written at | Holds |
|---|---|---|
| IF/ID | `hart.v:308` | `pc`, `inst` |
| ID/EX | `hart.v:399` | operands + all 18 decoded control bits |
| EX/MEM | `hart.v:504` | ALU result, store data, memory controls |
| MEM/WB | `hart.v:596` | result, load data, full retire record |

Three decisions drive the entire timing behavior.

**1. There is no forwarding network.** No EX-to-EX path, no MEM-to-EX path. The
only data-hazard relief is the register file's write-port bypass, enabled at
`hart.v:353` with `rf #(.BYPASS_EN(1))`. A producer's value therefore becomes
visible to a consumer in ID only once the producer reaches **WB**.

**2. Hazards against EX and MEM are resolved by stalling ID; WB is deliberately
omitted** from `hazard_detection.v`, because the RF bypass already covers it.
These two facts are load-bearing together: setting `BYPASS_EN` to 0 silently
corrupts a distance-3 dependency (the consumer reads a stale register) because
nothing else covers the WB window.

**3. Branches and jumps resolve in EX, not ID.** The decoder's own `PC_src`
output is explicitly tied off at `hart.v:342`, because the branch comparison
belongs to the older instruction in EX rather than the one currently in ID.
`ex_redirect` (`hart.v:499`) then kills the two younger instructions already in
flight.

Stalling happens in exactly **one** place — ID. `pc` holds, IF/ID holds, and
ID/EX is cleared to a bubble (`valid=0`, `inst=0x00000013`). EX/MEM and MEM/WB
have no hold condition at all, so bubbles drain naturally and no stage ever needs
back-pressure.

The subtle correctness point: while an instruction is held in ID, its operands are
**re-read from the register file every cycle**. The value captured into ID/EX on
the cycle the stall breaks is therefore the fresh, bypassed one. That is what
makes a 2-cycle interlock sufficient instead of 3.

---

## 2. Per-instruction-type behavior

Read/write behavior comes from `instfmt` (`inst_decode.v:107-120`) and the
`id_reads_rs1` / `id_reads_rs2` gating at `hart.v:373`.

| Type | Reads rs1 | Reads rs2 | Writes rd | Result born in | Redirects? |
|---|---|---|---|---|---|
| R (`add`, `sub`, `sll`, `slt`, `xor`, `srl`, `sra`, `or`, `and`) | yes | yes | yes | EX (`ex_alu_result`) | no |
| I-ALU (`addi`, `slti`, `xori`, `slli`, `srai`, ...) | yes | — | yes | EX | no |
| Load (`lb`, `lh`, `lw`, `lbu`, `lhu`) | yes | — | yes | **MEM** (`read_data`) | no |
| Store (`sb`, `sh`, `sw`) | yes | yes | **no** | — | no |
| Branch (`beq` ... `bgeu`) | yes | yes | **no** | — | only if taken |
| `jal` | — | — | yes | EX (`pc+4`) | **always** |
| `jalr` | yes | — | yes | EX (`pc+4`) | **always** |
| `lui` | — | — | yes | EX (immediate) | no |
| `auipc` | — | — | yes | EX (`pc+imm`) | no |
| `ebreak` | — | — | no | — | halts |
| illegal | **no** (gated off) | **no** | no | — | no |

Two consequences worth internalizing:

- **A load is no more expensive than an `addi` as a producer.** Load-use is
  normally the special case; here it is not, because nothing is forwarded, so
  every producer is equally late.
- **Stores and branches are never producers** (`wen=0`), so they never stall
  anyone. Likewise `lui` / `auipc` / `jal` are never *consumers* — they read no
  registers, so they slot in behind any producer for free.

---

## 3. The grids

Legend: `F D X M W` = stage occupancy. A repeated letter means the instruction is
physically held in that stage. `.` = not in the pipe.

### 3.1 No hazards — the ideal

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 1        F  D  X  M  W  .  .  .  .
addi x2, x0, 2        .  F  D  X  M  W  .  .  .
addi x3, x0, 3        .  .  F  D  X  M  W  .  .
addi x4, x0, 4        .  .  .  F  D  X  M  W  .
ebreak                .  .  .  .  F  D  X  M  W
```

5 instructions in 9 cycles = N+4. CPI 1.0 in steady state.

### 3.2 RAW at distance 1 — 2 bubbles

```
                      1  2  3  4  5  6  7  8  9  10
addi x1, x0, 5        F  D  X  M  W  .  .  .  .  .    <- producer
addi x2, x1, 1        .  F  D  D  D  X  M  W  .  .    <- held in ID for 3 cycles
addi x9, x0, 7        .  .  F  F  F  D  X  M  W  .    <- refetched, PC frozen
ebreak                .  .  .  .  .  F  D  X  M  W
```

- Cycle 3: producer in EX -> `ex_dependency` -> stall.
- Cycle 4: producer in MEM -> `mem_dependency` -> stall.
- Cycle 5: producer in **WB** -> no hazard flagged; the RF bypass delivers the
  value, the consumer captures it and moves on.

Bubbles appear in X at cycles 4 and 5.

### 3.3 RAW at distance 2 — 1 bubble

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 5        F  D  X  M  W  .  .  .  .
addi x8, x0, 8        .  F  D  X  M  W  .  .  .
addi x2, x1, 1        .  .  F  D  D  X  M  W  .
ebreak                .  .  .  F  F  D  X  M  W
```

Only cycle 4 stalls (producer in MEM). By cycle 5 the producer is in WB and is
bypassed.

### 3.4 RAW at distance 3 — free

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 5        F  D  X  M  W  .  .  .  .
addi x8, x0, 8        .  F  D  X  M  W  .  .  .
addi x7, x0, 7        .  .  F  D  X  M  W  .  .
addi x2, x1, 1        .  .  .  F  D  X  M  W  .    <- D lands exactly on producer's W
ebreak                .  .  .  .  F  D  X  M  W
```

This is the case that **only works because of `BYPASS_EN(1)`**. The hazard
detector sees nothing; the RF read port returns `rd_wdata` directly.

### 3.5 Load-use — identical cost to 3.2

```
                      1  2  3  4  5  6  7  8  9
lw   x1, 0(x0)        F  D  X  M  W  .  .  .  .
add  x2, x1, x1       .  F  D  D  D  X  M  W  .
ebreak                .  .  F  F  F  D  X  M  W
```

Verified functionally: `x1 = 0x44332211`, `x2 = 0x88664422`. The load's
`read_data` is captured into MEM/WB at the end of MEM, and the bypass mux at
`hart.v:646` (`mem_wb_mem_src ? read_data : result`) feeds the right one back.

### 3.6 Load -> store data (rs2 dependency)

```
                      1  2  3  4  5  6  7  8  9
lw   x1, 0(x0)        F  D  X  M  W  .  .  .  .
sw   x1, 16(x0)       .  F  D  D  D  X  M  W  .
ebreak                .  .  F  F  F  D  X  M  W
```

Same 2 bubbles — `id_reads_rs2` is set for S-format, so the store data operand
interlocks exactly like an ALU operand.

### 3.7 Taken branch — 2 flushed instructions

```
                      1  2  3  4  5  6  7  8  9  10
addi x5, x0, 0        F  D  X  M  W  .  .  .  .  .
beq  x0, x0, TGT      .  F  D  X  M  W  .  .  .  .    <- resolves in X at cycle 4
addi x6, x0, 66       .  .  F  D  .  .  .  .  .  .    <- KILLED in ID
addi x7, x0, 77       .  .  .  F  .  .  .  .  .  .    <- KILLED in IF
addi x8, x0, 88 (TGT) .  .  .  .  F  D  X  M  W  .
ebreak                .  .  .  .  .  F  D  X  M  W
```

At cycle 4 `ex_redirect=1` -> `flush_front=1`. IF/ID clears (killing the `F` of
`x7`) and ID/EX clears (killing the `D` of `x6`); `pc <= ex_next_pc`. Verified:
`x6` and `x7` are never written.

Flush/stall priority: in IF/ID, `if (i_rst || flush_front)` is checked **before**
`else if (!id_stall)` (`hart.v:309`), and `pc` checks `ex_redirect` before the
stall condition (`hart.v:290`). Redirect always wins — correct, since anything
stalled in ID is younger than the branch.

### 3.8 Not-taken branch — completely free

```
                      1  2  3  4  5  6  7  8  9  10
addi x5, x0, 0        F  D  X  M  W  .  .  .  .  .
bne  x0, x0, TGT      .  F  D  X  M  W  .  .  .  .
addi x6, x0, 66       .  .  F  D  X  M  W  .  .  .
addi x7, x0, 77       .  .  .  F  D  X  M  W  .  .
addi x8, x0, 88       .  .  .  .  F  D  X  M  W  .
ebreak                .  .  .  .  .  F  D  X  M  W
```

This is implicit static not-taken prediction: the front end always runs straight
through, and only a taken outcome pays.

### 3.9 JAL — always pays the 2-cycle flush

```
                      1  2  3  4  5  6  7  8  9
jal  x1, TGT          F  D  X  M  W  .  .  .  .
addi x6, x0, 66       .  F  D  .  .  .  .  .  .    <- KILLED
addi x7, x0, 77       .  .  F  .  .  .  .  .  .    <- KILLED
addi x8, x0, 88 (TGT) .  .  .  F  D  X  M  W  .
ebreak                .  .  .  .  F  D  X  M  W
```

`ex_pc_src = id_ex_jmp || ex_branch_taken`, so `jmp` forces a redirect
unconditionally, even though the target was knowable in ID. Verified `x1 = 4`.

### 3.10 JALR with rs1 at distance 1 — stall *then* flush (4 lost cycles)

```
                      1  2  3  4  5  6  7  8  9  10 11 12
addi x1, x0, 20       F  D  X  M  W  .  .  .  .  .  .  .
jalr x2, 0(x1)        .  F  D  D  D  X  M  W  .  .  .  .
addi x6, x0, 66       .  .  F  F  F  D  .  .  .  .  .  .    <- KILLED
addi x7, x0, 77       .  .  .  .  .  F  .  .  .  .  .  .    <- KILLED
addi x8, x0, 88 (@20) .  .  .  .  .  .  F  D  X  M  W  .
ebreak                .  .  .  .  .  .  .  F  D  X  M  W
```

The two penalties compose serially: 2 stall cycles (3-4) to get `x1`, then 2 flush
cycles once the redirect fires at cycle 6. Bubbles in X at 4, 5, 7, 8.

### 3.11 Taken branch with its operand at distance 1 — the worst case

```
                      1  2  3  4  5  6  7  8  9  10 11 12
addi x1, x0, 0        F  D  X  M  W  .  .  .  .  .  .  .
beq  x1, x0, TGT      .  F  D  D  D  X  M  W  .  .  .  .
addi x6, x0, 66       .  .  F  F  F  D  .  .  .  .  .  .    <- KILLED
addi x7, x0, 77       .  .  .  .  .  F  .  .  .  .  .  .    <- KILLED
addi x8, x0, 88 (TGT) .  .  .  .  .  .  F  D  X  M  W  .
ebreak                .  .  .  .  .  .  .  F  D  X  M  W
```

4 lost cycles for one branch. This is the pattern a compare-and-branch pair
produces, and it is the dominant cost in any loop.

### 3.12 `x0` as destination — never a producer

```
                      1  2  3  4  5  6  7  8  9  10
addi x0, x0, 5        F  D  X  M  W  .  .  .  .  .    <- rd=x0, ignored
addi x2, x0, 1        .  F  D  X  M  W  .  .  .  .    <- no stall behind it
add  x3, x2, x2       .  .  F  D  D  D  X  M  W  .    <- stalls on x2, not x0
ebreak                .  .  .  F  F  F  D  X  M  W
```

`ex_writes` / `mem_writes` in `hazard_detection.v:21` both require `rd != 5'd0`,
so `x0` writers are filtered out.

### 3.13 U-format consumers are free

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 5        F  D  X  M  W  .  .  .  .
lui  x2, 0x12345      .  F  D  X  M  W  .  .  .    <- reads nothing, no stall
auipc x3, 0           .  .  F  D  X  M  W  .  .
add  x4, x1, x1       .  .  .  F  D  X  M  W  .    <- distance 3, bypassed
ebreak                .  .  .  .  F  D  X  M  W
```

### 3.14 EBREAK — freeze and drain

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 1        F  D  X  M  W  .  .  .  .
addi x2, x0, 2        .  F  D  X  M  W  .  .  .
addi x3, x0, 3        .  .  F  D  X  M  W  .  .
addi x4, x0, 4        .  .  .  F  D  X  M  W  .
ebreak                .  .  .  .  F  D  X  M  W    <- X at cycle 7 -> ex_stop
```

At cycle 7 `ex_stop = id_ex_valid && ex_halt` fires. That latches `halted`
(`hart.v:300`), which is sticky and holds `flush_front` asserted forever, and
`pc` freezes. EBREAK itself and everything older still flow through EX/MEM and
MEM/WB untouched, so it retires normally at cycle 9 with `o_retire_halt=1`, and
`o_retire_valid` goes to 0 permanently once the pipe drains.

### 3.15 Trap — retires with the flag, but does **not** flush

```
                      1  2  3  4  5  6  7  8  9
addi x1, x0, 5        F  D  X  M  W  .  .  .  .
.word 0x00000000      .  F  D  X  M  W  .  .  .    <- retires TRAP at cycle 6
addi x2, x0, 7        .  .  F  D  X  M  W  .  .    <- still executes, writes x2=7
addi x3, x0, 9        .  .  .  F  D  X  M  W  .    <- still executes, writes x3=9
ebreak                .  .  .  .  F  D  X  M  W
```

`ex_trap` suppresses the redirect, the dmem request, and the RF write for the
*trapping* instruction only — `flush_front` does not include it (`hart.v:501`).
Confirmed on a real trace that `x2` and `x3` are genuinely written after the TRAP
retires. For the course's trace-diff harness this is benign, since the run ends at
the first trap, but it is not architecturally correct precise-exception behavior.
See section 5.

### 3.16 Loop steady state

```
                      12 13 14 15 16 17 18 19 ...
add  x1, x1, x2       F  D  X  M  W  .  .  F
addi x2, x2, 1        .  F  D  X  M  W  .  .
blt  x2, x3, LOOP     .  .  F  D  D  D  X  .     <- 2 stalls on x2, redirect at 18
(fall-through)        .  .  .  F  F  F  D  .     <- KILLED
```

7 cycles per iteration for 3 instructions = **CPI 2.33 steady state**: 3 useful +
2 stall (the `addi` -> `blt` dependency) + 2 flush (taken branch). The course
testbench measured the whole program at **CPI 2.1875** (35 cycles / 16
instructions), with a functionally correct result.

---

## 4. Cost summary

| Situation | Lost cycles |
|---|---|
| RAW distance 1 (any producer type, including loads) | 2 |
| RAW distance 2 | 1 |
| RAW distance >= 3 | 0 |
| Not-taken branch | 0 |
| Taken branch / `jal` / `jalr` | 2 |
| Taken branch with operand at distance 1 | 4 |
| `jalr` with rs1 at distance 1 | 4 |
| Trap | 0 (no flush) |
| EBREAK | PC frozen, 2-cycle drain to retire |

---

## 5. Notes and known deviations

**Trap does not flush younger instructions.** An illegal instruction retires with
`trap=1`, but the instructions behind it still execute and commit register
writes. Benign against the Project 4 harness (which stops at the first trap), but
it is not precise-exception behavior and is an accuracy risk if a grading harness
keeps running past a trap.

**`BYPASS_EN(1)` deviates from the template's suggested Project 4 setting.**
`rf.v`'s own comment says to set it to 0 for Projects 3 and 4 and enable it in
Project 5. This design enables it early, and `hazard_detection.v`'s omission of
the WB stage depends on that. The combination is self-consistent and correct, and
it saves a cycle on every distance-1 and distance-3 dependency — but it is a
deliberate deviation worth knowing about.

**`jal` redirects from EX** even though its target is a pure `pc + immediate`,
both available in ID. Resolving unconditional jumps in ID would recover a cycle
per `jal` for free.

---

## 6. Implications for Project 5

Project 5 requires EX-EX forwarding, MEM-EX forwarding, and predict-not-taken
branches. Mapping those onto this design:

| Distance | Producer is in... | Mechanism |
|---|---|---|
| 1 | MEM | **EX-EX forward** — new mux, source `ex_mem_result` |
| 2 | WB | **MEM-EX forward** — new mux, source `rd_wdata` |
| 3 | WB during consumer's *ID* | RF write-port bypass — **already present** |

Predict-not-taken is **already implemented** (section 3.8): the front end runs
the fall-through path speculatively and only a taken outcome flushes.

`hazard_detection.v` must be gutted rather than extended — it currently stalls on
exactly the two cases that forwarding will cover. The only interlock that should
survive is load-use.

Three traps to avoid when adding the muxes:

1. **Forward before the EX/MEM register, not just into the ALU.** The ID-read
   operands are latched and carried all the way down (`hart.v:434` -> `:533` ->
   `:628` -> `o_retire_rs1_rdata`). The stall currently makes "what the RF
   returned in ID" and "what the instruction used" identical; with forwarding they
   diverge, and the retire trace would report stale operand values.
2. **Stores would write stale data** for the same reason: `store_data`
   (`hart.v:575`) reads `ex_mem_rs2_rdata`. That is a correctness bug, not just a
   trace mismatch.
3. **There are four consumers of the operands, not one:** `ex_alu_op2`
   (`hart.v:457`), the ALU `i_op1` (`hart.v:464`), and the two EX/MEM latches
   (`hart.v:533-534`). The branch comparison and the `jalr` target both come
   through the ALU, so fixing `i_op1` / `op2` covers them — but missing the
   latches reintroduces traps 1 and 2.

Expected payoff: forwarding removes the stall half of the two 4-cycle worst cases,
leaving only the 2-cycle flush. The loop in section 3.16 goes from 7 cycles per
iteration to 5 — **CPI 2.33 -> 1.67**.

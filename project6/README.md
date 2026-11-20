# Project 5: Forwarding and Branch Prediction (built on Project 4 final)

This folder starts from an **unchanged copy of `project4_final/`** (commit
`7317af4`). Commit `586592d` then adds operand forwarding. For measured timing
grids that compare Project 4 and Project 5 side by side, see
[PIPELINE.md](PIPELINE.md). This README covers **exactly what changed and why**.

| File | Changed from Project 4 final? |
|---|---|
| [hart.v](hart.v) | **Yes**: forwarding muxes, two new ID/EX bits, EX/MEM latches forwarded operands, hazard unit rewired |
| [hazard_detection.v](hazard_detection.v) | **Rewritten**: now detects load-use only |
| `alu.v`, `rf.v`, `imm.v`, `inst_decode.v` | No |
| `schematic.pdf`, `rv32i_pipeline.drawio` | Updated for Project 5 (check that it shows both forwarding paths) |

The Project 5 requirements were:
- EX-EX forwarding,
- MEM-EX forwarding,
- branches predicted not taken,
- an updated schematic.

---

## 1. The problem with Project 4

Project 4 had no forwarding. A result could only reach a later instruction
through the register file, after the producer reached WB. So any instruction
that needed a result from 1 or 2 slots ahead had to wait in ID:

| Distance | Where the producer is when the consumer reaches EX | P4 cost |
|---|---|---|
| 1 | MEM | 2 bubbles |
| 2 | WB | 1 bubble |
| ≥ 3 | already written | 0 (RF bypass) |

In both of the first two rows, the value **already exists inside the
pipeline**: in EX/MEM or in MEM/WB. Forwarding sends it directly to the
consumer in EX instead of waiting for it to reach the register file.

---

## 2. Changes and the reason for each

### 2.1 Two forwarding paths into EX: EX-EX and MEM-EX

**What** ([hart.v:485-509](hart.v#L485-L509)):

```verilog
ex_rs1_fwd = ex_ex_fwd_rs1  ? ex_mem_result :   // producer 1 ahead (in MEM)
             mem_ex_fwd_rs1 ? rd_wdata      :   // producer 2 ahead (in WB)
                              id_ex_rs1_rdata;  // no forward: value read in ID
// same for rs2
```

- **EX-EX** source: `ex_mem_result`. This is the producer's finished EX result
  (ALU result, `pc+4`, `lui` immediate, or `auipc` value), now held in EX/MEM.
- **MEM-EX** source: `rd_wdata`. This is the exact value WB is writing to the
  RF. For a load, it is already the aligned and extended loaded data.

**Why:** These two paths remove the 2-bubble and 1-bubble stalls for every
non-load producer.

### 2.2 The rules for when a forward is allowed

**What:** A producer can forward only if it is valid, has `wen` set, has
`rd != x0`, and is not trapping or halting (`ex_mem_fwd_valid`,
`mem_wb_fwd_valid`). EX-EX also requires the producer to **not** be a load
(`!ex_mem_mem_read`).

**Why each part:**
- `valid` / `wen` / `!trap` / `!halt`: forward only values that will really be
  written to the RF. A bubble, a store, a branch, or a trapping instruction must
  not supply a value.
- `rd != x0`: `x0` is always zero. Forwarding a value written to `x0` would be
  wrong.
- `!ex_mem_mem_read`: for a load in MEM, `ex_mem_result` holds the **address**,
  not the data. The loaded value is not available in time, so this case is
  handled by a stall instead (2.5).

### 2.3 Priority: EX-EX wins over MEM-EX

**What:** In the mux, the EX-EX check comes first.

**Why:** If both stages write the same register, as in
`addi x1,..; addi x1,..; add x2,x1,..`, the instruction in MEM is the **younger**
producer. It holds the value the program should see.

### 2.4 New ID/EX bits: `id_ex_reads_rs1`, `id_ex_reads_rs2`

**What:** The `id_reads_rs1/rs2` flags already computed in ID are now latched
into ID/EX ([hart.v:473](hart.v#L473)), and each forwarding comparator checks
them.

**Why:** U-type (`lui`, `auipc`) and J-type (`jal`) instructions keep immediate
bits where `rs1`/`rs2` would be. Without this check, an immediate that happens
to equal a producer's `rd` would trigger a false forward and corrupt the
operand. (For `lui`/`auipc`/`jal` the operand happens to be unused, but this
gating makes the rule clear and safe.)

### 2.5 `hazard_detection.v` reduced to a 1-cycle load-use interlock

**What:**
- Removed the three MEM-stage inputs (`i_mem_valid`, `i_mem_wen`, `i_mem_rd`).
- Added `i_ex_mem_read`.
- The unit now stalls **only** when the instruction in EX is a load that writes
  a real register that the instruction in ID reads.
- The now-unused `mem_writes_rd` wire was removed from `hart.v`.

**Why:** Forwarding now covers every other dependency. If the old unit had been
kept, it would still stall on the exact cases forwarding solves, and we would
gain nothing. The one case forwarding cannot cover is a load directly before
its consumer:

```
                1  2  3  4  5
lw   x1,0(x0)   F  D  X  M  W     data exists only at the end of M (cycle 4)
add  x2,x1,x1   .  F  D  D  X     stall once at cycle 3; at cycle 5 the load
                                  is in WB and MEM-EX forwards rd_wdata
```

**One** stall cycle is exactly enough. Stalling again while the load is in MEM
would waste a cycle. The cost goes from 2 bubbles to 1.

### 2.6 EX/MEM latches the *forwarded* operands, not the ID read values

**What** ([hart.v:590-591](hart.v#L590-L591)):

```verilog
ex_mem_rs1_rdata <= ex_rs1_fwd;   // was id_ex_rs1_rdata
ex_mem_rs2_rdata <= ex_rs2_fwd;   // was id_ex_rs2_rdata
```

**Why:** This is the easiest change to miss, and it matters for two reasons:
1. **Store correctness.** `store_data` in MEM builds the stored word from
   `ex_mem_rs2_rdata`. In Project 4, the stall guaranteed that value was
   current. With forwarding, the ID-stage value can be stale. Without this
   change, `addi x1,x0,5; sw x1,0(x0)` would store the **old** x1.
2. **Retire trace.** `o_retire_rs1_rdata/rs2_rdata` come from these same
   latches. The trace has to show the operand the instruction actually used.

Because the ALU's `i_op1` and `ex_alu_op2` both use the forwarded values,
everything downstream of the ALU gets the correct operands too: branch
comparison, `jalr` target, load/store address.

### 2.7 Branch prediction: predict-not-taken (no code change needed)

**What:** Nothing changed. Project 4 already fetches `pc+4` after a branch. A
branch resolves in EX. If taken, `ex_redirect` loads the target and
`flush_front` kills the two wrong-path instructions.

**Why no change:** This already meets the predict-not-taken requirement:
- a not-taken branch costs 0 cycles,
- a taken branch costs 2.

Forwarding still makes branches faster. A branch whose operand comes from the
instruction just before it used to cost 4 cycles (2 stall + 2 flush). Now it
costs 2 (flush only), because EX-EX feeds the comparison.

---

## 3. Results

| Situation | Project 4 | Project 5 |
|---|---|---|
| RAW distance 1, ALU producer | 2 | **0** |
| RAW distance 1, load producer | 2 | **1** |
| RAW distance 2 | 1 | **0** |
| RAW distance ≥ 3 | 0 | 0 |
| Store-data dependency, ALU producer | 2 | **0** |
| Taken branch / `jal` | 2 | 2 |
| Branch / `jalr` with operand at distance 1 | 4 | **2** |
| Branch with operand from a load at distance 1 | 4 | **3** |

| Program | P4 CPI | P5 CPI |
|---|---|---|
| `hazards.asm` | 1.90 (137 cycles) | **1.38** (99 cycles) |
| 4-iteration loop | 2.19 | **1.63** |
| 5-deep dependency chain | 3.00 | **1.67** |
| No hazards (control) | 1.80 | 1.80 |

Verification (details in PIPELINE.md §6): the Project 4 and Project 5 retire
traces are byte-identical on 21 programs. That shows forwarding changed only the
timing, not the results. The Project 5 traces also match the Project 3
single-cycle reference on 18/18 programs.

## 4. Likely code-review questions

- **Why is `rd_wdata` the MEM-EX source and not `mem_wb_result`?** Because
  `rd_wdata` already selects between load data and the ALU result. So a load in
  WB forwards its loaded value.
- **Why can't a load use EX-EX?** In MEM, `ex_mem_result` holds the address,
  not the data. So we stall once and use MEM-EX.
- **Is the RF bypass still needed?** Yes. Distance 3 means the consumer is in
  **ID**, not EX, when the producer is in WB. Forwarding only feeds EX. Setting
  `BYPASS_EN=0` breaks distance-3 dependencies (this was verified).
- **Why EX-EX before MEM-EX?** The instruction in MEM is the younger producer,
  so its value is the one the program should see.
- **Why change the EX/MEM latches?** For store data and the retire trace (2.6).
- **What is still not optimal?**
  - `jal` could be resolved in ID, saving 1 cycle.
  - Traps still do not flush younger instructions.
  - Load-use could be 0 cycles by forwarding `read_data` directly, since dmem is
    combinational. That would make a long combinational path.

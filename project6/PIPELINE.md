# Project 6 Pipeline Timing: Multi-Cycle Memory

Living document. It records what is done, what is not started, and the measured timing of the Project 6 hart.

The baseline is the Project 5 hart, copied unchanged into `project6/`. The Project 5 grids are in `project5/PIPELINE.md`. For what changed in the code and why, see [README.md](README.md).

---

## 1. Status

| # | Item | Status | Notes |
|---|---|---|---|
| 1 | Fetch from the multi-cycle imem | DONE | Commit `a559456`, README §2.2 |
| 2 | dmem handshake and MEM stall | DONE | Commit `08c3420`, README §2.3 to §2.7 |
| 3 | Verification against Project 5 traces | DONE | 1056 of 1056 runs pass, README §4 |
| 4 | Cache schematic for Project 7 | NOT STARTED | Required for Project 6 |
| 5 | Update `rv32i_pipeline.drawio` and `schematic.pdf` | NOT STARTED | Show the fetch buffer, `if_drop`, and `mem_stall` |
| 6 | Optional: more than one fetch in flight | NOT STARTED | §7 |
| 7 | Optional: send the target request on the redirect cycle | NOT STARTED | §7 |
| 8 | Optional: let an empty IF/ID take a word during a MEM stall | NOT STARTED | §7 |

---

## 2. What changed in the timing

In Project 5, imem and dmem answer in the same cycle. In Project 6, each request takes `LATENCY` cycles, and the memory accepts a new request only every `INTERVAL` cycles.

The hart keeps one imem request in flight. So:
- one instruction enters the pipeline about every imem `LATENCY` cycles,
- a load holds MEM for dmem `LATENCY + 1` cycles,
- a store holds MEM for 1 cycle if dmem is `ready`,
- a taken branch or `jal` must wait for the wrong-path word to come back before it can send the target request.

Because instructions are far apart, a producer has always written the register file before its consumer reads it. At imem `LATENCY` 3 or more, the EX-EX and MEM-EX forwards and the load-use stall never fire (README §3).

---

## 3. FDXMW grids

All grids are measured on this build with `LATENCY = 4` and `INTERVAL = 2` (the `tb.v` default). A tracer samples the PC in each stage 1 ns after each rising clock edge. Cycle 1 is the first cycle after reset, when the request for PC 0 goes out.

Legend:
- `F`: the imem request is in flight, or the word waits in the fetch buffer. The first `F` is the cycle the request goes out.
- `f`: a request in flight that a redirect dropped. Its word is discarded.
- `D X M W`: stage. A repeated letter means that the instruction is held in that stage.
- `.`: not in the pipeline.

### 3.1 Straight-line code: 4 cycles per instruction

```
                1  2  3  4  5  6  7  8  9  10 11 12 13 14 15 16 17 18 19 20 21
addi x1, x0, 1  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .
addi x2, x0, 2  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .
addi x3, x0, 3  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .
ebreak          .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W
```

Each request goes out, and its word comes back 4 cycles later. The next request goes out in the same cycle as the word comes back. In Project 5, these 4 instructions take 8 cycles. Now they take 21.

### 3.2 Store, then load, then a consumer of the load

```
                  1  2  3  4  5  6  7  8  9  10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28
addi x1, x0, 5    F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
sw x1, 0x200(x0)  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
lw x2, 0x200(x0)  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  M  M  M  M  W  .  .  .  .  .  .  .
add x3, x2, x2    .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  F  F  F  D  X  M  W  .  .  .  .
ebreak            .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W
```

- The `sw` is in MEM for 1 cycle (12). dmem is `ready`, so it accepts the store, and the store is done.
- The `lw` sends its request in cycle 16, and `valid` comes in cycle 20. So it holds MEM for 5 cycles.
- The `add` word comes back in cycle 17. IF/ID holds during the MEM stall, so the word waits in the fetch buffer until cycle 20.
- The `add` is in D in cycle 21, and the `lw` is in W. The register file bypass gives `x2` to the `add`. There is no forwarding and no load-use stall.

### 3.3 Two loads in a row

```
                  1  2  3  4  5  6  7  8  9  10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35
sw x0, 0x200(x0)  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
lw x1, 0x200(x0)  .  .  .  .  F  F  F  F  F  D  X  M  M  M  M  M  W  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
lw x2, 0x200(x0)  .  .  .  .  .  .  .  .  F  F  F  F  F  F  F  F  D  X  M  M  M  M  M  W  .  .  .  .  .  .  .  .  .  .  .
addi x3, x0, 3    .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .
addi x4, x0, 4    .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .
ebreak            .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W
```

Each load costs 7 cycles, not 4. The word behind a load waits in the buffer while the load holds MEM. The next request goes out only when the buffer is empty.

### 3.4 Taken branch: the wrong-path fetch is dropped

```
                      1  2  3  4  5  6  7  8  9  10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25
addi x5, x0, 0        F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
beq x0, x0, TGT       .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .
addi x6, x0, 66       .  .  .  .  .  .  .  .  F  F  F  f  f  .  .  .  .  .  .  .  .  .  .  .  .    KILLED
addi x7, x0, 77       .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
TGT: addi x8, x0, 88  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .
ebreak                .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W
```

- The request for `addi x6` goes out in cycle 9.
- The `beq` is in X in cycle 11 and redirects. The `addi x6` request is still in flight, so `if_drop` is set (`f`).
- The dropped word comes back in cycle 13. The target request goes out in the same cycle.
- The `beq` is in X in cycle 11 and the target is in X in cycle 19. That is 8 cycles. A not-taken branch needs 4 (§3.5). In Project 5, a taken branch costs 3 cycles X to X.

`addi x7` is never fetched. It has no row marks.

### 3.5 Not-taken branch: no extra cost

```
                 1  2  3  4  5  6  7  8  9  10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25
addi x5, x0, 0   F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
bne x0, x0, TGT  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .
addi x6, x0, 66  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .
addi x7, x0, 77  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .
TGT: ebreak      .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W
```

Predict-not-taken still works. The fall-through fetch is already in flight, so a not-taken branch costs the same as any other instruction.

### 3.6 `jal`: same cost as a taken branch

```
                      1  2  3  4  5  6  7  8  9  10 11 12 13 14 15 16 17 18 19 20 21
jal x1, TGT           F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .
addi x6, x0, 66       .  .  .  .  F  F  F  f  f  .  .  .  .  .  .  .  .  .  .  .  .    KILLED
addi x7, x0, 77       .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
TGT: addi x8, x0, 88  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .
ebreak                .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W
```

The `jal` is in X in cycle 7 and the target is in X in cycle 15. That is 8 cycles, the same as §3.4.

### 3.7 Load, then a taken branch on the loaded value

```
                      1  2  3  4  5  6  7  8  9  10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32
sw x0, 0x200(x0)      F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
lw x1, 0x200(x0)      .  .  .  .  F  F  F  F  F  D  X  M  M  M  M  M  W  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
beq x1, x0, TGT       .  .  .  .  .  .  .  .  F  F  F  F  F  F  F  F  D  X  M  W  .  .  .  .  .  .  .  .  .  .  .  .
addi x6, x0, 66       .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  f  f  .  .  .  .  .  .  .  .  .  .  .  .    KILLED
addi x7, x0, 77       .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .
TGT: addi x8, x0, 88  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W  .  .  .  .
ebreak                .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  .  F  F  F  F  F  D  X  M  W
```

This is the worst case in these grids. The `beq` waits in the buffer while the `lw` holds MEM. The `beq` reads `x1` through the register file bypass in cycle 17, so there is no load-use stall. Then the taken branch pays the drop cost of §3.4. From the `lw` in X (cycle 11) to the target in X (cycle 26) is 15 cycles. In Project 5, it is 5.

---

## 4. Measured cost summary

Cycles from an instruction's X to the next useful instruction's X. `LATENCY = 4`, `INTERVAL = 2`. The Project 5 numbers come from the `project5/PIPELINE.md` grids.

| Situation | Project 5 | Project 6 | Grid |
|---|---|---|---|
| ALU instruction | 1 | 4 | 3.1 |
| Store | 1 | 4 | 3.2 |
| Load, next instruction independent | 1 | 7 | 3.3 |
| Load, next instruction uses it | 2 | 7 | 3.2 |
| Not-taken branch | 1 | 4 | 3.5 |
| Taken branch | 3 | 8 | 3.4 |
| `jal` | 3 | 8 | 3.6 |
| Load, then taken branch on the loaded value (load X to target X) | 5 | 15 | 3.7 |

### CPI on whole programs

| Program | Retired | P5 cycles | P5 CPI | P6 cycles | P6 CPI |
|---|---|---|---|---|---|
| `01add` | 121 | 125 | 1.03 | 489 | 4.04 |
| `09sll` | 149 | 155 | 1.04 | 605 | 4.06 |
| All 21 basic tests | 1880 | 2004 | 1.07 | 7720 | 4.11 |
| `exhaustive_nobranch` | 43 | 47 | 1.09 | 198 | 4.60 |
| `06memory` | 47 | 63 | 1.34 | 232 | 4.94 |
| `factorial_5` | 137 | 207 | 1.51 | 718 | 5.24 |
| `sort` | 1914 | 2800 | 1.46 | 10185 | 5.32 |
| `factorial_2` | 50 | 78 | 1.56 | 268 | 5.36 |

Programs with more loads and taken branches have a higher CPI. This agrees with the table above.

---

## 5. Timing sweep and the 40000-cycle limit

`tb.v` stops a program after 40000 cycles. `sort` is the longest course program (1914 instructions). Cycles for `sort`, with the same values on imem and dmem:

| `LATENCY` | `INTERVAL` | `sort` cycles |
|---|---|---|
| 2 | 1 | 5539 |
| 3 | 3 | 7925 |
| 4 | 2 | 10185 |
| 5 | 5 | 12445 |
| 8 | 3 | 19225 |
| 13 | 4 | 30525 |
| 16 | 16 | 37305 |

The cycles go up by about 2260 for each step of `LATENCY`. Above `LATENCY` 16, `sort` can go past 40000 and time out. More fetches in flight (§7) would fix this.

---

## 6. Verification

See README §4 for the full table. In short:
- The Project 6 retire traces are identical to the Project 5 traces on 44 programs at 24 memory timings (1056 runs).
- A memory-rule checker found 0 violations.
- Six of eight parts that we broke on purpose make tests fail. The other two are explained in README §4.
- `ece552 validate -w *.v` passes.

The tracer, the test programs, and the testbench copies are not in `project6/`. This folder holds submission sources only.

---

## 7. Possible improvements, not scheduled

Project 7 adds caches. A cache hit gives zero-latency memory, so these items are less important after Project 7. Do them only if Project 6 performance matters.

**More than one fetch in flight.** The memory accepts a new request every `INTERVAL` cycles, but the hart waits for each word. With a small queue of requests in flight, straight-line code could run near one instruction per `INTERVAL` cycles, not per `LATENCY`. This needs a buffer entry for each request in flight and a drop count, not a drop flag.

**Send the target request on the redirect cycle.** In §3.4, the target request waits 2 cycles for the dropped word. With a drop count, the hart can send the target request right away (if imem is `ready`).

**Let an empty IF/ID take a word during a MEM stall.** In §3.2, the `add` word waits in the buffer even though IF/ID is empty. If IF/ID takes it, the buffer is free earlier, and the next request goes out earlier.

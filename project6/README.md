# Project 6: Multi-Cycle Memory (built on Project 5)

This folder starts as an **unchanged copy of `project5/`** (commit `915d184`). Two commits then make the hart work with a memory that takes many cycles:

| Commit | Change |
|---|---|
| `a559456` | Add multi-cycle imem fetch |
| `08c3420` | Add dmem stall |
| `6cbbeba` | Shorten comments (no logic change) |

To see all Project 6 changes: `git diff 915d184 -- project6/hart.v`. For measured FDXMW grids, see [PIPELINE.md](PIPELINE.md).

| File | Changed from Project 5? |
|---|---|
| [hart.v](hart.v) | **Yes**: new ports, fetch unit, dmem handshake, MEM stall |
| `hazard_detection.v`, `alu.v`, `rf.v`, `imm.v`, `inst_decode.v` | No |
| `schematic.pdf`, `rv32i_pipeline.drawio` | Not yet. They still show Project 5. |
| `tb_memory.v` | Not in this folder. Do not submit it. |

The Project 6 requirements are:
- make the hart work with the multi-cycle imem and dmem (`tb_memory.v`),
- make a schematic of the cache for Project 7 (not started).

---

## 1. The new memory

Both imem and dmem are now `tb_memory.v`. It has these signals:

| Signal | Meaning |
|---|---|
| `ready` | The memory accepts a request in this cycle. After a request, `ready` is low for `INTERVAL - 1` cycles. |
| `ren` / `wen` | Send a request. Only send it when `ready` is high. |
| `valid` | Read data is on `rdata`. It comes exactly `LATENCY` cycles after the request. Requests finish in order. |

Important facts:
- `valid` is **only for reads**. `tb_memory.v` has `o_wdone` for writes, but `tb.v` does not connect it to the hart. The hart interface comment says that `valid` also marks a finished write. The real memory does not do this.
- The memory cannot hold a response. If the hart cannot take a word in the cycle it comes, the hart must store it.
- `tb.v` uses `LATENCY = 4` and `INTERVAL = 2`. Grading can use other values. `LATENCY = 1` does not work in `tb_memory.v` (see its FIXME).

---

## 2. Changes and the reason for each

### 2.1 New ports

**What:** The port list is copied from the Project 6 starter `hart.v`. New ports: `i_imem_ready`, `o_imem_ren`, `i_imem_valid`, `i_dmem_ready`, `i_dmem_valid`.

### 2.2 Fetch: one request in flight

**What** ([hart.v:163-169](hart.v#L163-L169), [hart.v:337-422](hart.v#L337-L422)):

| Register | Meaning |
|---|---|
| `pc` | Address of the next imem request. |
| `if_req_pc` | Address of the request in flight. This is the PC of the word that comes back. |
| `if_pending` | A request is in flight. |
| `if_drop` | The request in flight is on a path that a redirect abandoned. Its word is discarded. |
| `if_buf_valid`, `if_buf_inst` | One-entry fetch buffer. It holds a word that ID could not take. |

The rules:
- Send a request when imem is `ready`, the last request is done (or finishes in this cycle), the buffer will be empty after this cycle, and there is no flush in this cycle.
- A word that arrives goes into IF/ID. If IF/ID holds (load-use stall or MEM stall), the word goes into the buffer.
- A cycle with no word puts a bubble into IF/ID.
- On a redirect, `pc` gets the target. If a request is still in flight, `if_drop` is set. The target request goes out when the dropped word returns.

**Why:**
- The buffer is necessary because the memory cannot hold a word.
- One request in flight keeps the buffer at one entry. It also has the same shape as the Project 7 cache: send a request, then stall until the data comes.
- No request goes out on a flush cycle, because `pc` is about to change. That address is on the wrong path.

**Cost:** about one instruction per imem `LATENCY` cycles (or `INTERVAL`, if it is larger).

### 2.3 dmem handshake

**What** ([hart.v:730-745](hart.v#L730-L745)):
- **Load:** send the request one time, when dmem is `ready`. `mem_issued` records that it went out. MEM stalls until `valid`.
- **Store:** the store is done when dmem accepts it (`ready` is high). MEM does not wait for `valid`.

**Why:**
- dmem never sends `valid` for a write. If a store waits for `valid`, the hart stops forever.
- dmem finishes requests in order. So a later load always sees the store.
- Only one load is in flight at a time. So each `valid` belongs to the load in MEM.

### 2.4 A MEM stall freezes the pipeline

**What** ([hart.v:337-338](hart.v#L337-L338), [hart.v:698-699](hart.v#L698-L699), [hart.v:815-818](hart.v#L815-L818)): When `mem_stall` is high, IF/ID, ID/EX, and EX/MEM hold, and WB gets a bubble. Fetch continues: a word in flight goes into the buffer.

**Why:** The instruction in MEM has not finished. Older instructions can retire. Younger instructions must wait. Because EX/MEM holds, the address, mask, and write data stay constant while MEM waits. The Project 7 cache needs this.

### 2.5 Redirect and halt fire when the instruction leaves EX

**What** ([hart.v:670-673](hart.v#L670-L673)): `ex_redirect` and `ex_stop` include `!mem_stall`.

**Why:** During a MEM stall, a branch waits in EX. Without the gate, it flushes again and again on each stall cycle. Tests show that both forms give the same results. The gated form is easier to read.

### 2.6 The retire record uses `mem_load` / `mem_store`

**What** ([hart.v:836-838](hart.v#L836-L838)): `mem_wb_dmem_ren` and `mem_wb_dmem_wen` latch `mem_load` and `mem_store`, not `o_dmem_ren` and `o_dmem_wen`.

**Why:** `o_dmem_ren` is high only in the cycle the load is sent, not in the cycle the load finishes. With `o_dmem_ren`, loads lose their `l[...]` field in the retire trace.

### 2.7 A frozen EX keeps its forwarded operands

**What** ([hart.v:530-534](hart.v#L530-L534)): During a MEM stall, ID/EX latches `ex_rs1_fwd` and `ex_rs2_fwd`.

**Why:** A producer can be in WB in the first stall cycle. It then retires, and WB becomes a bubble. The copy in ID/EX was read before the producer wrote back, so it is old. Without this, the consumer uses the old value.

**Note:** With one request in flight, Project 6 cannot make this case. A monitor found it 0 times in 352 runs. It is for Project 7: cache hits make fetch fast, and then the case is real.

---

## 3. Results

Measured with `LATENCY = 4`, `INTERVAL = 2` (the `tb.v` default). Project 5 numbers use the old zero-latency testbench.

| Program | Retired | P5 cycles | P5 CPI | P6 cycles | P6 CPI |
|---|---|---|---|---|---|
| All 21 basic tests | 1880 | 2004 | 1.07 | 7720 | **4.11** |
| `06memory` | 47 | 63 | 1.34 | 232 | **4.94** |
| `factorial_5` | 137 | 207 | 1.51 | 718 | **5.24** |
| `sort` | 1914 | 2800 | 1.46 | 10185 | **5.32** |

The CPI is about 4 because each fetch takes 4 cycles. Loads and taken branches add more (see PIPELINE.md §4).

The Project 5 optimizations do not help at this latency. Instructions are 4 cycles apart, so a producer has always written the register file before its consumer reads it:

| Event, all 44 test programs | P5 | P6 |
|---|---|---|
| EX-EX forward used | 8111 | **0** |
| MEM-EX forward used | 3168 | **0** |
| Load-use stall | 323 | **0** |

At imem `LATENCY = 2`, instructions are only 2 cycles apart. Then MEM-EX forwarding (8418 times) and the load-use stall (195 times) are used again. At imem `LATENCY` 3 or more, all three counts are 0.

**Cycle limit:** `tb.v` stops a program after 40000 cycles. `sort` is the longest program. It needs 37305 cycles at `LATENCY = 16` on both memories. Above about 16, `sort` can time out. See PIPELINE.md §5.

---

## 4. Verification

| Check | Result |
|---|---|
| Method | Run each program on the Project 5 hart with the old zero-latency testbench. That trace is the reference. Run the same program on the Project 6 hart with `tb_memory.v`. The retire traces must be identical, line for line. |
| Programs | 44: the 25 course tests, 3 directed hazard tests, 16 random programs |
| Memory timings | 24: `LATENCY` 2 to 16, `INTERVAL` 1 to 16, imem and dmem set differently in some |
| Runs | **1056 of 1056 pass** |
| Memory rules | A checker in the testbench looks for a request when not `ready`, `ren` and `wen` together, and bad addresses. 0 found. |
| `ece552 validate -w *.v` | Pass |

We also broke each new part of the design on purpose. Then we ran the tests again (`LATENCY = 4`, `INTERVAL = 2`, 43 programs). A good test suite must fail:

| Part broken on purpose | Programs that fail | Result |
|---|---|---|
| Retire record uses `o_dmem_ren` | 23 | Caught |
| No fetch buffer | 23 | Caught |
| No buffer check before a request | 23 | Caught |
| EX/MEM does not hold during a MEM stall | 23 | Caught |
| A store waits for `valid` | 23 (hart stops) | Caught |
| A redirected word is not dropped | 36 | Caught |
| Redirect not gated by `mem_stall` | 0 | Both forms are correct (§2.5) |
| No operand capture in a frozen EX | 0 | Cannot occur in Project 6 (§2.7) |

No test files are in `project6/`. This folder holds submission sources only.

---

## 5. Likely code-review questions

- **Why do stores not wait for `valid`?** dmem sends `valid` only for reads. In-order completion makes sure that a later load sees the store.
- **Why only one fetch in flight?** It is simple. The buffer needs only one entry. It also has the same shape as the Project 7 cache interface.
- **Why is there a fetch buffer?** The memory cannot hold a word. When ID stalls, the word that comes in that cycle must go somewhere.
- **What happens to a fetch in flight on a taken branch?** `if_drop` marks it. Its word is discarded when it comes back. Then the target request goes out.
- **Why keep forwarding and the load-use interlock if they never fire?** They fire when imem `LATENCY` is 2. In Project 7, cache hits make them important again.
- **What is still not optimal?**
  - Only one fetch in flight. More requests in flight could bring CPI close to `INTERVAL`.
  - A taken branch waits for the dropped word before it sends the target request. This loses about 2 cycles.
  - During a MEM stall, IF/ID does not take a word, even when it is empty. So a word waits in the buffer.

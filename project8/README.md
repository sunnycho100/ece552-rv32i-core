# Project 8: Victim Cache and Next-Line Prefetch (built on Project 7)

This folder starts from an **unchanged copy of `Project7/`** (the Gradescope submission). Only `cache.v` changes. This README covers **what changed, why, and the measured cycle counts**.

| File | Changed from Project 7? |
|---|---|
| [cache.v](cache.v) | **Yes**: 8-line shared buffer for victim and prefetched lines, new state `WAIT_PF`, two enable parameters |
| `hart.v`, `alu.v`, `rf.v`, `imm.v`, `inst_decode.v`, `hazard_detection.v` | No |

Both optimizations are behind parameters, so each one can be measured alone:

| Parameter | Default | Effect |
|---|---|---|
| `VICTIM` | 1 | Keep lines evicted from the main cache in the line buffer |
| `PREFETCH` | 1 | When line X enters the main cache, fetch line X+1 into the line buffer |

The line buffer has a fixed size of 8 lines (limit: 16 extra lines per cache).

With `VICTIM = 0` and `PREFETCH = 0`, the cache has the same cycle count as Project 7 on every test.

**To switch versions for Gradescope**, change the two defaults at the top of `cache.v` before upload: `VICTIM = 0, PREFETCH = 0` gives the Project 7 behavior, and `1, 1` gives the full Project 8 cache. No other file changes.

---

## 1. Starting point: the Project 7 cache

1 KB, 2-way set-associative, NMRU replacement, 16-byte lines, write-through, write-allocate, with a 2-entry store FIFO. Every miss is a full 4-word refill: about 12 cycles at memory LATENCY 4 / INTERVAL 2. On the course tests, CPI was about 3.8, mostly from I-cache cold misses.

## 2. What changed in `cache.v`

| # | Change | Why |
|---|--------|-----|
| 1 | New shared line buffer: 8 lines, fully associative, FIFO replacement (`buf_line`, `buf_data`, `buf_valid`, `buf_ptr`). A `generate` loop compares every entry (`buf_match`), and a fixed 8-to-3 encoder gives `buf_idx`. | One structure holds both victim lines and prefetched lines. A line is in the main cache or in the buffer, never in both. |
| 2 | **Victim insert:** when a miss starts a refill (`start_fetch`), the evicted line is copied into `buf[buf_ptr]`. | The cache is write-through, so every evicted line is clean. No write-back logic is necessary. |
| 3 | **Swap:** a main-cache miss that hits the buffer swaps the two lines in one clock (`swap`). A read goes back to IDLE. A write goes to MEM_WRITE to apply the store. | A buffer hit costs 1 busy cycle instead of a ~12-cycle refill. |
| 4 | **Next-line prefetch:** when line X enters the main cache (refill done or swap), `pf_req` is set for line X+1. The prefetch starts in IDLE. It is dropped if X+1 is already in the main cache or in the buffer. It reads 4 words into `buf[buf_ptr]` in the background (`pf_busy`, `pf_issued`, `pf_word`). The CPU is not stalled. | Sequential code and streaming data find the next line ready. |
| 5 | **Memory port priority:** queued store first, then prefetch read, then refill or direct store. A prefetch read waits until the store FIFO is empty. | Memory completes requests in order, so a prefetch never reads stale data. |
| 6 | New state **`WAIT_PF`**: a miss that comes while a prefetch is in flight waits. When the prefetch is done, the miss checks the buffer again (swap or refill). `write_allocate` now latches on every IDLE miss, because the hart drops `ren`/`wen` while the cache is busy. | Refill and prefetch responses never mix. A store can never hit a line that is being prefetched, because that store is a miss and waits. |
| 7 | The IDLE miss logic moved to shared signals `want`, `swap`, `start_fetch`, `fetch_ren`. | IDLE and WAIT_PF use the same decision. |

Unchanged: the 2-way NMRU main cache, the refill state (FETCH), the store FIFO, and the hart interface.

### FSM

| State | `o_busy` | Next state |
|---|---|---|
| IDLE | miss, or write hit with a full FIFO | miss + buffer hit → swap → IDLE (read) or MEM_WRITE (write); miss + buffer miss → FETCH; miss during prefetch → WAIT_PF; write hit with full FIFO → MEM_WRITE |
| WAIT_PF (new) | 1 | prefetch done → same decision as IDLE (swap or FETCH) |
| FETCH | 1 | refill done → IDLE (read) or MEM_WRITE (write) |
| MEM_WRITE | 1 | store accepted → IDLE |

## 3. Measured cycles

Memory LATENCY 4, INTERVAL 2. The course tests use 1 KB memories; `st_evict` and `st_random` use 64 KB data memory.

| Test | P7 | Victim only | I-prefetch only | D-prefetch only | I+D prefetch | **Victim + I+D prefetch** |
|------|---:|---:|---:|---:|---:|---:|
| 21 basic tests (sum) | 7226 | 7226 | 6301 | 7226 | 6301 | **6301 (−12.8%)** |
| exhaustive_nobranch | 192 | 192 | 156 | 182 | 152 | **152 (−20.8%)** |
| factorial_2 | 167 | 167 | 150 | 167 | 153 | **153 (−8.4%)** |
| factorial_5 | 287 | 287 | 270 | 287 | 273 | **273 (−4.9%)** |
| sort | 2516 | 2516 | 2460 | 2508 | 2460 | **2460 (−2.2%)** |
| st_evict | 5458 | 4834 | 5250 | 4739 | 4537 | **4314 (−21.0%)** |
| st_random | 23067 | 22917 | 23044 | 22928 | 22905 | **22905 (−0.7%)** |

### CPI before and after (Project 7 → Project 8, both features on)

The retired instruction count does not change (the retire traces are identical), so CPI falls by the same percentage as cycles.

| Test | Instructions | P7 cycles | P8 cycles | P7 CPI | P8 CPI | Change |
|---|---:|---:|---:|---:|---:|---:|
| 01add | 121 | 466 | 406 | 3.851 | 3.355 | −12.9% |
| 02addi | 100 | 379 | 331 | 3.790 | 3.310 | −12.7% |
| 03and | 62 | 242 | 212 | 3.903 | 3.419 | −12.4% |
| 04andi | 43 | 168 | 148 | 3.907 | 3.442 | −11.9% |
| 05lui | 25 | 106 | 94 | 4.240 | 3.760 | −11.3% |
| 06memory | 47 | 179 | 148 | 3.809 | 3.149 | −17.3% |
| 07or | 64 | 245 | 215 | 3.828 | 3.359 | −12.2% |
| 08ori | 37 | 152 | 133 | 4.108 | 3.595 | −12.5% |
| 09sll | 149 | 572 | 497 | 3.839 | 3.336 | −13.1% |
| 10slli | 90 | 347 | 303 | 3.856 | 3.367 | −12.7% |
| 11slt | 116 | 440 | 384 | 3.793 | 3.310 | −12.7% |
| 12slti | 86 | 332 | 290 | 3.860 | 3.372 | −12.7% |
| 13sltiu | 86 | 332 | 290 | 3.860 | 3.372 | −12.7% |
| 14sltu | 116 | 440 | 384 | 3.793 | 3.310 | −12.7% |
| 15sra | 168 | 635 | 553 | 3.780 | 3.292 | −12.9% |
| 16srai | 102 | 392 | 342 | 3.843 | 3.353 | −12.8% |
| 17srl | 162 | 617 | 537 | 3.809 | 3.315 | −13.0% |
| 18srli | 91 | 349 | 305 | 3.835 | 3.352 | −12.6% |
| 19sub | 114 | 437 | 381 | 3.833 | 3.342 | −12.8% |
| 20xor | 63 | 244 | 214 | 3.873 | 3.397 | −12.3% |
| 21xori | 38 | 152 | 134 | 4.000 | 3.526 | −11.8% |
| exhaustive_nobranch | 43 | 192 | 152 | 4.465 | 3.535 | −20.8% |
| factorial_2 | 50 | 167 | 153 | 3.340 | 3.060 | −8.4% |
| factorial_5 | 137 | 287 | 273 | 2.095 | 1.993 | −4.9% |
| sort | 1914 | 2516 | 2460 | 1.315 | 1.285 | −2.2% |
| st_evict | 2750 | 5458 | 4314 | 1.985 | 1.569 | −21.0% |
| st_random | 15901 | 23067 | 22905 | 1.451 | 1.440 | −0.7% |
| **21 basic tests (combined)** | 1880 | 7226 | 6301 | **3.844** | **3.352** | −12.8% |
| **All 27 programs (combined)** | 22675 | 38913 | 36558 | **1.716** | **1.612** | −6.1% |

"Combined" CPI is total cycles divided by total instructions. The all-27 figure is weighted by `st_random`, which is 70% of the instructions. It is our own test set, not the Gradescope benchmark.

Total cycles over all 27 programs at other memory timings (Project 7 → Project 8):

| LATENCY / INTERVAL | 2/2 | 3/2 | 4/4 | 5/2 | 6/3 | 8/4 |
|---|---:|---:|---:|---:|---:|---:|
| Project 7 | 36429 | 37671 | 46573 | 40155 | 45138 | 51541 |
| Project 8 | 34253 | 35399 | 44124 | 37719 | 42655 | 48966 |

### What the numbers show

- **I-cache prefetch gives most of the gain on the course tests.** Those programs are short and straight-line, so cold instruction misses dominate.
- **The victim cache has no effect on the course tests.** With 1 KB memories, the 1 KB 2-way cache never evicts a line. On `st_evict` (6 lines per set), the victim cache alone saves 11.4%.
- **D-cache prefetch has one small cost.** On factorial it adds 3 cycles: a demand miss sometimes waits for a prefetch that is still in flight. One possible fix is to cancel the prefetch on a demand miss, but that adds logic.

## 4. Verification

- `ece552 validate -w *.v` (the same rule checker Gradescope runs) passes with no messages. The code uses no `for` loops in `always` blocks and no `if`/`else` in combinational blocks.
- The retire traces of all 27 programs (21 basic tests, `sort`, `exhaustive_nobranch`, `factorial_2`, `factorial_5`, `st_evict`, `st_random`) are identical to Project 7 in every on/off configuration.
- The traces also match Project 7 at memory LATENCY/INTERVAL 2/2, 3/2, 4/4, 5/2, 6/3 and 8/4.
- The course `cache_tb.sv` returns the same data as the Project 7 cache for all ~400 accesses.
- `st_evict` and `st_random` are self-checking; both end with a0 = 1 (pass).

Simulator: Icarus Verilog (`iverilog -g2012`). The on/off configurations use `defparam` on `hart_tb.dut.icache` and `hart_tb.dut.dcache`, so the RTL is the same in every run.

## 5. Questions a TA may ask

**Q1. Why a victim cache and not a non-blocking cache?**
Our hart stalls whenever `o_busy` is high and keeps the request stable. A non-blocking cache (hit-under-miss) needs MSHRs and hart changes, because loads can then complete out of order with respect to the stall. A victim cache stays inside `cache.v` and keeps the hart interface the same.

**Q2. Victim caches usually write back dirty lines. Where is that logic?**
There is none, and none is necessary. The cache is write-through: every store goes to memory through the store FIFO. So every evicted line is clean, and moving it into the buffer only copies data that memory already has (or will have when the FIFO drains).

**Q3. Why does the victim cache give 0% on the course tests?**
The course testbench has 1 KB memories. With a 1 KB, 2-way cache, each set holds at most 2 different lines from that memory, so no line is ever evicted. The victim cache only acts on an eviction. On `st_evict` (6 lines per set, 64 KB memory) it saves 11.4% alone.

**Q4. Can a line be in the main cache and in the buffer at the same time?**
No. The buffer is exclusive:
- A victim enters the buffer only when it leaves the main cache.
- A swap moves the buffer line into the main cache and moves the evicted line into the same buffer slot.
- A prefetch is dropped at start if the line is already in the main cache (2-way tag check) or in the buffer.
- No line can enter the main cache while a prefetch is in flight, because every miss waits in `WAIT_PF`.

**Q5. What happens on a store to a line that is in the buffer?**
The store misses in the main cache and hits the buffer. The cache swaps the line into the main cache, then goes to MEM_WRITE, which applies the store exactly like a write hit. Stores never write the buffer directly.

**Q6. Can a prefetch read stale data from memory?**
No, for two reasons:
- A prefetch read is issued only when the store FIFO is empty. Memory completes requests in order, so every earlier store reaches memory before the prefetch read.
- A store to the line being prefetched cannot be accepted during the prefetch. That line is not in the main cache, so the store is a miss and waits in `WAIT_PF` until the prefetch is done.

**Q7. Why make a demand miss wait for the prefetch instead of cancelling it?**
Simplicity and safety. Memory responses come back in order, and reads already issued cannot be recalled. Cancelling would need logic to count and discard the remaining prefetch responses before the refill responses. Waiting avoids that. The cost is small: factorial gets 3 cycles slower with D-cache prefetch on.

**Q8. Does the buffer make a normal hit slower?**
No. `o_busy` is still `miss`, from the main-cache tag compare only. `buf_hit` only selects the next state. A buffer hit costs 1 busy cycle (the swap) instead of a ~12-cycle refill.

**Q9. How much extra storage is there? Is it within the limit?**
Each cache (I and D) adds 8 lines: 8 × 16 B = 128 B of data, plus 8 × 28-bit line addresses, 8 valid bits, a 3-bit pointer and about 35 bits of prefetch state. 8 lines is within the 16-extra-line limit. The lookup adds 8 × 28-bit comparators for the request, 8 more for the prefetch line, and 2 × 23-bit tag compares for the prefetch check.

**Q10. Why use FIFO replacement in the buffer, not LRU?**
With 8 entries, FIFO needs only a 3-bit pointer, and a line that hits in the buffer leaves it right away (swap). So LRU state would add logic for very little gain.

**Q11. Why does a swap also start a prefetch?**
In a stream, the line that hits in the buffer is usually a line that was prefetched. Starting the next prefetch on that hit keeps the stream going: line X+1 is used, so line X+2 is fetched.

**Q12. Why does I-cache prefetch not remove all instruction misses?**
A 4-word prefetch takes about 12 cycles at LATENCY 4 / INTERVAL 2. Straight-line code uses a 4-instruction line in about 4 cycles. So the next miss often comes while the prefetch is still in flight. The miss waits for it, but it still saves part of the refill time. Prefetching 2 lines ahead would hide more latency, at the cost of more logic.

**Q13. What if the prefetch address is past the end of memory?**
The prefetch reads those words into the buffer like any other line. The program never uses them, so they have no effect. In the testbench they read as `x` and are never returned to the hart.

**Q14. How did you verify correctness?**
- Retire traces of all 27 programs are identical to Project 7, in every on/off configuration.
- The traces also match at 6 different memory latency/interval settings, which changes the timing between the store FIFO, the prefetch and the refill.
- The course `cache_tb.sv` returns the same data as the Project 7 cache.
- With both features off, cycle counts equal Project 7 exactly.

**Q15. Why did D-cache prefetch make factorial slower?**
A demand miss came while a D-cache prefetch was in flight, and it waited for the prefetch to finish (see Q7). The prefetched line was not used soon enough to pay back that wait.

**Q16. What is the effect on Fmax and area?**
We did not measure it; we had no synthesis tool in this setup. The new logic is off the hit path (see Q8). The largest additions are the 16 × 28-bit comparators and the 4-word swap muxes per cache.

**Q17. Why does `write_allocate` now latch on every IDLE miss?**
The hart drops `ren`/`wen` after the first busy cycle. A miss can now wait in `WAIT_PF` before it refills or swaps, so the cache must remember whether the request was a read or a write from the first cycle.

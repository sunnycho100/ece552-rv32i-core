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
| `PB` | 3 | The line buffer has `1 << PB` = 8 lines (limit: 16 extra lines per cache) |

With `VICTIM = 0` and `PREFETCH = 0`, the cache has the same cycle count as Project 7 on every test.

---

## 1. Starting point: the Project 7 cache

1 KB, 2-way set-associative, NMRU replacement, 16-byte lines, write-through, write-allocate, with a 2-entry store FIFO. Every miss is a full 4-word refill: about 12 cycles at memory LATENCY 4 / INTERVAL 2. On the course tests, CPI was about 3.8, mostly from I-cache cold misses.

## 2. What changed in `cache.v`

| # | Change | Why |
|---|--------|-----|
| 1 | New shared line buffer: 8 lines, fully associative, FIFO replacement (`buf_line`, `buf_data`, `buf_valid`, `buf_ptr`). A combinational lookup gives `buf_hit` and `buf_idx`. | One structure holds both victim lines and prefetched lines. A line is in the main cache or in the buffer, never in both. |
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

- The retire traces of all 27 programs (21 basic tests, `sort`, `exhaustive_nobranch`, `factorial_2`, `factorial_5`, `st_evict`, `st_random`) are identical to Project 7 in every on/off configuration.
- The traces also match Project 7 at memory LATENCY/INTERVAL 2/2, 3/2, 4/4, 5/2, 6/3 and 8/4.
- The course `cache_tb.sv` returns the same data as the Project 7 cache for all ~400 accesses.
- `st_evict` and `st_random` are self-checking; both end with a0 = 1 (pass).

Simulator: Icarus Verilog (`iverilog -g2012`). The on/off configurations use `defparam` on `hart_tb.dut.icache` and `hart_tb.dut.dcache`, so the RTL is the same in every run.

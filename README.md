# ece552-rv32i-core

Team repository for the ECE 552 (Fall 2026, UW-Madison) processor project. Over the semester we build a RISC-V RV32I processor in synthesizable Verilog: first as a single-cycle core, then pipelined, then with a memory hierarchy.

> Private course work. Do not make this repository public.

## Roadmap

| Phase | Goal | Status |
|---|---|---|
| Project 2 | Building blocks: ALU, register file, immediate generator | Done, tested |
| Project 3 | Single-cycle RV32I processor (`hart.v`), schematic and per-type traces | In progress, due 10/15 |
| Projects 4 and 5 | Pipelined core (register file bypass enabled in Project 5) | Upcoming |
| Projects 6 and 7 | Memory hierarchy and caches | Upcoming |

## Single-cycle architecture (Project 3)

Each instruction is fetched, decoded, executed, and written back in one clock cycle. Instruction and data memories live in the testbench and are reached through the `hart` ports.

```mermaid
flowchart LR
    PC[PC] --> IMEM[(Instruction memory<br/>testbench)]
    IMEM --> CTRL[Control decoder]
    IMEM --> RF[Register file]
    IMEM --> IMM[Immediate generator]
    RF --> ALU[ALU]
    IMM --> ALU
    ALU --> BR[Branch logic]
    ALU --> LSU[Byte lanes and load extend]
    LSU <--> DMEM[(Data memory<br/>testbench)]
    ALU --> WB[Write-back mux]
    LSU --> WB
    WB --> RF
    BR --> NPC[Next-PC mux]
    NPC --> PC
    CTRL -.control.-> RF & ALU & LSU & BR & WB
```

Key design points:

- **Next PC:** PC + 4, PC + imm (taken branch, `jal`), or `{alu_result[31:1], 1'b0}` (`jalr`).
- **Write-back:** ALU result, load data, PC + 4 (`jal`, `jalr`), or PC + imm (`auipc`).
- **Memory access:** the data address is word aligned, and a 4-bit mask selects byte lanes for `lb`, `lh`, `sb`, `sh`.
- **Halt:** `ebreak` asserts `o_retire_halt`, which ends the testbench run.
- **Register file:** instantiated with `BYPASS_EN = 0` for Projects 3 and 4.

## Module plan

Modules are split by pipeline stage so they carry over to Project 4. `hart.v` holds only instances, wiring, and the `o_retire_*` outputs.

| Stage | Module | Contents |
|---|---|---|
| Fetch | `fetch.v` | PC register (reset to `RESET_ADDR`), PC + 4, next-PC mux |
| Decode | `control.v` | Opcode, funct3, funct7 to control signals |
| Decode | `alu_ctrl.v` | ALU select signals |
| Decode | `imm.v`, `rf.v` | From Project 2 |
| Execute | `alu.v` | From Project 2 |
| Execute | `branch_logic.v` | Branch taken decision, PC select |
| Memory | `byte_lanes.v`, `load_extend.v` | Store mask and shift, load shift and extend |
| Write-back | `writeback.v` | 4-input write-back mux |

Signal names and widths shared between modules follow the schematic.

## Repository layout

```
project2/          ALU, register file, immediate generator, and their testbenches
project3/
  rtl/             processor source (all .v files, no subfolders)
  tb/              provided testbench (tb.v); program.mem is written here
  tests/asm/       assembly tests and the Makefile that assembles them
  traces/          trace output
python-ece552/     course rule checker (same one Gradescope runs)
```

## Testing

Unit tests (Project 2 modules):

```bash
cd project2
iverilog -o alu_sim alu_tb.v && vvp alu_sim
```

Full processor (Project 3). Assemble a test inside the course Docker image, then simulate:

```bash
cd project3/tests/asm
make PROGRAM=01add
cd ../../tb
iverilog ../rtl/*.v tb.v && ./a.out
```

Compare the printed trace with the course simulator. New tests go in `tests/asm/` and must end with `ebreak`.

## Rules

Submitted Verilog must follow the [course Verilog rules](https://ece552.wiscarch.org/rules/): no SystemVerilog, no `*`, `/`, `%`, no variable shifts, no `signed`, no procedural loops outside `generate`, and `if`/`else` only in clocked blocks (except `rf.v`). Check before every submission:

```bash
pip install ./python-ece552
ece552 validate -w project3/rtl/*.v
```

This table gives intended control values for the current outputs of `rtl/inst_decode.v`, using `rtl/alu.v` and the mux meanings discussed for `processor_datapath.drawio`. It covers the 40 base RV32I instructions. These are design values to implement, not a claim that the current decoder already generates them.

Values assume a valid instruction and normal execution without an exception. Unused controls are assigned deterministic zero; other values may work where the selected datapath ignores them. The table is not a claim of minimum area or power.

The mux conventions are:

- `alu_imm=1`: ALU operand 2 is the immediate; otherwise it is register rs2.
- `mem_src=1`: select the processed memory load result; otherwise select the ALU result.
- `u_type=1`: select the U-type immediate.
- `jmp=1`: select PC + 4 for register writeback.
- `add_pc=1`: add the current instruction's PC to the selected writeback value, using the separate adder shown in the schematic.
- `PC_src=1`: select PC + immediate; otherwise select PC + 4.
- `jmp_r=1`: override that next-PC choice with (rs1 + immediate) & 32'hFFFFFFFE.
- `wen=1`: request a register write. The current register file ignores writes to x0.

The register-address outputs are raw instruction slices for every row:

```verilog
D = i_inst[11:7];   // rd output
A = i_inst[19:15];  // rs1 output
B = i_inst[24:20];  // rs2 output
```

These values depend on the particular instruction word. An unused slice can contain immediate bits; it need not be zero. For example, EBREAK has D=0, A=0, and B=1, even though it reads no registers. These raw decoder outputs are distinct from retire reporting: when no register is written, hart's retire destination must be zero.

`op_sel` and `instfmt` below are binary. Format encodings are R=000001, I=000010, S=000100, B=001000, U=010000, J=100000. FENCE/ECALL/EBREAK use the I-format bit following the current decoder's grouping. `eq` and `lt` are the decoder's one-bit ALU status inputs; `!` is logical NOT.

| instruction | sub | arith | uns | alu_imm | op_sel | mem_read | mem_write | mem_src | u_type | wen | jmp_r | jmp | add_pc | PC_src | instfmt | rd | rs1 | rs2 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| ADD | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| SUB | 1 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| SLL | 0 | 0 | 0 | 0 | 001 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| SLT | 0 | 0 | 0 | 0 | 010 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| SLTU | 0 | 0 | 1 | 0 | 011 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| XOR | 0 | 0 | 0 | 0 | 100 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| SRL | 0 | 0 | 0 | 0 | 101 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| SRA | 0 | 1 | 0 | 0 | 101 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| OR | 0 | 0 | 0 | 0 | 110 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| AND | 0 | 0 | 0 | 0 | 111 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000001 | D | A | B |
| ADDI | 0 | 0 | 0 | 1 | 000 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| SLLI | 0 | 0 | 0 | 1 | 001 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| SLTI | 0 | 0 | 0 | 1 | 010 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| SLTIU | 0 | 0 | 1 | 1 | 011 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| XORI | 0 | 0 | 0 | 1 | 100 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| SRLI | 0 | 0 | 0 | 1 | 101 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| SRAI | 0 | 1 | 0 | 1 | 101 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| ORI | 0 | 0 | 0 | 1 | 110 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| ANDI | 0 | 0 | 0 | 1 | 111 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| LB | 0 | 0 | 0 | 1 | 000 | 1 | 0 | 1 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| LH | 0 | 0 | 0 | 1 | 000 | 1 | 0 | 1 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| LW | 0 | 0 | 0 | 1 | 000 | 1 | 0 | 1 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| LBU | 0 | 0 | 0 | 1 | 000 | 1 | 0 | 1 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| LHU | 0 | 0 | 0 | 1 | 000 | 1 | 0 | 1 | 0 | 1 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| SB | 0 | 0 | 0 | 1 | 000 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 000100 | D | A | B |
| SH | 0 | 0 | 0 | 1 | 000 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 000100 | D | A | B |
| SW | 0 | 0 | 0 | 1 | 000 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 000100 | D | A | B |
| BEQ | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | eq | 001000 | D | A | B |
| BNE | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | !eq | 001000 | D | A | B |
| BLT | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | lt | 001000 | D | A | B |
| BGE | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | !lt | 001000 | D | A | B |
| BLTU | 0 | 0 | 1 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | lt | 001000 | D | A | B |
| BGEU | 0 | 0 | 1 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | !lt | 001000 | D | A | B |
| LUI | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 1 | 1 | 0 | 0 | 0 | 0 | 010000 | D | A | B |
| AUIPC | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 1 | 1 | 0 | 0 | 1 | 0 | 010000 | D | A | B |
| JAL | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 1 | 0 | 1 | 0 | 1 | 100000 | D | A | B |
| JALR | 0 | 0 | 0 | 1 | 000 | 0 | 0 | 0 | 0 | 1 | 1 | 1 | 0 | 0 | 000010 | D | A | B |
| FENCE | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| ECALL | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 000010 | D | A | B |
| EBREAK | 0 | 0 | 0 | 0 | 000 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 000010 | D | A | B |

The following details matter when implementing this table:

- `sub` is asserted only for SUB here. The current global `assign sub = funct7[5];` is incorrect: bit 30 can be immediate data for ADDI, loads, stores, and JALR. Decode the instruction before asserting subtraction.
- Branches use `alu_imm=0`. Your ALU computes equality and less-than independently of `op_sel` and `sub`, so `op_sel=000` and `sub=0` are valid. Only BLTU/BGEU select unsigned branch comparison.
- `uns` controls ALU comparison signedness, not memory-load extension. SLTIU still takes a sign-extended immediate before comparing it as unsigned.
- All loads have identical existing output controls. A separate memory decoder must distinguish LB/LH/LW/LBU/LHU using funct3 (or new output signals) to choose size and sign/zero extension. Stores likewise need size decoding, aligned addresses, byte masks, and shifted write data.
- LUI and AUIPC use the separate immediate/writeback paths in your schematic, so `alu_imm=0` is an unused default for them. AUIPC alone sets `add_pc`.
- Both JAL and JALR set `jmp=1` to write PC + 4. JALR also sets `jmp_r=1`; that final mux makes `PC_src` irrelevant, so it is set to zero.
- The all-zero datapath controls for FENCE assume the simple memory system already completes accesses in the required order. A system with pending/reordered accesses needs additional fence handling.
- ECALL and EBREAK rows disable ordinary register/memory writes; they do not implement the required special behavior. ECALL needs execution-environment/trap handling. Your hart interface explicitly uses EBREAK to assert `o_retire_halt`. The decoder currently has no outputs identifying either instruction, illegal encodings, or traps; implement that identification separately or extend its interface.
- Illegal encodings need a separate illegal-instruction indication and disabled writes. Do not treat an unsupported encoding as a successful ordinary instruction. Memory/target-alignment faults also need handling in hart beyond this decode table.
- The opcode literals containing spaces, such as `7'b010 0011`, must use contiguous digits or underscores: `7'b010_0011`.
- NOP, MV, RET, and other assembler pseudoinstructions use the rows of their underlying encoded instructions; no extra decoder instruction is needed.

The instruction behavior was checked against the [official RV32I specification](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv32.html) and [official base instruction encodings](https://github.com/riscv/riscv-opcodes/blob/master/extensions/rv_i). The control values are derived specifically for your local ALU and schematic.

The accompanying CSV uses the same D/A/B aliases and Verilog-sized literals for the binary vectors so spreadsheet software preserves their widths.


"""Check decoder legality and hart trap side effects with ModelSim.

Run: python project3/tests/test_hart_traps.py
Simulation files are temporary. FENCE/other SYSTEM functionality is out of scope.
"""

import random
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True
from test_inst_decode_csv import BRANCHES, I_OPS, LOADS, R_OPS, STORES, encode

PROJECT = Path(__file__).resolve().parents[1]
RTL = PROJECT / "rtl"


def legality_vectors():
    rng = random.Random(552)
    vectors = []
    names = list(R_OPS) + list(I_OPS) + list(LOADS) + list(STORES)
    names += list(BRANCHES) + ["LUI", "AUIPC", "JAL", "JALR"]
    for name in names:
        for _ in range(32):
            vectors.append((encode(name, rng.randrange(32), rng.randrange(32),
                                   rng.randrange(32), rng.getrandbits(32)), 0))
    # Sweep reserved arithmetic function combinations, including M-extension words.
    legal_r = set(R_OPS.values())
    for f7 in range(128):
        for f3 in range(8):
            inst = f7 << 25 | 2 << 20 | 1 << 15 | f3 << 12 | 5 << 7 | 0x33
            vectors.append((inst, int((f3, f7) not in legal_r)))
        for f3, allowed in [(1, {0}), (5, {0, 32})]:
            inst = f7 << 25 | 31 << 20 | 1 << 15 | f3 << 12 | 5 << 7 | 0x13
            vectors.append((inst, int(f7 not in allowed)))
    for opcode, allowed in [(0x03, set(LOADS.values())),
                            (0x23, set(STORES.values())),
                            (0x63, set(BRANCHES.values())), (0x67, {0})]:
        for f3 in range(8):
            vectors.append((f3 << 12 | opcode, int(f3 not in allowed)))
    supported = {0x33, 0x13, 0x03, 0x23, 0x63, 0x67, 0x37, 0x17, 0x6f, 0x73}
    for opcode in range(128):
        if opcode not in supported and opcode != 0x0f:
            vectors.append((opcode, 1))
    vectors.append((0x00100073, 0))
    # EBREAK's operand/function fields are fixed, not arbitrary register fields.
    for bit in range(7, 32):
        vectors.append((0x00100073 ^ (1 << bit), 1))
    return vectors


def integration_steps(halt_inst):
    lines = []
    count = 0

    def reset():
        lines.append("reset_hart;")

    def step(inst, trap=0, rd=0, value=0, ren=0, wen=0, halt=0):
        nonlocal count
        count += 1
        lines.append(f"check_step(32'h{inst:08x}, 1'b{trap}, 5'd{rd}, "
                     f"32'h{value & 0xffffffff:08x}, 1'b{ren}, 1'b{wen}, 1'b{halt});")

    for name, f3 in list(LOADS.items()) + list(STORES.items()):
        size = {0: 1, 1: 2, 2: 4}[f3 % 4]
        for offset in range(4):
            reset()
            step(encode("ADDI", 5, 0, 0, 85), rd=5, value=85)
            bad = offset % size != 0
            load = name in LOADS
            value = int.from_bytes(bytes.fromhex("01ff7f80")[offset:offset + size],
                                   "little", signed=name in {"LB", "LH"})
            step(encode(name, 5, 0, 5, offset), trap=int(bad),
                 rd=5 if load and not bad else 0, value=value,
                 ren=int(load and not bad), wen=int(not load and not bad))

    # All six branch conditions, both outcomes, aligned and misaligned targets.
    for name in BRANCHES:
        for lhs, rhs in [(1, 1), (0, 1), (1, 0), (-1, 0)]:
            taken = {"BEQ": lhs == rhs, "BNE": lhs != rhs,
                     "BLT": lhs < rhs, "BGE": lhs >= rhs,
                     "BLTU": (lhs & 0xffffffff) < (rhs & 0xffffffff),
                     "BGEU": (lhs & 0xffffffff) >= (rhs & 0xffffffff)}[name]
            for offset in [4, 2, -2]:
                reset()
                step(encode("ADDI", 1, 0, 0, lhs), rd=1, value=lhs)
                step(encode("ADDI", 2, 0, 0, rhs), rd=2, value=rhs)
                step(encode(name, 0, 1, 2, offset), trap=int(taken and offset % 4 != 0))

    for offset in [0, 2, 4, -2]:
        reset()
        step(encode("JAL", 5, 0, 0, offset), trap=int(offset % 4 != 0),
             rd=5 if offset % 4 == 0 else 0, value=4)
    for address in [0, 1, 2, 3, 4, 5, 6, 7]:
        reset()
        step(encode("ADDI", 1, 0, 0, address), rd=1, value=address)
        bad = bool(address & 2)  # JALR clears bit 0 before checking alignment.
        step(encode("JALR", 5, 1, 0, 0), trap=int(bad), rd=0 if bad else 5, value=8)

    for inst in [0xffffffff, 0x00000000, 0x021082b3, 0x40001293,
                 0x02005293, 0x00003283, 0x00503023, 0x00002063,
                 0x000012e7, 0x00101073, 0x001000f3]:
        reset()
        step(encode("ADDI", 5, 0, 0, 85), rd=5, value=85)
        step(inst, trap=1)
    reset()
    step(halt_inst, halt=1)
    return "\n        ".join(lines), count


def testbench(steps):
    decoder = (RTL / "inst_decode.v").read_text()
    outputs = re.findall(r"output\s+(?:wire|reg)\s*(?:\[[^]]+\]\s*)?(\w+)",
                         decoder.split(");", 1)[0])
    connections = ",\n        ".join(
        f".{name}({'probe_illegal' if name == 'illegal_inst' else ''})" for name in outputs)
    return r"""`timescale 1ns/1ps
`default_nettype none
module hart_traps_tb;
    reg clk, rst;
    reg [31:0] inst, probe_inst;
    wire probe_illegal;
    wire [31:0] imem_addr, addr, wdata, retire_inst;
    wire [31:0] rs1_data, rs2_data, rd_data, pc, next_pc;
    wire [4:0] rs1, rs2, rd;
    wire [3:0] mask;
    wire ren, wen, valid, trap, halt;
    integer errors, cases, vectors, fd, scanned, expected_illegal;
    reg [31:0] saved_regs [0:31];

    inst_decode probe(.i_inst(probe_inst), .eq(1'b0), .lt(1'b0),
        CONNECTIONS
    );
    hart dut(.i_clk(clk), .i_rst(rst), .i_imem_rdata(inst),
        .o_imem_raddr(imem_addr), .i_dmem_rdata(32'h807fff01),
        .o_dmem_addr(addr), .o_dmem_ren(ren), .o_dmem_wen(wen),
        .o_dmem_wdata(wdata), .o_dmem_mask(mask),
        .o_retire_valid(valid), .o_retire_inst(retire_inst),
        .o_retire_trap(trap), .o_retire_halt(halt),
        .o_retire_rs1_raddr(rs1), .o_retire_rs2_raddr(rs2),
        .o_retire_rs1_rdata(rs1_data), .o_retire_rs2_rdata(rs2_data),
        .o_retire_rd_waddr(rd), .o_retire_rd_wdata(rd_data),
        .o_retire_pc(pc), .o_retire_next_pc(next_pc));

    task reset_hart;
        begin
            clk = 0; rst = 1;
            inst = 32'h00002023; // A decoded store must not write during reset.
            #1;
            if (wen !== 0 || ren !== 0 || valid !== 0 || rd !== 0) begin
                $display("FAIL reset gating"); errors = errors + 1;
            end
            clk = 1; #1; clk = 0; rst = 0; inst = 32'h00000013; #1;
        end
    endtask

    task check_step;
        input [31:0] instruction;
        input expected_trap;
        input [4:0] expected_rd;
        input [31:0] expected_value;
        input expected_ren, expected_wen, expected_halt;
        integer k;
        begin
            inst = instruction; #1;
            cases = cases + 1;
            if (trap !== expected_trap || rd !== expected_rd ||
                ren !== expected_ren || wen !== expected_wen ||
                halt !== expected_halt || valid !== 1'b1) begin
                $display("FAIL case %0d inst=%h trap=%b rd=%d ren=%b wen=%b halt=%b",
                         cases, inst, trap, rd, ren, wen, halt);
                errors = errors + 1;
            end
            if (expected_rd != 0 && rd_data !== expected_value) begin
                $display("FAIL writeback case %0d got=%h expected=%h", cases, rd_data, expected_value);
                errors = errors + 1;
            end
            for (k = 0; k < 32; k = k + 1)
                saved_regs[k] = dut.regfile.registers[k];
            clk = 1; #1;
            for (k = 0; k < 32; k = k + 1) begin
                if (k != 0 && k == expected_rd) begin
                    if (dut.regfile.registers[k] !== expected_value) begin
                        $display("FAIL register write case %0d x%0d", cases, k);
                        errors = errors + 1;
                    end
                end else if (dut.regfile.registers[k] !== saved_regs[k]) begin
                    $display("FAIL unintended register write case %0d x%0d", cases, k);
                    errors = errors + 1;
                end
            end
            clk = 0; #1;
        end
    endtask

    initial begin
        clk = 0; rst = 1; inst = 32'h00000013; probe_inst = 0;
        errors = 0; cases = 0; vectors = 0;
        fd = $fopen("legality.txt", "r");
        while (!$feof(fd)) begin
            scanned = $fscanf(fd, "%h %d\n", probe_inst, expected_illegal);
            if (scanned == 2) begin
                #1; vectors = vectors + 1;
                if (probe_illegal !== expected_illegal[0]) begin
                    $display("FAIL legality inst=%h got=%b expected=%b", probe_inst,
                             probe_illegal, expected_illegal[0]);
                    errors = errors + 1;
                end
            end
        end
        $fclose(fd);
        STEPS
        if (errors == 0)
            $display("PASS: %0d legality vectors; %0d hart instruction checks", vectors, cases);
        else $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
`default_nettype wire
""".replace("CONNECTIONS", connections).replace("STEPS", steps)


def main():
    executables = {name: shutil.which(name) for name in ("vlib", "vlog", "vsim")}
    if not all(executables.values()):
        raise SystemExit("ModelSim vlib, vlog and vsim must be on PATH.")
    # Preserve the user's selected halt encoding, including the handout variant.
    hart = (RTL / "hart.v").read_text()
    halt_inst = int(re.search(r"assign o_retire_halt\s*=\s*\(i_imem_rdata == 32'h([0-9a-fA-F]+)\)", hart)[1], 16)
    vectors = legality_vectors()
    steps, count = integration_steps(halt_inst)
    with tempfile.TemporaryDirectory(prefix="hart_traps_") as folder:
        path = Path(folder)
        (path / "legality.txt").write_text("".join(f"{inst:08x} {bad}\n" for inst, bad in vectors))
        (path / "hart_traps_tb.v").write_text(testbench(steps))
        commands = [["vlib", "work"],
                    ["vlog", *[str(RTL / name) for name in
                               ("hart.v", "inst_decode.v", "alu.v", "imm.v", "rf.v")],
                     str(path / "hart_traps_tb.v")],
                    ["vsim", "-c", "work.hart_traps_tb", "-do", "run -all; quit -f"]]
        for command in commands:
            result = subprocess.run([executables[command[0]], *command[1:]],
                                    cwd=path, text=True, capture_output=True, timeout=60)
            output = result.stdout + result.stderr
            expected = f"PASS: {len(vectors)} legality vectors; {count} hart instruction checks"
            if result.returncode or "** Error" in output or "FAIL" in output or (
                    command[0] == "vsim" and expected not in output):
                print(output)
                raise SystemExit(1)
            if command[0] == "vsim":
                print(expected)


if __name__ == "__main__":
    main()

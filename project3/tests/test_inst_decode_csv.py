"""Compare inst_decode against decoder_control_table.csv without editing RTL.

Run: python project3/tests/test_inst_decode_csv.py
Add --strict to fail on every CSV difference, including unused controls.
FENCE, ECALL, and EBREAK are excluded per the requested scope.
ModelSim artifacts, actual values, and reports go to a new temporary directory.
"""

import argparse
import csv
import hashlib
import json
import random
import re
import shutil
import subprocess
import tempfile
from collections import Counter
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]
SKIPPED = {"FENCE", "ECALL", "EBREAK"}
R_OPS = {
    "ADD": (0, 0), "SUB": (0, 0x20), "SLL": (1, 0),
    "SLT": (2, 0), "SLTU": (3, 0), "XOR": (4, 0),
    "SRL": (5, 0), "SRA": (5, 0x20), "OR": (6, 0), "AND": (7, 0),
}
I_OPS = {
    "ADDI": 0, "SLLI": 1, "SLTI": 2, "SLTIU": 3,
    "XORI": 4, "SRLI": 5, "SRAI": 5, "ORI": 6, "ANDI": 7,
}
LOADS = {"LB": 0, "LH": 1, "LW": 2, "LBU": 4, "LHU": 5}
STORES = {"SB": 0, "SH": 1, "SW": 2}
BRANCHES = {"BEQ": 0, "BNE": 1, "BLT": 4, "BGE": 5, "BLTU": 6, "BGEU": 7}
COMPARISONS = {"SLT", "SLTU", "SLTI", "SLTIU", "BLT", "BGE", "BLTU", "BGEU"}
RIGHT_SHIFTS = {"SRL", "SRA", "SRLI", "SRAI"}
EXPECTED_WIDTHS = {
    "sub": 1, "arith": 1, "uns": 1, "alu_imm": 1, "op_sel": 3,
    "mem_read": 1, "mem_write": 1, "mem_src": 1, "u_type": 1,
    "wen": 1, "jmp_r": 1, "jmp": 1, "add_pc": 1, "PC_src": 1,
    "instfmt": 6, "rd": 5, "rs1": 5, "rs2": 5,
}
EXTRA_WIDTHS = {"funct3": 3, "is_store": 1, "is_load": 1}


def encode(name, rd, rs1, rs2, imm):
    """Build legal RV32I encodings independently of the decoder under test."""
    if name in R_OPS:
        f3, f7 = R_OPS[name]
        return f7 << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | rd << 7 | 0x33
    if name in I_OPS or name in LOADS or name == "JALR":
        if name in I_OPS:
            opcode, f3 = 0x13, I_OPS[name]
            if name in {"SLLI", "SRLI", "SRAI"}:
                imm = (imm & 31) | (0x400 if name == "SRAI" else 0)
        elif name in LOADS:
            opcode, f3 = 0x03, LOADS[name]
        else:
            opcode, f3 = 0x67, 0
        return (imm & 0xFFF) << 20 | rs1 << 15 | f3 << 12 | rd << 7 | opcode
    if name in STORES:
        value = imm & 0xFFF
        return ((value >> 5) << 25 | rs2 << 20 | rs1 << 15 |
                STORES[name] << 12 | (value & 31) << 7 | 0x23)
    if name in BRANCHES:
        value = imm & 0x1FFF
        return (((value >> 12) & 1) << 31 | ((value >> 5) & 63) << 25 |
                rs2 << 20 | rs1 << 15 | BRANCHES[name] << 12 |
                ((value >> 1) & 15) << 8 | ((value >> 11) & 1) << 7 | 0x63)
    if name in {"LUI", "AUIPC"}:
        return (imm & 0xFFFFF) << 12 | rd << 7 | (0x37 if name == "LUI" else 0x17)
    if name == "JAL":
        value = imm & 0x1FFFFF
        return (((value >> 20) & 1) << 31 | ((value >> 1) & 1023) << 21 |
                ((value >> 11) & 1) << 20 | ((value >> 12) & 255) << 12 |
                rd << 7 | 0x6F)
    raise ValueError(f"No instruction encoder for {name}")


def expected_value(expression, inst, eq, lt):
    aliases = {
        "D": (inst >> 7) & 31, "A": (inst >> 15) & 31,
        "B": (inst >> 20) & 31, "eq": eq, "!eq": 1 - eq,
        "lt": lt, "!lt": 1 - lt,
    }
    if expression in aliases:
        return aliases[expression]
    if re.fullmatch(r"\d+'b[01_]+", expression):
        return int(expression.split("'b")[1].replace("_", ""), 2)
    if expression in {"0", "1"}:
        return int(expression)
    raise ValueError(f"Unsupported CSV expression: {expression}")


def relevant(name, signal):
    # Exceptions follow alu.v and the final JALR mux in the schematic.
    # Unknown output bits are always failures, even for an unused control.
    if signal == "sub" and name == "SRA":
        return False
    if signal == "arith":
        return name in RIGHT_SHIFTS
    if signal == "uns":
        return name in COMPARISONS
    if signal == "PC_src" and name == "JALR":
        return False
    return True


def make_vectors(rows):
    rng = random.Random(552)
    vectors = []
    for row in rows:
        name = row["instruction"]
        if name in BRANCHES:
            edges = [-4096, -2048, -4, 0, 4, 2044, 2048, 4092]
            random_immediate = lambda: rng.randrange(-1024, 1024) * 4
        elif name == "JAL":
            edges = [-1048576, -524288, -4, 0, 4, 524284, 524288, 1048572]
            random_immediate = lambda: rng.randrange(-262144, 262144) * 4
        elif name in {"LUI", "AUIPC"}:
            edges = [0, 1, 0x3FFFF, 0x40000, 0x7FFFF, 0x80000, 0xBFFFF, 0xFFFFF]
            random_immediate = lambda: rng.randrange(1 << 20)
        else:
            edges = [-2048, -1024, -1, 0, 1, 1023, 1024, 2047]
            random_immediate = lambda: rng.randrange(-2048, 2048)
        for sample in range(40):
            rd, rs1, rs2 = ((0, 0, 0) if sample == 0 else
                           (31, 31, 31) if sample == 1 else
                           tuple(rng.randrange(32) for _ in range(3)))
            immediate = edges[sample] if sample < len(edges) else random_immediate()
            inst = encode(name, rd, rs1, rs2, immediate)
            for eq in (0, 1):
                for lt in (0, 1):
                    expected = {
                        signal: expected_value(value, inst, eq, lt)
                        for signal, value in row.items() if signal != "instruction"
                    }
                    vectors.append((name, inst, eq, lt, expected))
    return vectors


def make_testbench(signals):
    declarations = "\n".join(
        f"    wire {('[' + str(width - 1) + ':0] ') if width > 1 else ''}{name};"
        for name, width in signals.items()
    )
    connections = ",\n        ".join(f".{name}({name})" for name in signals)
    formats = " ".join("%b" for _ in signals)
    arguments = ", ".join(signals)
    return f"""{chr(96)}timescale 1ns/1ps
{chr(96)}default_nettype none
module inst_decode_csv_tb;
    reg [31:0] i_inst;
    reg eq, lt;
{declarations}
    inst_decode dut (
        .i_inst(i_inst), .eq(eq), .lt(lt),
        {connections}
    );
    integer stimulus_file, actual_file, scanned, count;
    initial begin
        stimulus_file = $fopen("stimuli.txt", "r");
        actual_file = $fopen("actual.txt", "w");
        if (!stimulus_file || !actual_file) $fatal(1, "Cannot open test files");
        count = 0;
        while (!$feof(stimulus_file)) begin
            scanned = $fscanf(stimulus_file, "%h %b %b\\n", i_inst, eq, lt);
            if (scanned == 3) begin
                #1;
                $fdisplay(actual_file, "{formats}", {arguments});
                count = count + 1;
            end else if (!$feof(stimulus_file)) begin
                $fatal(1, "Invalid stimulus");
            end
        end
        $fclose(stimulus_file);
        $fclose(actual_file);
        $display("SIM_DONE %0d", count);
        $finish;
    end
endmodule
{chr(96)}default_nettype wire
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rtl", type=Path, default=PROJECT / "rtl" / "inst_decode.v")
    parser.add_argument("--csv", type=Path, default=PROJECT / "decoder_control_table.csv")
    parser.add_argument("--strict", action="store_true",
                        help="Fail on any exact CSV difference, even on unused controls.")
    args = parser.parse_args()
    rtl = args.rtl.resolve()
    csv_path = args.csv.resolve()
    with csv_path.open(newline="", encoding="utf-8-sig") as stream:
        reader = csv.DictReader(stream)
        if set(reader.fieldnames or ()) != {"instruction", *EXPECTED_WIDTHS}:
            raise ValueError("Unexpected CSV columns")
        all_rows = list(reader)
    if len({row["instruction"] for row in all_rows}) != len(all_rows):
        raise ValueError("Duplicate instruction rows")
    rows = [row for row in all_rows if row["instruction"] not in SKIPPED]
    if {row["instruction"] for row in rows} != (
        set(R_OPS) | set(I_OPS) | set(LOADS) | set(STORES) |
        set(BRANCHES) | {"LUI", "AUIPC", "JAL", "JALR"}
    ):
        raise ValueError("CSV does not cover the 37 expected instruction names")

    before = hashlib.sha256(rtl.read_bytes()).hexdigest()
    declared = set(re.findall(r"^\s*output\s+wire\s+(?:\[[^\]]+\]\s*)?(\w+)",
                              rtl.read_text(), flags=re.MULTILINE))
    if not set(EXPECTED_WIDTHS) <= declared:
        raise ValueError("RTL is missing CSV output ports")
    extras = {name: width for name, width in EXTRA_WIDTHS.items() if name in declared}
    signals = dict(EXPECTED_WIDTHS, **extras)
    vectors = make_vectors(rows)
    run_dir = Path(tempfile.mkdtemp(prefix="ece552-decode-csv-"))
    report = {
        "rtl": str(rtl), "csv": str(csv_path), "rtl_sha256": before,
        "instructions": len(rows), "vectors_prepared": len(vectors),
        "vectors_simulated": 0, "excluded": sorted(SKIPPED),
        "supplemental_outputs": list(extras), "status": "preparing",
    }
    print(f"Artifacts: {run_dir}", flush=True)
    print(f"Prepared {len(vectors)} vectors across {len(rows)} instructions; "
          f"excluded {', '.join(sorted(SKIPPED))}.", flush=True)

    def finish(code):
        report["rtl_unchanged"] = hashlib.sha256(rtl.read_bytes()).hexdigest() == before
        (run_dir / "report.json").write_text(json.dumps(report, indent=2) + "\n")
        print(f"Report: {run_dir / 'report.json'}", flush=True)
        if not report["rtl_unchanged"]:
            print("RTL changed during testing; results refer to the compiled snapshot.")
        return code

    tools = {name: shutil.which(name) for name in ("vlib", "vlog", "vsim")}
    if not all(tools.values()):
        report["status"] = "missing_simulator"
        print("Missing ModelSim tool(s): " + ", ".join(k for k, v in tools.items() if not v))
        return finish(2)

    (run_dir / "stimuli.txt").write_text("".join(
        f"{inst:08x} {eq} {lt}\n" for _, inst, eq, lt, _ in vectors
    ))
    (run_dir / "inst_decode_csv_tb.sv").write_text(make_testbench(signals))

    commands = [
        ("library", [tools["vlib"], "work"]),
        ("compile", [tools["vlog"], "-sv", "-work", "work",
                     str(rtl), "inst_decode_csv_tb.sv"]),
        ("simulate", [tools["vsim"], "-c", "-onfinish", "stop",
                      "work.inst_decode_csv_tb", "-do", "run -all; quit -code 0"]),
    ]
    for stage, command in commands:
        completed = subprocess.run(command, cwd=run_dir, text=True,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   errors="replace", timeout=60)
        (run_dir / f"{stage}.log").write_text(completed.stdout)
        if completed.returncode or (
            stage == "simulate" and f"SIM_DONE {len(vectors)}" not in completed.stdout
        ):
            report["status"] = f"{stage}_failed"
            print(completed.stdout, flush=True)
            return finish(2)

    actual_lines = (run_dir / "actual.txt").read_text().splitlines()
    if len(actual_lines) != len(vectors):
        report["status"] = "incomplete_simulation"
        print(f"Expected {len(vectors)} results, got {len(actual_lines)}")
        return finish(2)

    mismatch_counts = Counter()
    mismatch_examples = {}
    strict_bad = set()
    relevant_bad = set()
    total_checks = 0
    csv_checks = 0
    for index, ((name, inst, eq, lt, expected), line) in enumerate(zip(vectors, actual_lines)):
        actual_bits = line.split()
        if len(actual_bits) != len(signals):
            raise ValueError(f"Wrong output count at vector {index}")
        expected.update({
            "funct3": (inst >> 12) & 7,
            "is_load": int((inst & 127) == 0x03),
            "is_store": int((inst & 127) == 0x23),
        })
        for signal, bits in zip(signals, actual_bits):
            total_checks += 1
            csv_checks += int(signal in EXPECTED_WIDTHS)
            actual = int(bits, 2) if re.fullmatch("[01]+", bits) else None
            if actual != expected[signal]:
                is_relevant = actual is None or relevant(name, signal)
                strict_bad.add(index)
                if is_relevant:
                    relevant_bad.add(index)
                key = (name, signal, is_relevant)
                mismatch_counts[key] += 1
                mismatch_examples.setdefault(key, {
                    "instruction_word": f"0x{inst:08x}", "eq": eq, "lt": lt,
                    "expected": expected[signal], "actual": actual if actual is not None else bits,
                })

    differences = [
        {"instruction": key[0], "signal": key[1], "datapath_relevant": key[2],
         "count": count, "example": mismatch_examples[key]}
        for key, count in sorted(mismatch_counts.items())
    ]
    report.update({
        "status": "relevant_controls_pass" if not relevant_bad else "relevant_controls_fail",
        "vectors_simulated": len(vectors), "csv_signal_checks": csv_checks,
        "supplemental_signal_checks": total_checks - csv_checks,
        "exact_csv_match": not strict_bad, "strict_mismatching_vectors": len(strict_bad),
        "relevant_mismatching_vectors": len(relevant_bad), "differences": differences,
        "limitations": [
            "Legal instructions only; no trap/illegal-encoding testing.",
            "Branch feedback is supplied directly; this is a decoder test, not a full-hart test.",
            "JALR PC_src is ignored only with the separate final jmp_r mux in the schematic.",
            "Unused-control exceptions are documented in relevant(); exact differences are retained.",
        ],
    })
    print(f"Simulated {len(vectors)} vectors: {csv_checks} CSV checks and "
          f"{total_checks - csv_checks} supplemental output checks.")
    print(f"Exact matches: {len(vectors) - len(strict_bad)}/{len(vectors)} vectors.")
    print(f"Datapath-relevant matches: {len(vectors) - len(relevant_bad)}/{len(vectors)} vectors.")
    for item in differences:
        classification = "FAIL" if item["datapath_relevant"] else "unused control"
        print(f"  {item['instruction']} {item['signal']}: {item['count']} differences ({classification})")
    return finish(1 if relevant_bad or (args.strict and strict_bad) else 0)


if __name__ == "__main__":
    raise SystemExit(main())

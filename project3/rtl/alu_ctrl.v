`default_nettype none

// ALU control turns the decoded instruction into alu.v's four select inputs.
// alu.v's opsel encoding is funct3 itself, so R-type and I-ALU instructions
// pass funct3 straight through. Everything else that uses the ALU (loads,
// stores, jalr, lui) is forced to ADD. Branches only use the eq/slt outputs,
// so their opsel is a don't care, but i_unsigned still has to be right.
module alu_ctrl (
    input  wire        is_r,       // R-type ALU op, from control
    input  wire        is_ialu,    // I-type ALU op, from control
    input  wire [ 2:0] funct3,     // inst[14:12], the ALU op for R/I-ALU
    input  wire        inst30,     // funct7 bit 5: sub / sra / srai
    output wire [ 2:0] opsel,      // ALU operation select (funct3 encoding)
    output wire        sub,        // subtract instead of add
    output wire        arith,      // right shift is arithmetic
    output wire        unsigned_   // compares are unsigned
);
    // ALU ops use funct3 directly; loads, stores, jalr, lui need ADD (000)
    assign opsel = (is_r | is_ialu) ? funct3 : 3'b000;

    // only R-type SUB subtracts, so a negative addi immediate (inst[30] = 1)
    // never turns into a subtraction
    assign sub = is_r & inst30;

    // SRA and SRAI set inst[30]; alu.v ignores i_arith unless opsel = 101
    assign arith = inst30;

    // sltu/sltiu (011), bltu (110), bgeu (111); ori/andi also match but
    // alu.v ignores i_unsigned for opsel 110/111
    assign unsigned_ = funct3[1] & (funct3[0] | funct3[2]);
endmodule

`default_nettype wire

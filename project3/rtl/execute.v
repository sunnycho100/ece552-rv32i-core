`default_nettype none

module execute (
    input  wire [31:0] pc,
    input  wire [31:0] rs1_data,
    input  wire [31:0] rs2_data,
    input  wire [31:0] imm,
    input  wire        alu_src_b,
    input  wire [ 2:0] opsel,
    input  wire        sub,
    input  wire        arith,
    input  wire        unsigned_,
    input  wire [ 2:0] funct3,
    input  wire        branch,
    input  wire        jal,
    input  wire        jalr,
    output wire [31:0] alu_result,
    output wire [31:0] pc_imm,
    output wire [31:0] jalr_target,
    output wire [ 1:0] pc_sel
);
    // ALU operand b: 0 = rs2 (R-type, branch), 1 = imm (everything else)
    wire [31:0] op2 = alu_src_b ? imm : rs2_data;

    // eq and slt only go to branch logic, the result goes to memory / writeback
    wire eq;
    wire slt;

    alu u_alu (
        .i_opsel    (opsel),
        .i_sub      (sub),
        .i_unsigned (unsigned_),
        .i_arith    (arith),
        .i_op1      (rs1_data),
        .i_op2      (op2),
        .o_result   (alu_result),
        .o_eq       (eq),
        .o_slt      (slt)
    );

    // branch and jal target, also the auipc write back value
    assign pc_imm = pc + imm;

    // jalr target = rs1 + imm from the ALU, with bit 0 cleared
    assign jalr_target = {alu_result[31:1], 1'b0};

    // branch logic
    // f3[2] picks the compare: 0 = eq (beq, bne), 1 = slt (blt, bge, bltu, bgeu)
    // f3[0] flips it: bne = !eq, bge / bgeu = !slt
    // (bltu / bgeu unsigned is handled by unsigned_ in the ALU)
    wire take = funct3[0] ^ (funct3[2] ? slt : eq);

    // pc_sel: 00 = pc + 4, 01 = pc + imm, 10 = jalr target
    assign pc_sel = {jalr, jal | (branch & take)};
endmodule

`default_nettype wire

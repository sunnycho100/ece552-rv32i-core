`default_nettype none

// The arithmetic logic unit (ALU) is responsible for performing the core
// calculations of the processor. It takes two 32-bit operands and outputs
// a 32 bit result based on the selection operation - addition, comparison,
// shift, or logical operation. This ALU is a purely combinational block, so
// you should not attempt to add any registers or pipeline it.
module alu (
    // NOTE: Both 3'b010 and 3'b011 are used for set less than operations and
    // your implementation should output the same result for both codes. The
    // reason for this will become clear in project 3.
    //
    // Major operation selection.
    // 3'b000: addition/subtraction if `i_sub` asserted
    // 3'b001: shift left logical
    // 3'b010,
    // 3'b011: set less than/unsigned if `i_unsigned` asserted
    // 3'b100: exclusive or
    // 3'b101: shift right logical/arithmetic if `i_arith` asserted
    // 3'b110: or
    // 3'b111: and
    input  wire [ 2:0] i_opsel,
    // When asserted, addition operations should subtract instead.
    // This is only used for `i_opsel == 3'b000` (addition/subtraction).
    input  wire        i_sub,
    // When asserted, comparison operations should be treated as unsigned.
    // This is used for branch comparisons and set less than unsigned. For
    // branch operations, the ALU result is not used, only the comparison
    // results.
    input  wire        i_unsigned,
    // When asserted, right shifts should be treated as arithmetic instead of
    // logical. This is only used for `i_opsel == 3'b101` (shift right).
    input  wire        i_arith,
    // First 32-bit input operand.
    input  wire [31:0] i_op1,
    // Second 32-bit input operand.
    input  wire [31:0] i_op2,
    // 32-bit output result. Any carry out should be ignored.
    output wire [31:0] o_result,
    // Equality result. This is used externally to determine if a branch
    // should be taken.
    output wire        o_eq,
    // Set less than result. This is used externally to determine if a branch
    // should be taken.
    output wire        o_slt
);
    // sel = 3'b000, i_sub dependent: A - B = A + ~B + 1
    wire cin = i_sub;

    wire [31:0] op2_add = i_sub ? ~i_op2 : i_op2;
    wire [31:0] sum = i_op1 + op2_add + {31'b0, cin};

    // sel == 3'b001, SL, barrel shifter so upto 5
    wire [31:0] sl0 = i_op2[0] ? {i_op1[30:0], 1'b0} : i_op1;
    wire [31:0] sl1 = i_op2[1] ? {sl0[29:0], 2'b0}   : sl0;
    wire [31:0] sl2 = i_op2[2] ? {sl1[27:0], 4'b0}   : sl1;
    wire [31:0] sl3 = i_op2[3] ? {sl2[23:0], 8'b0}   : sl2;
    wire [31:0] sl  = i_op2[4] ? {sl3[15:0], 16'b0}  : sl3;

    // sel == 3'b101, SR, same barrel shifter going right
    // fill with the sign bit when arithmetic (i_arith), zeros otherwise
    wire        fill = i_arith & i_op1[31];
    wire [31:0] sr0 = i_op2[0] ? {fill,        i_op1[31:1]} : i_op1;
    wire [31:0] sr1 = i_op2[1] ? {{2{fill}},   sr0[31:2]}   : sr0;
    wire [31:0] sr2 = i_op2[2] ? {{4{fill}},   sr1[31:4]}   : sr1;
    wire [31:0] sr3 = i_op2[3] ? {{8{fill}},   sr2[31:8]}   : sr2;
    wire [31:0] sr  = i_op2[4] ? {{16{fill}},  sr3[31:16]}  : sr3;

    // sel == 3'b010 and 3'b011 SLT / unsigned if 'i_unsigned'
    wire sign_op1 = i_op1[31];
    wire sign_op2 = i_op2[31];

    // signs differ: the negative one (sign 1) is smaller, so slt = sign_op1
    //   (-, +) then always true, (+, -) then always false
    // signs equal (both + or both -): unsigned compare gives the right order
    wire ult = i_op1 < i_op2;
    wire slt = i_unsigned             ? ult :
               (sign_op1 != sign_op2) ? sign_op1 :
                                        ult;

    assign o_slt = slt;
    assign o_eq  = i_op1 == i_op2;

    assign o_result = (i_opsel==3'b000) ? sum :
                      (i_opsel==3'b001) ? sl :
                      (i_opsel==3'b010) ? {31'b0, slt} :
                      (i_opsel==3'b011) ? {31'b0, slt} :
                      (i_opsel==3'b100) ? (i_op1 ^ i_op2) :
                      (i_opsel==3'b101) ? sr :
                      (i_opsel==3'b110) ? (i_op1 | i_op2) :
                                          (i_op1 & i_op2);




endmodule

`default_nettype wire

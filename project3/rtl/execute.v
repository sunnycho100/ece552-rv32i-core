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
endmodule

`default_nettype wire

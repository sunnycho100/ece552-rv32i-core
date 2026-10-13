`default_nettype none

module decode (
    input  wire        i_clk,
    input  wire        i_rst,
    input  wire [31:0] inst,
    input  wire        rd_wen,
    input  wire [31:0] rd_wdata,
    output wire [31:0] rs1_data,
    output wire [31:0] rs2_data,
    output wire [31:0] imm,
    output wire [ 2:0] funct3,
    output wire        reg_write,
    output wire        mem_read,
    output wire        mem_write,
    output wire [ 1:0] wb_sel,
    output wire        branch,
    output wire        jal,
    output wire        jalr,
    output wire        alu_src_b,
    output wire        is_u,
    output wire [ 5:0] format,
    output wire        halt,
    output wire        illegal,
    output wire        is_r,
    output wire        is_ialu,
    output wire        uses_rs1,
    output wire        uses_rs2,
    output wire [ 2:0] opsel,
    output wire        sub,
    output wire        arith,
    output wire        unsigned_
);
endmodule

`default_nettype wire

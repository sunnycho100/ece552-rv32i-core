`default_nettype none

module control (
    input  wire [31:0] inst,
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
    output wire        uses_rs2
);
endmodule

`default_nettype wire

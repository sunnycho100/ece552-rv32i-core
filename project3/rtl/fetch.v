`default_nettype none

module fetch #(
    parameter RESET_ADDR = 32'h00000000
) (
    input  wire        i_clk,
    input  wire        i_rst,
    input  wire [ 1:0] pc_sel,
    input  wire [31:0] pc_imm,
    input  wire [31:0] jalr_target,
    output wire [31:0] pc,
    output wire [31:0] pc_plus4,
    output wire [31:0] next_pc
);
endmodule

`default_nettype wire

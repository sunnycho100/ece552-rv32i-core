`default_nettype none

module writeback (
    input  wire [ 1:0] wb_sel,
    input  wire [31:0] alu_result,
    input  wire [31:0] load_data,
    input  wire [31:0] pc_plus4,
    input  wire [31:0] pc_imm,
    output wire [31:0] rd_wdata
);
endmodule

`default_nettype wire

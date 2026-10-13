`default_nettype none

module memory (
    input  wire [31:0] alu_result,
    input  wire [31:0] rs2_data,
    input  wire [ 2:0] funct3,
    input  wire        mem_read,
    input  wire        mem_write,
    input  wire [31:0] dmem_rdata,
    output wire [31:0] dmem_addr,
    output wire        dmem_ren,
    output wire        dmem_wen,
    output wire [31:0] dmem_wdata,
    output wire [ 3:0] dmem_mask,
    output wire        mem_misaligned,
    output wire [31:0] load_data
);
endmodule

`default_nettype wire

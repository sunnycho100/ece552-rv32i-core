`default_nettype none

module trap (
    input  wire        illegal,
    input  wire        mem_read,
    input  wire        mem_write,
    input  wire        mem_misaligned,
    input  wire [ 1:0] pc_sel,
    input  wire        next_pc1,
    output wire        trap
);
endmodule

`default_nettype wire

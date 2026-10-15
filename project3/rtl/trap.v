`default_nettype none

module trap (
    input  wire        illegal,        // not a valid RV32I encoding
    input  wire        mem_read,
    input  wire        mem_write,
    input  wire        mem_misaligned, // load/store address not aligned to its size
    input  wire [ 1:0] pc_sel,         // nonzero on a taken branch or jump
    input  wire        next_pc1,       // bit 1 of the next pc (bit 0 is always 0)
    output wire        trap
);
    // Taken branches and jumps must land on a 4-byte aligned target.
    assign trap = illegal ||
                  ((mem_read || mem_write) && mem_misaligned) ||
                  ((pc_sel != 2'b00) && next_pc1);
endmodule

`default_nettype wire

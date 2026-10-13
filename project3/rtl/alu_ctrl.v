`default_nettype none

module alu_ctrl (
    input  wire        is_r,
    input  wire        is_ialu,
    input  wire [ 2:0] funct3,
    input  wire        inst30,
    output wire [ 2:0] opsel,
    output wire        sub,
    output wire        arith,
    output wire        unsigned_
);
endmodule

`default_nettype wire

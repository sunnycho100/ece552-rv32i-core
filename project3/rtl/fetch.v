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
    // PC register, loads next_pc every clock
    reg [31:0] pc_q;
    assign pc = pc_q;

    // next sequential instruction (4 bytes per instruction)
    assign pc_plus4 = pc_q + 32'd4;

    // next pc mux, select comes from branch logic in execute
    // 00 = pc + 4, 01 = pc + imm (taken branch, jal), 10 = jalr target
    assign next_pc = (pc_sel == 2'b01) ? pc_imm :
                     (pc_sel == 2'b10) ? jalr_target :
                                         pc_plus4;

    always @(posedge i_clk)
    begin
        // synch active high rst, start from RESET_ADDR
        if (i_rst)
        begin
            pc_q <= RESET_ADDR;
        end
        else
        begin
            pc_q <= next_pc;
        end
    end
endmodule

`default_nettype wire

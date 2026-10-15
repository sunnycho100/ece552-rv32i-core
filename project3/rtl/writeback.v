`default_nettype none

module writeback (
    input  wire [ 1:0] wb_sel,      // rd source: 00 ALU, 01 load, 10 pc+4, 11 pc+imm
    input  wire [31:0] alu_result,
    input  wire [31:0] load_data,
    input  wire [31:0] pc_plus4,    // jal / jalr link address
    input  wire [31:0] pc_imm,      // auipc result
    output wire [31:0] rd_wdata
);
    assign rd_wdata = (wb_sel == 2'b01) ? load_data :
                      (wb_sel == 2'b10) ? pc_plus4  :
                      (wb_sel == 2'b11) ? pc_imm    :
                                          alu_result;
endmodule

`default_nettype wire

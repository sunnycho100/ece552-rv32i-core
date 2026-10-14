`default_nettype none

// Decode (ID) stage: control unit, ALU control, register file and immediate
// generator. The register file write port is driven from writeback through
// rd_wen/rd_wdata, with the destination taken from this instruction's rd
// field (single cycle, so the instruction writing back is the one decoded).

module decode (
    input  wire        i_clk,      // clock for register file writes
    input  wire        i_rst,      // sync reset, zeroes x1-x31
    input  wire [31:0] inst,       // instruction word from fetch
    input  wire        rd_wen,     // from writeback: write rd this cycle
    input  wire [31:0] rd_wdata,   // from writeback: value to write into rd
    output wire [31:0] rs1_data,   // rs1 value (x0 for U-type)
    output wire [31:0] rs2_data,   // rs2 value
    output wire [31:0] imm,        // sign-extended immediate for this format
    output wire [ 2:0] funct3,     // inst[14:12], for branch compare and load/store size
    output wire        reg_write,  // instruction writes rd
    output wire        mem_read,   // load
    output wire        mem_write,  // store
    output wire [ 1:0] wb_sel,     // rd source: 00 ALU, 01 load, 10 pc+4, 11 pc+imm
    output wire        branch,     // conditional branch
    output wire        jal,        // jal: jump to pc+imm
    output wire        jalr,       // jalr: jump to rs1+imm
    output wire        alu_src_b,  // ALU operand b: 0 = rs2, 1 = imm
    output wire        is_u,       // lui/auipc: rs1 field holds immediate bits
    output wire [ 5:0] format,     // one-hot {J, U, B, S, I, R}, picks the immediate
    output wire        halt,       // ebreak: stop the program
    output wire        illegal,    // not a valid RV32I encoding, causes a trap
    output wire        is_r,       // R-type ALU op
    output wire        is_ialu,    // I-type ALU op (addi, slli, and the works)
    output wire        uses_rs1,   // instruction really reads rs1
    output wire        uses_rs2,   // instruction really reads rs2
    output wire [ 2:0] opsel,      // ALU operation (funct3 encoding)
    output wire        sub,        // ALU subtracts instead of adds
    output wire        arith,      // ALU right shift is arithmetic (sra/srai)
    output wire        unsigned_   // ALU compare is unsigned (sltu, bltu, bgeu)
);
    assign funct3 = inst[14:12];   // shared by alu_ctrl and later stages

    // opcode -> datapath control signals, flags illegal encodings

    control u_control (
        .inst      (inst),
        .reg_write (reg_write),
        .mem_read  (mem_read),
        .mem_write (mem_write),
        .wb_sel    (wb_sel),
        .branch    (branch),
        .jal       (jal),
        .jalr      (jalr),
        .alu_src_b (alu_src_b),
        .is_u      (is_u),
        .format    (format),
        .halt      (halt),
        .illegal   (illegal),
        .is_r      (is_r),
        .is_ialu   (is_ialu),
        .uses_rs1  (uses_rs1),
        .uses_rs2  (uses_rs2)
    );

    // instruction class + funct3/inst[30] -> ALU select inputs

    alu_ctrl u_alu_ctrl (
        .is_r      (is_r),
        .is_ialu   (is_ialu),
        .funct3    (funct3),
        .inst30    (inst[30]),     // funct7 bit 5: sub / sra / srai
        .opsel     (opsel),
        .sub       (sub),
        .arith     (arith),
        .unsigned_ (unsigned_)
    );

    // rs1 address mux: U-type has immediate bits in inst[19:15], so read x0
    // instead and let the ALU compute 0 + imm for lui

    wire [4:0] rs1_raddr = is_u ? 5'd0 : inst[19:15];

    // 2 read ports, 1 write port, x0 hardwired to 0

    rf #(
        .BYPASS_EN (0)             // must be off: rd_wdata depends on rs1/rs2, so bypass would make a comb loop
    ) u_rf (
        .i_clk       (i_clk),
        .i_rst       (i_rst),
        .i_rs1_raddr (rs1_raddr),  // rs1 field, or x0 for U-type
        .o_rs1_rdata (rs1_data),
        .i_rs2_raddr (inst[24:20]), // rs2 field
        .o_rs2_rdata (rs2_data),
        .i_rd_wen    (rd_wen),
        .i_rd_waddr  (inst[11:7]), // rd field (same instruction in single cycle)
        .i_rd_wdata  (rd_wdata)
    );

    // picks and sign-extends the immediate using the one-hot format
    
    imm u_imm (
        .i_inst      (inst),
        .i_format    (format),
        .o_immediate (imm)
    );
endmodule

`default_nettype wire

`default_nettype none

// The control unit decodes the 32-bit instruction word into the datapath
// control signals. It is a case statement on the opcode that follows the
// truth table row for row. Illegal instructions are not tested, so only the
// opcode is checked; an unknown opcode gets every control forced to 0.

module control (
    input  wire [31:0] inst,       // instruction word to decode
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
    output wire        is_r,       // R-type ALU op
    output wire        is_ialu     // I-type ALU op (addi, slli, ...)
);

    wire [6:0] opcode = inst[6:0];    // instruction class

    // one control word per truth table row, x (don't care) entries set to 0
    // {reg_write, mem_read, mem_write, wb_sel[1:0], branch, jal, jalr,
    //  alu_src_b, is_u, format[5:0] (J U B S I R), halt, is_r, is_ialu}
    localparam [18:0] CTRL_R       = 19'b1_0_0_00_0_0_0_0_0_000000_0_1_0;  // rd = rs1 op rs2
    localparam [18:0] CTRL_IALU    = 19'b1_0_0_00_0_0_0_1_0_000010_0_0_1;  // rd = rs1 op imm
    localparam [18:0] CTRL_LOAD    = 19'b1_1_0_01_0_0_0_1_0_000010_0_0_0;  // rd = mem[rs1+imm]
    localparam [18:0] CTRL_STORE   = 19'b0_0_1_00_0_0_0_1_0_000100_0_0_0;  // mem[rs1+imm] = rs2
    localparam [18:0] CTRL_BRANCH  = 19'b0_0_0_00_1_0_0_0_0_001000_0_0_0;  // compare rs1, rs2; pc += imm if taken
    localparam [18:0] CTRL_JALR    = 19'b1_0_0_10_0_0_1_1_0_000010_0_0_0;  // rd = pc+4, pc = rs1+imm
    localparam [18:0] CTRL_JAL     = 19'b1_0_0_10_0_1_0_0_0_100000_0_0_0;  // rd = pc+4, pc = pc+imm
    localparam [18:0] CTRL_LUI     = 19'b1_0_0_00_0_0_0_1_1_010000_0_0_0;  // rd = x0 + imm through the ALU
    localparam [18:0] CTRL_AUIPC   = 19'b1_0_0_11_0_0_0_0_1_010000_0_0_0;  // rd = pc + imm
    localparam [18:0] CTRL_EBREAK  = 19'b0_0_0_00_0_0_0_0_0_000000_1_0_0;  // halt only, no writes
    localparam [18:0] CTRL_NONE    = 19'b0_0_0_00_0_0_0_0_0_000000_0_0_0;  // unknown opcode: no writes, jumps or halt

    reg [18:0] ctrl;  // control word picked for this instruction
    always @(*) begin
        case (opcode)
            7'b0110011: ctrl = CTRL_R;                                  // OP (R-type)
            7'b0010011: ctrl = CTRL_IALU;                               // OP-IMM
            7'b0000011: ctrl = CTRL_LOAD;                               // LOAD
            7'b0100011: ctrl = CTRL_STORE;                              // STORE
            7'b1100011: ctrl = CTRL_BRANCH;                             // BRANCH
            7'b1100111: ctrl = CTRL_JALR;                               // JALR
            7'b1101111: ctrl = CTRL_JAL;                                // JAL
            7'b0110111: ctrl = CTRL_LUI;                                // LUI
            7'b0010111: ctrl = CTRL_AUIPC;                              // AUIPC
            7'b1110011: ctrl = CTRL_EBREAK;                             // SYSTEM (ebreak is the only one used)
            default:    ctrl = CTRL_NONE;                               // unknown opcode
        endcase
    end

    // unpack the control word onto the output ports (same order as above)
    assign {reg_write, mem_read, mem_write, wb_sel, branch, jal, jalr,
            alu_src_b, is_u, format, halt, is_r, is_ialu} = ctrl;
endmodule

`default_nettype wire

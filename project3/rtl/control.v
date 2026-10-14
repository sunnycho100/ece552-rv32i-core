`default_nettype none

// The control unit decodes the 32-bit instruction word into the datapath
// control signals. It is a case statement on the opcode that follows the
// truth table row for row. It also checks funct3, funct7 and the rest of 
// the word, so any encoding that is not one of the 37 RV32I instructions 
// or ebreak comes out as illegal, with every write, jump and halt control 
// forced to 0.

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
    output wire        illegal,    // not a valid RV32I encoding, causes a trap
    output wire        is_r,       // R-type ALU op
    output wire        is_ialu,    // I-type ALU op (addi, slli, ...)
    output wire        uses_rs1,   // instruction really reads rs1
    output wire        uses_rs2    // instruction really reads rs2
);


    wire [6:0] opcode = inst[6:0];    // instruction class
    wire [2:0] funct3 = inst[14:12];  // operation within the class
    wire [6:0] funct7 = inst[31:25];  // extra op bits for R-type and shifts

    wire f7_zero = (funct7 == 7'b0000000);   // normal funct7 (add, srl, slli, ...)
    wire f7_alt  = (funct7 == 7'b0100000);   // inst[30] set: SUB, SRA, SRAI



    // legality checks inside each valid opcode
    // R-type: funct7 is 0, or 0100000 for SUB (000) and SRA (101) only

    wire r_ok      = f7_zero | (f7_alt & ((funct3 == 3'b000) | (funct3 == 3'b101)));

    // I-ALU: shifts carry funct7 in imm[11:5], every other funct3 is a plain immediate
    wire ialu_ok   = (funct3 == 3'b001) ? f7_zero :
                     (funct3 == 3'b101) ? (f7_zero | f7_alt) : 1'b1;

    // loads: lb lh lw lbu lhu (011, 110, 111 are not RV32I)
    wire load_ok   = (funct3 != 3'b011) & (funct3 != 3'b110) & (funct3 != 3'b111);

    // stores: sb sh sw
    wire store_ok  = (funct3 == 3'b000) | (funct3 == 3'b001) | (funct3 == 3'b010);

    // branches: beq bne blt bge bltu bgeu (010, 011 unused)
    wire branch_ok = (funct3 != 3'b010) & (funct3 != 3'b011);

    // jalr: only funct3 000 is defined
    wire jalr_ok   = (funct3 == 3'b000);

    // ebreak is the only system instruction supported, and only as the exact word
    wire is_ebreak = (inst == 32'h00100073);

    // one control word per truth table row, x (don't care) entries set to 0
    // {reg_write, mem_read, mem_write, wb_sel[1:0], branch, jal, jalr,
    //  alu_src_b, is_u, format[5:0] (J U B S I R), halt, illegal,
    //  is_r, is_ialu, uses_rs1, uses_rs2}
    
    localparam [21:0] CTRL_R       = 22'b1_0_0_00_0_0_0_0_0_000000_0_0_1_0_1_1;  // rd = rs1 op rs2
    localparam [21:0] CTRL_IALU    = 22'b1_0_0_00_0_0_0_1_0_000010_0_0_0_1_1_0;  // rd = rs1 op imm
    localparam [21:0] CTRL_LOAD    = 22'b1_1_0_01_0_0_0_1_0_000010_0_0_0_0_1_0;  // rd = mem[rs1+imm]
    localparam [21:0] CTRL_STORE   = 22'b0_0_1_00_0_0_0_1_0_000100_0_0_0_0_1_1;  // mem[rs1+imm] = rs2
    localparam [21:0] CTRL_BRANCH  = 22'b0_0_0_00_1_0_0_0_0_001000_0_0_0_0_1_1;  // compare rs1, rs2; pc += imm if taken
    localparam [21:0] CTRL_JALR    = 22'b1_0_0_10_0_0_1_1_0_000010_0_0_0_0_1_0;  // rd = pc+4, pc = rs1+imm
    localparam [21:0] CTRL_JAL     = 22'b1_0_0_10_0_1_0_0_0_100000_0_0_0_0_0_0;  // rd = pc+4, pc = pc+imm
    localparam [21:0] CTRL_LUI     = 22'b1_0_0_00_0_0_0_1_1_010000_0_0_0_0_0_0;  // rd = x0 + imm through the ALU
    localparam [21:0] CTRL_AUIPC   = 22'b1_0_0_11_0_0_0_0_1_010000_0_0_0_0_0_0;  // rd = pc + imm
    localparam [21:0] CTRL_EBREAK  = 22'b0_0_0_00_0_0_0_0_0_000000_1_0_0_0_0_0;  // halt only, no writes
    localparam [21:0] CTRL_ILLEGAL = 22'b0_0_0_00_0_0_0_0_0_000000_0_1_0_0_0_0;  // trap, all writes and jumps off

    reg [21:0] ctrl;  // control word picked for this instruction
    always @(*) begin
        case (opcode)
            7'b0110011: ctrl = r_ok      ? CTRL_R      : CTRL_ILLEGAL;  // OP (R-type)
            7'b0010011: ctrl = ialu_ok   ? CTRL_IALU   : CTRL_ILLEGAL;  // OP-IMM
            7'b0000011: ctrl = load_ok   ? CTRL_LOAD   : CTRL_ILLEGAL;  // LOAD
            7'b0100011: ctrl = store_ok  ? CTRL_STORE  : CTRL_ILLEGAL;  // STORE
            7'b1100011: ctrl = branch_ok ? CTRL_BRANCH : CTRL_ILLEGAL;  // BRANCH
            7'b1100111: ctrl = jalr_ok   ? CTRL_JALR   : CTRL_ILLEGAL;  // JALR
            7'b1101111: ctrl = CTRL_JAL;                                // JAL, no funct3
            7'b0110111: ctrl = CTRL_LUI;                                // LUI, no funct3
            7'b0010111: ctrl = CTRL_AUIPC;                              // AUIPC, no funct3
            7'b1110011: ctrl = is_ebreak ? CTRL_EBREAK : CTRL_ILLEGAL;  // SYSTEM (ebreak only)
            default:    ctrl = CTRL_ILLEGAL;                            // unknown opcode
        endcase
    end

    // unpack the control word onto the output ports (same order as above)
    assign {reg_write, mem_read, mem_write, wb_sel, branch, jal, jalr,
            alu_src_b, is_u, format, halt, illegal,
            is_r, is_ialu, uses_rs1, uses_rs2} = ctrl;
endmodule

`default_nettype wire

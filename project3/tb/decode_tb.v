`default_nettype none

// test bench for decode.v (control.v, alu_ctrl.v, rf.v and imm.v inside it)
//
// cd project3/tb
// iverilog -Wall -o decode_sim ../rtl/decode.v ../rtl/control.v \
//     ../rtl/alu_ctrl.v ../rtl/imm.v ../rtl/rf.v decode_tb.v && vvp decode_sim
module decode_tb;

    // inputs
    reg        clk, rst;
    reg [31:0] inst;
    reg        rd_wen;
    reg [31:0] rd_wdata;

    // outputs
    wire [31:0] rs1_data, rs2_data, imm;
    wire [ 2:0] funct3, opsel;
    wire [ 1:0] wb_sel;
    wire [ 5:0] format;
    wire        reg_write, mem_read, mem_write, branch, jal, jalr;
    wire        alu_src_b, is_u, halt, is_r, is_ialu;
    wire        sub, arith, unsigned_;

    // number of failed checks, printed in the summary at the end
    integer errors;

    decode iDUT (
        .i_clk     (clk),
        .i_rst     (rst),
        .inst      (inst),
        .rd_wen    (rd_wen),
        .rd_wdata  (rd_wdata),
        .rs1_data  (rs1_data),
        .rs2_data  (rs2_data),
        .imm       (imm),
        .funct3    (funct3),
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
        .is_r      (is_r),
        .is_ialu   (is_ialu),
        .opsel     (opsel),
        .sub       (sub),
        .arith     (arith),
        .unsigned_ (unsigned_)
    );

    // all control outputs packed in the same order as the rows below
    wire [18:0] ctrl = {reg_write, mem_read, mem_write, wb_sel, branch, jal, jalr,
                        alu_src_b, is_u, format, halt, is_r, is_ialu};
    // {opsel[2:0], sub, arith, unsigned_}
    wire [5:0]  aluc = {opsel, sub, arith, unsigned_};

    // expected rows, typed in from the path traces truth table (x -> 0)
    // RW MR MW WB Br Jal Jalr SrcB isU Format Halt is_r is_ialu
    localparam [18:0] CTRL_R       = 19'b1_0_0_00_0_0_0_0_0_000000_0_1_0;
    localparam [18:0] CTRL_IALU    = 19'b1_0_0_00_0_0_0_1_0_000010_0_0_1;
    localparam [18:0] CTRL_LOAD    = 19'b1_1_0_01_0_0_0_1_0_000010_0_0_0;
    localparam [18:0] CTRL_STORE   = 19'b0_0_1_00_0_0_0_1_0_000100_0_0_0;
    localparam [18:0] CTRL_BRANCH  = 19'b0_0_0_00_1_0_0_0_0_001000_0_0_0;
    localparam [18:0] CTRL_JALR    = 19'b1_0_0_10_0_0_1_1_0_000010_0_0_0;
    localparam [18:0] CTRL_JAL     = 19'b1_0_0_10_0_1_0_0_0_100000_0_0_0;
    localparam [18:0] CTRL_LUI     = 19'b1_0_0_00_0_0_0_1_1_010000_0_0_0;
    localparam [18:0] CTRL_AUIPC   = 19'b1_0_0_11_0_0_0_0_1_010000_0_0_0;
    localparam [18:0] CTRL_EBREAK  = 19'b0_0_0_00_0_0_0_0_0_000000_1_0_0;
    localparam [18:0] CTRL_NONE    = 19'b0_0_0_00_0_0_0_0_0_000000_0_0_0;

    // Applies one instruction word and compares every control output, the
    // ALU control and the immediate. Encodings and immediates come from
    // a script checked against the sample words in the path traces doc.
    task check;
        input [31:0]  word;
        input [18:0]  exp_ctrl;
        input [5:0]   exp_alu;
        input [31:0]  exp_imm;
        input [511:0] name;     // label for the printout (up to 64 chars)
        begin
            inst = word;
            #1;
            if (ctrl !== exp_ctrl || aluc !== exp_alu || imm !== exp_imm || funct3 !== word[14:12]) begin
                $display("FAIL: %0s  inst=%h", name, word);
                $display("      ctrl expected=%b actual=%b", exp_ctrl, ctrl);
                $display("      alu  expected=%b actual=%b", exp_alu, aluc);
                $display("      imm  expected=%h actual=%h", exp_imm, imm);
                errors = errors + 1;
            end
            else
                $display("pass: %0s", name);
        end
    endtask

    // Unknown opcodes must force every control to 0. The immediate must be
    // 0 too (format 000000), so no X leaks out.
    task check_none;
        input [31:0]  word;
        input [511:0] name;
        begin
            inst = word;
            #1;
            if (ctrl !== CTRL_NONE || imm !== 32'h0) begin
                $display("FAIL: unknown opcode %0s  inst=%h  ctrl=%b  imm=%h", name, word, ctrl, imm);
                errors = errors + 1;
            end
            else
                $display("pass: unknown opcode %0s", name);
        end
    endtask

    // Writes data into the register named by word[11:7] at the next clock
    // edge, the same way writeback drives decode in the hart.
    task write_reg;
        input [31:0] word;
        input        wen;
        input [31:0] data;
        begin
            @(negedge clk);
            inst     = word;
            rd_wen   = wen;
            rd_wdata = data;
            @(posedge clk);
            #1;
            rd_wen   = 1'b0;
        end
    endtask

    // Compares the two register file read ports for one instruction word.
    task check_read;
        input [31:0]  word;
        input [31:0]  exp_rs1;
        input [31:0]  exp_rs2;
        input [511:0] name;
        begin
            inst = word;
            #1;
            if (rs1_data !== exp_rs1 || rs2_data !== exp_rs2) begin
                $display("FAIL: %0s  rs1 expected=%h actual=%h  rs2 expected=%h actual=%h",
                         name, exp_rs1, rs1_data, exp_rs2, rs2_data);
                errors = errors + 1;
            end
            else
                $display("pass: %0s", name);
        end
    endtask

    always
        #5 clk = ~clk;

    initial begin
        errors   = 0;
        clk      = 0;
        rst      = 1;
        rd_wen   = 0;
        rd_wdata = 32'h0;
        inst     = 32'h00000013;    // nop

        // synchronous reset clears the register file
        @(posedge clk);
        #1;
        rst = 0;

        // all 37 RV32I instructions and ebreak
        check(32'h007302B3, CTRL_R,       6'b000000, 32'h00000000, "add x5, x6, x7");
        check(32'h407302B3, CTRL_R,       6'b000110, 32'h00000000, "sub x5, x6, x7");
        check(32'h007312B3, CTRL_R,       6'b001000, 32'h00000000, "sll x5, x6, x7");
        check(32'h007322B3, CTRL_R,       6'b010000, 32'h00000000, "slt x5, x6, x7");
        check(32'h007332B3, CTRL_R,       6'b011001, 32'h00000000, "sltu x5, x6, x7");
        check(32'h007342B3, CTRL_R,       6'b100000, 32'h00000000, "xor x5, x6, x7");
        check(32'h007352B3, CTRL_R,       6'b101000, 32'h00000000, "srl x5, x6, x7");
        check(32'h407352B3, CTRL_R,       6'b101110, 32'h00000000, "sra x5, x6, x7");
        check(32'h007362B3, CTRL_R,       6'b110001, 32'h00000000, "or x5, x6, x7");
        check(32'h007372B3, CTRL_R,       6'b111001, 32'h00000000, "and x5, x6, x7");
        // negative I immediates set inst[30] but must never subtract
        check(32'hFFF30293, CTRL_IALU,    6'b000010, 32'hFFFFFFFF, "addi x5, x6, -1");
        check(32'h7FF30293, CTRL_IALU,    6'b000010, 32'h000007FF, "addi x5, x6, 2047");
        check(32'h80032293, CTRL_IALU,    6'b010000, 32'hFFFFF800, "slti x5, x6, -2048");
        check(32'h7FF33293, CTRL_IALU,    6'b011011, 32'h000007FF, "sltiu x5, x6, 2047");
        check(32'hFFF34293, CTRL_IALU,    6'b100010, 32'hFFFFFFFF, "xori x5, x6, -1");
        check(32'h0F036293, CTRL_IALU,    6'b110001, 32'h000000F0, "ori x5, x6, 240");
        check(32'hF0F37293, CTRL_IALU,    6'b111011, 32'hFFFFFF0F, "andi x5, x6, -241");
        check(32'h01F31293, CTRL_IALU,    6'b001000, 32'h0000001F, "slli x5, x6, 31");
        check(32'h00135293, CTRL_IALU,    6'b101000, 32'h00000001, "srli x5, x6, 1");
        check(32'h41F35293, CTRL_IALU,    6'b101010, 32'h0000041F, "srai x5, x6, 31");
        // loads, stores, jalr and lui are forced to ADD (opsel 000, sub 0)
        check(32'hFFF30283, CTRL_LOAD,    6'b000010, 32'hFFFFFFFF, "lb x5, -1(x6)");
        check(32'h00231283, CTRL_LOAD,    6'b000000, 32'h00000002, "lh x5, 2(x6)");
        check(32'h00832283, CTRL_LOAD,    6'b000000, 32'h00000008, "lw x5, 8(x6)");
        check(32'h7FF34283, CTRL_LOAD,    6'b000010, 32'h000007FF, "lbu x5, 2047(x6)");
        check(32'h80035283, CTRL_LOAD,    6'b000000, 32'hFFFFF800, "lhu x5, -2048(x6)");
        check(32'hFE730FA3, CTRL_STORE,   6'b000010, 32'hFFFFFFFF, "sb x7, -1(x6)");
        check(32'h00731123, CTRL_STORE,   6'b000000, 32'h00000002, "sh x7, 2(x6)");
        check(32'h00732623, CTRL_STORE,   6'b000000, 32'h0000000C, "sw x7, 12(x6)");
        check(32'h80732023, CTRL_STORE,   6'b000000, 32'hFFFFF800, "sw x7, -2048(x6)");
        // branches only use eq/slt, but i_unsigned must be set for bltu/bgeu
        check(32'hFE730CE3, CTRL_BRANCH,  6'b000010, 32'hFFFFFFF8, "beq x6, x7, -8");
        check(32'h00731863, CTRL_BRANCH,  6'b000000, 32'h00000010, "bne x6, x7, 16");
        check(32'h80734063, CTRL_BRANCH,  6'b000000, 32'hFFFFF000, "blt x6, x7, -4096");
        check(32'h7E735FE3, CTRL_BRANCH,  6'b000010, 32'h00000FFE, "bge x6, x7, 4094");
        check(32'h007360E3, CTRL_BRANCH,  6'b000001, 32'h00000800, "bltu x6, x7, 2048");
        check(32'hFE737FE3, CTRL_BRANCH,  6'b000011, 32'hFFFFFFFE, "bgeu x6, x7, -2");
        check(32'hFFC280E7, CTRL_JALR,    6'b000010, 32'hFFFFFFFC, "jalr x1, -4(x5)");
        check(32'h00008067, CTRL_JALR,    6'b000000, 32'h00000000, "jalr x0, 0(x1) (ret)");
        check(32'h010000EF, CTRL_JAL,     6'b000000, 32'h00000010, "jal x1, 16");
        check(32'h8000006F, CTRL_JAL,     6'b000000, 32'hFFF00000, "jal x0, -1048576");
        check(32'h123452B7, CTRL_LUI,     6'b000000, 32'h12345000, "lui x5, 0x12345");
        check(32'hFFFFF0B7, CTRL_LUI,     6'b000011, 32'hFFFFF000, "lui x1, 0xfffff");
        check(32'h80000297, CTRL_AUIPC,   6'b000000, 32'h80000000, "auipc x5, 0x80000");
        check(32'h00100073, CTRL_EBREAK,  6'b000000, 32'h00000000, "ebreak");

        // unknown opcodes (illegal instructions are not tested, so only
        // the opcode is decoded)
        check_none(32'h00000000, "all zeros");
        check_none(32'hFFFFFFFF, "all ones");
        check_none(32'h0000000F, "fence");
        check_none(32'h0000005B, "custom-2 opcode");

        // register file through decode
        // addi x8, x0, 0 -> rd = 8; addi x9, x0, 0 -> rd = 9
        write_reg(32'h00000413, 1'b1, 32'hDEADBEEF);
        write_reg(32'h00000493, 1'b1, 32'h00C0FFEE);
        check_read(32'h009402B3, 32'hDEADBEEF, 32'h00C0FFEE, "add x5, x8, x9 reads x8 and x9");
        check_read(32'h008482B3, 32'h00C0FFEE, 32'hDEADBEEF, "add x5, x9, x8 reads x9 and x8");
        // lui x5, 0x12345 has 01000 (x8) in inst[19:15]; isU must read x0 instead
        check_read(32'h123452B7, 32'h00000000, 32'h00000000, "lui x5, 0x12345 reads x0, not x8");
        // auipc x5, 0x12345: same bits, also U-type
        check_read(32'h12345297, 32'h00000000, 32'h00000000, "auipc x5, 0x12345 reads x0, not x8");
        // rd_wen = 0 must not write (rd = 8)
        write_reg(32'h00000413, 1'b0, 32'h11111111);
        check_read(32'h00040033, 32'hDEADBEEF, 32'h00000000, "no write when rd_wen = 0");
        // writes to x0 are ignored (addi x0, x0, 0)
        write_reg(32'h00000013, 1'b1, 32'h12345678);
        check_read(32'h000002B3, 32'h00000000, 32'h00000000, "x0 stays 0 after a write");
        // reset clears the registers again
        @(negedge clk);
        rst = 1;
        @(posedge clk);
        #1;
        rst = 0;
        check_read(32'h009402B3, 32'h00000000, 32'h00000000, "reset clears x8 and x9");

        if (errors == 0)
            $display("\nYAHOO! All tests have passed!");
        else
            $display("\n%0d test(s) FAILED", errors);
        $finish();
    end

endmodule

`default_nettype wire

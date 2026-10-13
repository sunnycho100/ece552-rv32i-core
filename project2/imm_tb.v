`default_nettype none
`include "imm.v"

// test bench to test and debug imm.v
module imm_tb;

    // inputs and constants
    reg [31:0] i_inst;
    reg [5:0] i_format;
    reg [20:0] exp_op; // expected output

    // outputs (wire)
    wire [31:0] o_imm;

    // number of failed checks, printed in the summary at the end
    integer errors;

    // declare the module and ports
    imm iDUT (
        .i_inst(i_inst),
        .i_format(i_format),
        .o_immediate(o_imm)
    );

    // Applies one instruction in one format, waits for the combinational
    // output to settle, and compares the full 32-bit immediate.
    // Encodings come from real instructions (same hex Venus shows).
    task check;
        input [5:0]   fmt;
        input [31:0]  inst;
        input [31:0]  expected;
        input [255:0] name;     // label for the printout
        begin
            i_format = fmt;
            i_inst   = inst;
            #20;
            if (o_imm !== expected) begin
                $display("FAIL: %0s  inst=%h  expected=%h  actual=%h",
                         name, inst, expected, o_imm);
                errors = errors + 1;
            end
            else
                $display("pass: %0s", name);
        end
    endtask

    initial begin
        errors = 0;

        // test i
        i_format = 6'b000010;
        #20;

        // check sign extension pos and neg

        // pos check
        // sign extends usign 31st bit.
        i_inst = 32'h7000_0000;
        exp_op = 21'h00_0000;
        // 0111 so pos, i_inst [30:20] will be
        // 1110_0000_000
        #20; // should update the o_immediate

        // check sign extension
        if (o_imm[31:11] != 21'h00_0000) 
        begin
            $display("FAIL: imm_i pos sign extension failed.\n");
            $display("EXPECTED: %d\n", exp_op);
            $display("ACTUAL: %d\n", o_imm[31:11]);
            errors = errors + 1;
        end
        else
        begin
            // only going to include once for like testing purposes
            $display("imm_i pos sign extension test passed.\n");
        end

        // neg check
        // bit 31 = 1, so the upper 21 bits should all be 1s
        i_inst = 32'h8000_0000;
        exp_op = 21'h1F_FFFF;
        #20;

        // !== also catches x/z outputs (allowed in testbenches)
        if (o_imm[31:11] !== exp_op)
        begin
            $display("FAIL: imm_i neg sign extension failed.\n");
            $display("EXPECTED: %h\n", exp_op);
            $display("ACTUAL: %h\n", o_imm[31:11]);
            errors = errors + 1;
        end
        else
        begin
            $display("imm_i neg sign extension test passed.\n");
        end


        // Full-value checks from here on. Each format gets a positive case,
        // a negative case (sign extension), and where the format scatters
        // bits, a case that isolates one oddly placed bit.
        // Format one-hot: [1] I, [2] S, [3] B, [4] U, [5] J

        // test i (full 32 bits, not just the upper bits)
        check(6'b000010, 32'h0200_0393, 32'h0000_0020, "I  addi t2, zero, 32");
        check(6'b000010, 32'hFFF0_0293, 32'hFFFF_FFFF, "I  addi t0, zero, -1");
        // rd/rs1/funct3/opcode bits all 1s must not leak into the immediate
        check(6'b000010, 32'h000F_FFFF, 32'h0000_0000, "I  non-imm bits ignored");

        // test s: imm[11:5] = inst[31:25], imm[4:0] = inst[11:7]
        check(6'b000100, 32'h0051_2423, 32'h0000_0008, "S  sw t0, 8(sp)");
        check(6'b000100, 32'hFE51_2E23, 32'hFFFF_FFFC, "S  sw t0, -4(sp)");

        // test b: imm[12] = inst[31], imm[11] = inst[7],
        //         imm[10:5] = inst[30:25], imm[4:1] = inst[11:8], imm[0] = 0
        check(6'b001000, 32'h0000_0863, 32'h0000_0010, "B  beq zero, zero, +16");
        check(6'b001000, 32'hFE00_0CE3, 32'hFFFF_FFF8, "B  beq zero, zero, -8");
        // only inst[7] set (besides opcode): lands in imm[11], not imm[0]
        check(6'b001000, 32'h0000_00E3, 32'h0000_0800, "B  imm[11] from inst[7]");

        // test u: imm[31:12] = inst[31:12], lower 12 bits zero
        check(6'b010000, 32'h1234_52B7, 32'h1234_5000, "U  lui t0, 0x12345");
        check(6'b010000, 32'hFFFF_F2B7, 32'hFFFF_F000, "U  lui t0, 0xFFFFF");

        // test j: imm[20] = inst[31], imm[19:12] = inst[19:12],
        //         imm[11] = inst[20], imm[10:1] = inst[30:21], imm[0] = 0
        check(6'b100000, 32'h0080_006F, 32'h0000_0008, "J  jal zero, +8");
        check(6'b100000, 32'hFFDF_F06F, 32'hFFFF_FFFC, "J  jal zero, -4");
        // isolate the two scrambled fields
        check(6'b100000, 32'h0010_006F, 32'h0000_0800, "J  imm[11] from inst[20]");
        check(6'b100000, 32'h0000_106F, 32'h0000_1000, "J  imm[12] from inst[12]");

        if (errors == 0)
            $display("\nYAHOO! All tests have passed!");
        else
            $display("\n%0d test(s) FAILED", errors);
        $finish();

    end



endmodule
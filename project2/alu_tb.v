`default_nettype none
`include "alu.v"

// Compares alu.v against a reference model written with plain Verilog
// operators (*, >>>, $signed are fine here: testbenches are exempt from the
// course rules). Runs hand-picked edge cases, then random vectors.
module alu_tb;

    reg  [2:0]  i_opsel;
    reg         i_sub, i_unsigned, i_arith;
    reg  [31:0] i_op1, i_op2;
    wire [31:0] o_result;
    wire        o_eq, o_slt;

    integer errors;
    integer n;

    alu iDUT (
        .i_opsel(i_opsel),
        .i_sub(i_sub),
        .i_unsigned(i_unsigned),
        .i_arith(i_arith),
        .i_op1(i_op1),
        .i_op2(i_op2),
        .o_result(o_result),
        .o_eq(o_eq),
        .o_slt(o_slt)
    );

    // Reference model for the result.
    function [31:0] ref_result;
        input [2:0]  op;
        input        sub, uns, arith;
        input [31:0] a, b;
        reg   [31:0] sra;
        begin
            // Computed on its own line: inside a ternary with an unsigned
            // branch, $signed(a) >>> n becomes unsigned and zero-fills.
            sra = $signed(a) >>> b[4:0];
            case (op)
                3'b000: ref_result = sub ? a - b : a + b;
                3'b001: ref_result = a << b[4:0];
                3'b010,
                3'b011: ref_result = uns ? (a < b) : ($signed(a) < $signed(b));
                3'b100: ref_result = a ^ b;
                3'b101: ref_result = arith ? sra : (a >> b[4:0]);
                3'b110: ref_result = a | b;
                3'b111: ref_result = a & b;
            endcase
        end
    endfunction

    // Applies one input set and checks all three outputs.
    task check;
        input [2:0]  op;
        input        sub, uns, arith;
        input [31:0] a, b;
        reg   [31:0] exp_res;
        reg          exp_eq, exp_slt;
        begin
            i_opsel = op; i_sub = sub; i_unsigned = uns; i_arith = arith;
            i_op1 = a; i_op2 = b;
            #1;
            exp_res = ref_result(op, sub, uns, arith, a, b);
            exp_eq  = (a == b);
            exp_slt = uns ? (a < b) : ($signed(a) < $signed(b));
            if (o_result !== exp_res || o_eq !== exp_eq || o_slt !== exp_slt) begin
                $display("FAIL: op=%b sub=%b uns=%b arith=%b a=%h b=%h | result %h (exp %h) eq %b (exp %b) slt %b (exp %b)",
                         op, sub, uns, arith, a, b, o_result, exp_res, o_eq, exp_eq, o_slt, exp_slt);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors = 0;

        // add / sub, including wraparound
        check(3'b000, 0, 0, 0, 32'd5,         32'd7);
        check(3'b000, 0, 0, 0, 32'hFFFF_FFFF, 32'd1);          // wraps to 0
        check(3'b000, 1, 0, 0, 32'd5,         32'd7);          // -2
        check(3'b000, 1, 0, 0, 32'h8000_0000, 32'd1);          // wraps to max positive

        // set less than: signed vs unsigned disagree when signs differ
        check(3'b010, 0, 0, 0, 32'hFFFF_FFFF, 32'd1);          // -1 < 1 signed: 1
        check(3'b010, 0, 1, 0, 32'hFFFF_FFFF, 32'd1);          // unsigned: 0
        check(3'b011, 0, 0, 0, 32'd1,         32'hFFFF_FFFF);  // 1 < -1 signed: 0
        check(3'b011, 0, 1, 0, 32'd1,         32'hFFFF_FFFF);  // unsigned: 1
        check(3'b010, 0, 0, 0, 32'h8000_0000, 32'h7FFF_FFFF);  // most negative < most positive
        check(3'b010, 0, 0, 0, 32'd9,         32'd9);          // equal: slt 0, eq 1

        // shifts: amount comes from op2[4:0] only
        check(3'b001, 0, 0, 0, 32'h0000_0001, 32'd31);
        check(3'b001, 0, 0, 0, 32'h0000_0001, 32'd32);         // 32 -> shamt 0
        check(3'b101, 0, 0, 0, 32'h8000_0000, 32'd4);          // logical: zero fill
        check(3'b101, 0, 0, 1, 32'h8000_0000, 32'd4);          // arithmetic: sign fill
        check(3'b101, 0, 0, 1, 32'h7000_0000, 32'd4);          // arithmetic, positive
        check(3'b101, 0, 0, 1, 32'hFFFF_FFFF, 32'd31);

        // logic
        check(3'b100, 0, 0, 0, 32'hF0F0_F0F0, 32'hFF00_FF00);
        check(3'b110, 0, 0, 0, 32'hF0F0_F0F0, 32'h0F0F_0000);
        check(3'b111, 0, 0, 0, 32'hF0F0_F0F0, 32'hFF00_FF00);

        // random: every opcode and control bit combination
        for (n = 0; n < 20000; n = n + 1)
            check($random, $random, $random, $random, $random, $random);

        if (errors == 0)
            $display("ALU: all tests passed");
        else
            $display("ALU: %0d test(s) FAILED", errors);
        $finish;
    end

endmodule

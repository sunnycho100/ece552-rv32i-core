`default_nettype none
`include "rf.v"

// Tests rf.v in both modes at once: one instance without bypass, one with.
// Both get the same inputs; only their read outputs are checked separately.
module rf_tb;

    reg         i_clk, i_rst;
    reg  [4:0]  i_rs1_raddr, i_rs2_raddr, i_rd_waddr;
    reg         i_rd_wen;
    reg  [31:0] i_rd_wdata;
    wire [31:0] nb_rs1, nb_rs2;   // no-bypass instance outputs
    wire [31:0] by_rs1, by_rs2;   // bypass instance outputs

    integer errors;
    integer n;

    rf #(.BYPASS_EN(0)) iNB (
        .i_clk(i_clk), .i_rst(i_rst),
        .i_rs1_raddr(i_rs1_raddr), .o_rs1_rdata(nb_rs1),
        .i_rs2_raddr(i_rs2_raddr), .o_rs2_rdata(nb_rs2),
        .i_rd_wen(i_rd_wen), .i_rd_waddr(i_rd_waddr), .i_rd_wdata(i_rd_wdata)
    );

    rf #(.BYPASS_EN(1)) iBY (
        .i_clk(i_clk), .i_rst(i_rst),
        .i_rs1_raddr(i_rs1_raddr), .o_rs1_rdata(by_rs1),
        .i_rs2_raddr(i_rs2_raddr), .o_rs2_rdata(by_rs2),
        .i_rd_wen(i_rd_wen), .i_rd_waddr(i_rd_waddr), .i_rd_wdata(i_rd_wdata)
    );

    always #5 i_clk = ~i_clk;

    // Compares one read port against an expected value.
    task expect;
        input [31:0]  actual;
        input [31:0]  expected;
        input [255:0] name;
        begin
            if (actual !== expected) begin
                $display("FAIL: %0s  expected=%h  actual=%h", name, expected, actual);
                errors = errors + 1;
            end
        end
    endtask

    // Sets up a write that lands on the next rising edge.
    task write;
        input [4:0]  addr;
        input [31:0] data;
        begin
            i_rd_wen = 1; i_rd_waddr = addr; i_rd_wdata = data;
            @(posedge i_clk); #1;
            i_rd_wen = 0;
        end
    endtask

    initial begin
        errors = 0;
        i_clk = 0; i_rst = 1;
        i_rd_wen = 0; i_rd_waddr = 0; i_rd_wdata = 0;
        i_rs1_raddr = 0; i_rs2_raddr = 0;
        @(posedge i_clk); #1;
        i_rst = 0;

        // reset clears everything
        i_rs1_raddr = 5; i_rs2_raddr = 31; #1;
        expect(nb_rs1, 32'd0, "reset x5");
        expect(nb_rs2, 32'd0, "reset x31");

        // basic write then read on both ports
        write(5, 32'hDEAD_BEEF);
        write(31, 32'h1234_5678);
        i_rs1_raddr = 5; i_rs2_raddr = 31; #1;
        expect(nb_rs1, 32'hDEAD_BEEF, "x5 port1");
        expect(nb_rs2, 32'h1234_5678, "x31 port2");
        expect(by_rs1, 32'hDEAD_BEEF, "x5 port1 (bypass inst)");

        // both ports reading the same register
        i_rs1_raddr = 5; i_rs2_raddr = 5; #1;
        expect(nb_rs2, 32'hDEAD_BEEF, "x5 port2");

        // x0: writes ignored, always reads 0, in both modes
        write(0, 32'hFFFF_FFFF);
        i_rs1_raddr = 0; i_rs2_raddr = 0; #1;
        expect(nb_rs1, 32'd0, "x0 after write");
        expect(by_rs1, 32'd0, "x0 after write (bypass inst)");
        // x0 with a write in flight: bypass must not forward it
        i_rd_wen = 1; i_rd_waddr = 0; i_rd_wdata = 32'hFFFF_FFFF; #1;
        expect(by_rs1, 32'd0, "x0 not bypassed");
        i_rd_wen = 0;

        // write disabled: no change
        i_rd_wen = 0; i_rd_waddr = 5; i_rd_wdata = 32'h0BAD_0BAD;
        @(posedge i_clk); #1;
        i_rs1_raddr = 5; #1;
        expect(nb_rs1, 32'hDEAD_BEEF, "wen=0 keeps x5");

        // same-cycle write + read: the key difference between modes
        i_rs1_raddr = 7; i_rs2_raddr = 5;
        i_rd_wen = 1; i_rd_waddr = 7; i_rd_wdata = 32'hCAFE_F00D; #1;
        expect(nb_rs1, 32'd0,          "no bypass: old value before edge");
        expect(by_rs1, 32'hCAFE_F00D,  "bypass: new value before edge");
        expect(by_rs2, 32'hDEAD_BEEF,  "bypass: other port unaffected");
        @(posedge i_clk); #1;
        i_rd_wen = 0; #1;
        expect(nb_rs1, 32'hCAFE_F00D,  "no bypass: new value after edge");

        // synchronous reset clears written registers
        i_rst = 1; @(posedge i_clk); #1; i_rst = 0;
        i_rs1_raddr = 5; i_rs2_raddr = 7; #1;
        expect(nb_rs1, 32'd0, "reset clears x5");
        expect(nb_rs2, 32'd0, "reset clears x7");

        // every register holds its own value
        for (n = 1; n < 32; n = n + 1)
            write(n, n * 32'h0101_0101);
        for (n = 0; n < 32; n = n + 1) begin
            i_rs1_raddr = n; #1;
            expect(nb_rs1, (n == 0) ? 32'd0 : n * 32'h0101_0101, "all regs");
        end

        if (errors == 0)
            $display("RF: all tests passed");
        else
            $display("RF: %0d test(s) FAILED", errors);
        $finish;
    end

endmodule

`default_nettype none

module hazard_detection (
    input  wire       i_id_valid,
    input  wire       i_rs1_used,
    input  wire       i_rs2_used,
    input  wire [4:0] i_rs1,
    input  wire [4:0] i_rs2,
    input  wire       i_ex_valid,
    input  wire       i_ex_wen,
    input  wire [4:0] i_ex_rd,
    input  wire       i_mem_valid,
    input  wire       i_mem_wen,
    input  wire [4:0] i_mem_rd,
    output wire       o_stall
);
    wire ex_writes;
    wire mem_writes;
    wire ex_dependency;
    wire mem_dependency;

    assign ex_writes = i_ex_valid && i_ex_wen && (i_ex_rd != 5'd0);
    assign mem_writes = i_mem_valid && i_mem_wen && (i_mem_rd != 5'd0);

    // A dependency exists if
    // the EX or MEM stage is writing to a register that the ID stage is reading
    assign ex_dependency = ex_writes && (
        (i_rs1_used && (i_rs1 == i_ex_rd)) ||
        (i_rs2_used && (i_rs2 == i_ex_rd))
    );
    assign mem_dependency = mem_writes && (
        (i_rs1_used && (i_rs1 == i_mem_rd)) ||
        (i_rs2_used && (i_rs2 == i_mem_rd))
    );

    assign o_stall = i_id_valid && (ex_dependency || mem_dependency);
endmodule

`default_nettype wire

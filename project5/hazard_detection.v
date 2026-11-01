`default_nettype none

// Load-use interlock, in ID. EX-EX and MEM-EX forwarding cover every data
// dependency the pipeline can see except one: a load sitting one slot ahead of
// its consumer. The loaded word does not exist until the load reaches its own
// MEM stage, and by then the consumer would already be in EX needing it.
//
// Stalling only while the load is in EX is exactly enough. Load L occupies EX
// at cycle 3, MEM at 4 and WB at 5. Its consumer is in ID at cycle 3, stalls,
// is still in ID at cycle 4, and reaches EX at cycle 5, where the load is in WB
// and MEM-EX forwarding hands the value over. Stalling again while the load is
// in MEM would waste a cycle.
module hazard_detection (
    input  wire       i_id_valid,
    input  wire       i_rs1_used,
    input  wire       i_rs2_used,
    input  wire [4:0] i_rs1,
    input  wire [4:0] i_rs2,
    input  wire       i_ex_valid,
    input  wire       i_ex_mem_read,
    input  wire       i_ex_wen,
    input  wire [4:0] i_ex_rd,
    output wire       o_stall
);
    wire ex_loads;
    wire load_dependency;

    // Only a valid load that will actually commit a write to a real register
    // can force an interlock.
    assign ex_loads = i_ex_valid && i_ex_mem_read && i_ex_wen &&
                      (i_ex_rd != 5'd0);

    assign load_dependency = ex_loads && (
        (i_rs1_used && (i_rs1 == i_ex_rd)) ||
        (i_rs2_used && (i_rs2 == i_ex_rd))
    );

    assign o_stall = i_id_valid && load_dependency;
endmodule

`default_nettype wire

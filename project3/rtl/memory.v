`default_nettype none

module memory (
    input  wire [31:0] alu_result,     // load/store byte address (rs1 + imm)
    input  wire [31:0] rs2_data,       // store value
    input  wire [ 2:0] funct3,         // access size and load sign extension
    input  wire        mem_read,       // load
    input  wire        mem_write,      // store
    input  wire [31:0] dmem_rdata,
    output wire [31:0] dmem_addr,
    output wire        dmem_ren,
    output wire        dmem_wen,
    output wire [31:0] dmem_wdata,
    output wire [ 3:0] dmem_mask,
    output wire        mem_misaligned, // address not aligned to the access size
    output wire [31:0] load_data       // aligned and extended load result
);
    wire [1:0] offset = alu_result[1:0];  // byte offset within the word

    // Select byte lanes using the access size and original address offset.
    assign dmem_mask = (funct3[1:0] == 2'b00) ?
                           ((offset == 2'b00) ? 4'b0001 :
                            (offset == 2'b01) ? 4'b0010 :
                            (offset == 2'b10) ? 4'b0100 : 4'b1000) :
                       (funct3[1:0] == 2'b01) ?
                           ((offset == 2'b00) ? 4'b0011 :
                            (offset == 2'b10) ? 4'b1100 : 4'b0000) :
                       (funct3[1:0] == 2'b10) ?
                           ((offset == 2'b00) ? 4'b1111 : 4'b0000) :
                       4'b0000;

    // Halfwords must be 2-byte aligned and words 4-byte aligned.
    assign mem_misaligned = ((funct3[1:0] == 2'b01) && offset[0]) ||
                            ((funct3[1:0] == 2'b10) && (offset != 2'b00));

    // A misaligned access traps, so it must not touch memory.
    assign dmem_addr = {alu_result[31:2], 2'b00};  // align to word boundary
    assign dmem_ren  = mem_read  && !mem_misaligned;
    assign dmem_wen  = mem_write && !mem_misaligned;

    // Decode the byte-lane mask into 8-bit and 16-bit shift stages.
    wire shift_8  = (dmem_mask == 4'b0010) || (dmem_mask == 4'b1000);
    wire shift_16 = (dmem_mask == 4'b0100) || (dmem_mask == 4'b1100) ||
                    (dmem_mask == 4'b1000);

    // Store alignment: sign-extend the low bytes, then move them into position.
    wire [31:0] store_data = (funct3[1:0] == 2'b00) ? {{24{rs2_data[7]}}, rs2_data[7:0]} :
                             (funct3[1:0] == 2'b01) ? {{16{rs2_data[15]}}, rs2_data[15:0]} :
                                                      rs2_data;
    wire [31:0] store_stage1 = shift_8 ? {store_data[23:0], 8'b0} : store_data;
    assign dmem_wdata = shift_16 ? {store_stage1[15:0], 16'b0} : store_stage1;

    // Load alignment: move the selected bytes down before extending them.
    wire [31:0] load_stage1  = shift_8  ? {8'b0, dmem_rdata[31:8]}    : dmem_rdata;
    wire [31:0] shifted_load = shift_16 ? {16'b0, load_stage1[31:16]} : load_stage1;

    assign load_data = (funct3 == 3'b000) ? {{24{shifted_load[7]}}, shifted_load[7:0]} :   // lb
                       (funct3 == 3'b001) ? {{16{shifted_load[15]}}, shifted_load[15:0]} : // lh
                       (funct3 == 3'b100) ? {24'b0, shifted_load[7:0]} :                   // lbu
                       (funct3 == 3'b101) ? {16'b0, shifted_load[15:0]} :                  // lhu
                                            shifted_load;                                  // lw
endmodule

`default_nettype wire

`default_nettype none

module hart #(
    // After reset, the program counter (PC) should be initialized to this
    // address and start executing instructions from there.
    parameter RESET_ADDR = 32'h00000000
) (
    // Global clock.
    input  wire        i_clk,
    // Synchronous active-high reset.
    input  wire        i_rst,
    // Instruction fetch goes through a read only instruction memory (imem)
    // port. The port accepts a 32-bit address (e.g. from the program counter)
    // per cycle and combinationally returns a 32-bit instruction word. This
    // is not representative of a realistic memory interface; it has been
    // modeled as more similar to a DFF or SRAM to simplify phase 3. In
    // later phases, you will replace this with a more realistic memory.
    //
    // 32-bit read address for the instruction memory. This is expected to be
    // 4 byte aligned - that is, the two LSBs should be zero.
    output wire [31:0] o_imem_raddr,
    // Instruction word fetched from memory, available on the same cycle.
    input  wire [31:0] i_imem_rdata,
    // Data memory accesses go through a separate read/write data memory (dmem)
    // that is shared between read (load) and write (stored). The port accepts
    // a 32-bit address, read or write enable, and mask (explained below) each
    // cycle. Reads are combinational - values are available immediately after
    // updating the address and asserting read enable. Writes occur on (and
    // are visible at) the next clock edge.
    //
    // Read/write address for the data memory. This should be 32-bit aligned
    // (i.e. the two LSB should be zero). See `o_dmem_mask` for how to perform
    // half-word and byte accesses at unaligned addresses.
    output wire [31:0] o_dmem_addr,
    // When asserted, the memory will perform a read at the aligned address
    // specified by `i_addr` and return the 32-bit word at that address
    // immediately (i.e. combinationally). It is illegal to assert this and
    // `o_dmem_wen` on the same cycle.
    output wire        o_dmem_ren,
    // When asserted, the memory will perform a write to the aligned address
    // `o_dmem_addr`. When asserted, the memory will write the bytes in
    // `o_dmem_wdata` (specified by the mask) to memory at the specified
    // address on the next rising clock edge. It is illegal to assert this and
    // `o_dmem_ren` on the same cycle.
    output wire        o_dmem_wen,
    // The 32-bit word to write to memory when `o_dmem_wen` is asserted. When
    // write enable is asserted, the byte lanes specified by the mask will be
    // written to the memory word at the aligned address at the next rising
    // clock edge. The other byte lanes of the word will be unaffected.
    output wire [31:0] o_dmem_wdata,
    // The dmem interface expects word (32 bit) aligned addresses. However,
    // the processor supports byte and half-word loads and stores at unaligned and
    // 16-bit aligned addresses, respectively. To support this, the access
    // mask specifies which bytes within the 32-bit word are actually read
    // from or written to memory.
    //
    // To perform a half-word read at address 0x00001002, align `o_dmem_addr`
    // to 0x00001000, assert `o_dmem_ren`, and set the mask to 0b1100 to
    // indicate that only the upper two bytes should be read. Only the upper
    // two bytes of `i_dmem_rdata` can be assumed to have valid data; to
    // calculate the final value of the `lh[u]` instruction, shift the rdata
    // word right by 16 bits and sign/zero extend as appropriate.
    //
    // To perform a byte write at address 0x00002003, align `o_dmem_addr` to
    // `0x00002000`, assert `o_dmem_wen`, and set the mask to 0b1000 to
    // indicate that only the upper byte should be written. On the next clock
    // cycle, the upper byte of `o_dmem_wdata` will be written to memory, with
    // the other three bytes of the aligned word unaffected. Remember to shift
    // the value of the `sb` instruction left by 24 bits to place it in the
    // appropriate byte lane.
    output wire [3:0] o_dmem_mask,
    // The 32-bit word read from data memory. When `o_dmem_ren` is asserted,
    // this will immediately reflect the contents of memory at the specified
    // address, for the bytes enabled by the mask. When read enable is not
    // asserted, or for bytes not set in the mask, the value is undefined.
    input  wire [31:0] i_dmem_rdata,
	// The output `retire` interface is used to signal to the testbench that
    // the CPU has completed and retired an instruction. A single cycle
    // implementation will assert this every cycle; however, a pipelined
    // implementation that needs to stall (due to internal hazards or waiting
    // on memory accesses) will not assert the signal on cycles where the
    // instruction in the writeback stage is not retiring.
    //
    // Asserted when an instruction is being retired this cycle. If this is
    // not asserted, the other retire signals are ignored and may be left invalid.
    output wire        o_retire_valid,
    // The 32 bit instruction word of the instrution being retired. This
    // should be the unmodified instruction word fetched from instruction
    // memory.
    output wire [31:0] o_retire_inst,
    // Asserted if the instruction produced a trap, due to an illegal
    // instruction, unaligned data memory access, or unaligned instruction
    // address on a taken branch or jump.
    output wire        o_retire_trap,
    // Asserted if the instruction is an `ebreak` instruction used to halt the
    // processor. This is used for debugging and testing purposes to end
    // a program.
    output wire        o_retire_halt,
    // The first register address read by the instruction being retired. If
    // the instruction does not read from a register (like `lui`), this is
    // don't-care -- the grading testbench doesn't look at it in that case.
    output wire [ 4:0] o_retire_rs1_raddr,
    // The second register address read by the instruction being retired. If
    // the instruction does not read from a second register (like `addi`),
    // this is don't-care -- the grading testbench doesn't look at it in that
    // case.
    output wire [ 4:0] o_retire_rs2_raddr,
    // The first source register data read from the register file (in the
    // decode stage) for the instruction being retired. If rs1 is 5'd0, this
    // should also be 32'd0.
    output wire [31:0] o_retire_rs1_rdata,
    // The second source register data read from the register file (in the
    // decode stage) for the instruction being retired. If rs2 is 5'd0, this
    // should also be 32'd0.
    output wire [31:0] o_retire_rs2_rdata,
    // The destination register address written by the instruction being
    // retired. If the instruction does not write to a register (like `sw`),
    // this should be 5'd0.
    output wire [ 4:0] o_retire_rd_waddr,
    // The destination register data written to the register file in the
    // writeback stage by this instruction. If rd is 5'd0, this field is
    // ignored and can be treated as a don't care.
    output wire [31:0] o_retire_rd_wdata,
    // The current program counter of the instruction being retired - i.e.
    // the instruction memory address that the instruction was fetched from.
    output wire [31:0] o_retire_pc,
    // the next program counter after the instruction is retired. For most
    // instructions, this is `o_retire_pc + 4`, but must be the branch or jump
    // target for *taken* branches and jumps.
    output wire [31:0] o_retire_next_pc

`ifdef RISCV_FORMAL
    ,`RVFI_OUTPUTS,
`endif
);

    ////////////////Internal signals////////////////////////

    // ALU comparison results fed back to the instruction decoder.
    wire lt;
    wire eq;

    // Decoder control signals.
    wire sub;
    wire arith;
    wire uns;
    wire alu_imm;
    wire [2:0] op_sel;
    wire mem_read;
    wire mem_write;
    wire mem_src;
    wire u_type;
    wire wen;
    wire jmp_r;
    wire jmp;
    wire add_pc;
    wire PC_src;
    wire is_store;
    wire is_load;
    wire illegal_inst;
    wire execution_ok;
    wire rd_write_enable;

    // Instruction format and register addresses.
    wire [5:0] instfmt;
    wire [4:0] rd;
    wire [4:0] rs1;
    wire [4:0] rs2;
    wire [2:0] funct3;

    // Register-file, immediate-generator, and ALU data buses.
    wire [31:0] rs1_rdata;
    wire [31:0] rs2_rdata;
    wire [31:0] immediate;
    wire [31:0] alu_op2;
    wire [31:0] alu_result;
    wire [31:0] rd_wdata;

    //PC
    reg  [31:0] pc;
    wire [31:0] next_pc;
    wire [31:0] next_pc_1;
    wire [31:0] next_pc_2;

    //writeback
    wire [31:0] writeback_data1;
    wire [31:0] writeback_data2;
    wire [31:0] writeback_data3;


    // Select byte lanes using the byte, word or half word access; and original address offset
    assign o_dmem_mask = (funct3[1:0] == 2'b00) ?
                            ((alu_result[1:0] == 2'b00) ? 4'b0001 :
                             (alu_result[1:0] == 2'b01) ? 4'b0010 :
                             (alu_result[1:0] == 2'b10) ? 4'b0100 :
                             (alu_result[1:0] == 2'b11) ? 4'b1000 : 4'b0000) :
                        (funct3[1:0] == 2'b01) ?
                            ((alu_result[1:0] == 2'b00) ? 4'b0011 :
                             (alu_result[1:0] == 2'b10) ? 4'b1100 : 4'b0000) :
                        (funct3[1:0] == 2'b10) ?
                            ((alu_result[1:0] == 2'b00) ? 4'b1111 : 4'b0000) :
                        4'b0000;

    assign o_retire_inst      = i_imem_rdata;

    assign o_retire_rs1_raddr = rs1;
    assign o_retire_rs2_raddr = rs2;
    assign o_retire_rs1_rdata = rs1_rdata;
    assign o_retire_rs2_rdata = rs2_rdata;

    assign o_retire_rd_waddr  = rd_write_enable ? rd : 5'd0;
    assign o_retire_rd_wdata  = rd_wdata;

    assign o_retire_pc        = pc;
    assign o_retire_next_pc   = next_pc_2;

    //Single cycle
    assign o_retire_valid = !i_rst;

    ////****The canvas spec link says ebreak is x00000073 but official spec says x00100073
    assign o_retire_halt = (i_imem_rdata == 32'h00100073); // ebreak instruction

    wire data_misaligned;
    wire target_misaligned;

    assign data_misaligned = (is_load || is_store) && (
                                                        // Halfword: address must be divisible by 2
                                                        ((funct3[1:0] == 2'b01) && alu_result[0]) ||

                                                        // Word: address must be divisible by 4
                                                        ((funct3[1:0] == 2'b10) &&
                                                        (alu_result[1:0] != 2'b00))
                                                     );

    assign target_misaligned = PC_src && (next_pc_2[1:0] != 2'b00);

    // Accept the halt encoding selected above by the course interface.
    assign o_retire_trap = (illegal_inst && !o_retire_halt) ||
                          data_misaligned || target_misaligned;

    // A trapping instruction reports retirement without writing registers or memory
    assign execution_ok = !i_rst && !o_retire_trap && !o_retire_halt;
    assign rd_write_enable = wen && execution_ok;

    ////////////////Interconnect modules/////////////////////

    inst_decode decode(
        .i_inst(i_imem_rdata),
        .lt(lt),
        .eq(eq),
        .sub(sub),
        .arith(arith),
        .uns(uns),
        .alu_imm(alu_imm),
        .op_sel(op_sel),
        .mem_read(mem_read),
        .mem_write(mem_write),
        .mem_src(mem_src),
        .u_type(u_type),
        .wen(wen),
        .jmp_r(jmp_r),
        .jmp(jmp),
        .add_pc(add_pc),
        .PC_src(PC_src),
        .instfmt(instfmt),
        .rd(rd),
        .rs1(rs1),
        .rs2(rs2),
        .funct3(funct3),
        .is_store(is_store),
        .is_load(is_load),
        .illegal_inst(illegal_inst)
    );


    rf regfile(
        .i_clk(i_clk),
        .i_rst(i_rst),
        .i_rs1_raddr(rs1),
        .o_rs1_rdata(rs1_rdata),
        .i_rs2_raddr(rs2),
        .o_rs2_rdata(rs2_rdata),
        .i_rd_waddr(rd),
        .i_rd_wdata(rd_wdata),
        .i_rd_wen(rd_write_enable)
    );

    assign alu_op2 = alu_imm ? immediate : rs2_rdata;

    alu alu(
        .i_opsel(op_sel),
        .i_sub(sub),
        .i_unsigned(uns),
        .i_arith(arith),
        .i_op1(rs1_rdata),
        .i_op2(alu_op2),
        .o_result(alu_result),
        .o_eq(eq),
        .o_slt(lt)
    );


    imm imm_gen(
        .i_inst(i_imem_rdata),
        .i_format(instfmt),
        .o_immediate(immediate)
    );

    // memory control
    assign o_dmem_ren = mem_read & execution_ok;
    assign o_dmem_wen = mem_write & execution_ok;
    assign o_dmem_addr = alu_result & 32'hFFFFFFFC; //align to word boundary

    // Decode the byte-lane mask into 8-bit and 16-bit shift stages
    wire shift_8;
    wire shift_16;

    assign shift_8 = (o_dmem_mask == 4'b0010) ||
                     (o_dmem_mask == 4'b1000);

    assign shift_16 = (o_dmem_mask == 4'b0100) ||
                      (o_dmem_mask == 4'b1100) ||
                      (o_dmem_mask == 4'b1000);

    // Store alignment: select the low bytes, then move them into position
    wire [31:0] store_data;
    wire [31:0] store_stage1;

    assign store_data = is_store ? (funct3 == 3'b000) ? { {24{rs2_rdata[7]}}, rs2_rdata[7:0]} :
                                   (funct3 == 3'b001) ? { {16{rs2_rdata[15]}}, rs2_rdata[15:0]} :
                                   (funct3 == 3'b010) ? rs2_rdata : 32'b0
                          : 32'b0;

    assign store_stage1 = shift_8 ? {store_data[23:0], 8'b0} : store_data;
    assign o_dmem_wdata = shift_16 ? {store_stage1[15:0], 16'b0} : store_stage1;

    // Load alignment: move the selected bytes down before extending them
    wire [31:0] load_stage1;
    wire [31:0] shifted_load;
    wire [31:0] read_data;

    assign load_stage1 = shift_8 ? {8'b0, i_dmem_rdata[31:8]} : i_dmem_rdata;
    assign shifted_load = shift_16 ? {16'b0, load_stage1[31:16]} : load_stage1;

    assign read_data = is_load ? (funct3 == 3'b000) ? { {24{shifted_load[7]}}, shifted_load[7:0] } :
                                 (funct3 == 3'b001) ? { {16{shifted_load[15]}}, shifted_load[15:0] } :
                                 (funct3 == 3'b010) ? shifted_load :
                                 (funct3 == 3'b100) ? {24'b0, shifted_load[7:0]} :
                                 (funct3 == 3'b101) ? {16'b0, shifted_load[15:0]} : 32'b0
                        : 32'b0;

    //Writeback path
    assign writeback_data1 = mem_src ? read_data : alu_result;
    assign writeback_data2 = jmp ? next_pc : writeback_data1;
    assign writeback_data3 = u_type ? immediate : writeback_data2;
    assign rd_wdata = add_pc ? (pc + immediate) : writeback_data3;

  /////////////////    PC   /////////////

    // Instruction memory read address
    assign o_imem_raddr = pc;

    //branch/jump selection will be added here later
    assign next_pc = pc + 32'd4;
    assign next_pc_1 = PC_src ? pc + immediate : next_pc;
    assign next_pc_2 = jmp_r ? (writeback_data1 & 32'hFFFFFFFE) : next_pc_1;

    // Synchronous active high reset PC
    always @(posedge i_clk) begin
        if (i_rst) begin
            pc <= RESET_ADDR;
        end
        else begin
            pc <= next_pc_2;
        end
    end
  /////////////////    PC   /////////////

endmodule

`default_nettype wire

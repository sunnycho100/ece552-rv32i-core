`default_nettype none

module cache #(
    parameter VICTIM   = 1, // 1: keep evicted lines in the line buffer
    parameter PREFETCH = 1  // 1: fetch the next line into the line buffer
) (
    // Global clock.
    input  wire        i_clk,
    // Synchronous active-high reset.
    input  wire        i_rst,
    // External memory interface. See hart interface for details. This
    // interface is nearly identical to the phase 5 memory interface, with the
    // exception that the byte mask (`o_mem_mask`) has been removed. This is
    // no longer needed as the cache will only access the memory at word
    // granularity, and implement masking internally.
    input  wire        i_mem_ready,
    output reg  [31:0] o_mem_addr,
    output reg         o_mem_ren,
    output reg         o_mem_wen,
    output wire [31:0] o_mem_wdata,
    input  wire [31:0] i_mem_rdata,
    input  wire        i_mem_valid,
    // Interface to CPU hart. This is nearly identical to the phase 5 hart memory
    // interface, but includes a stall signal (`o_busy`), and the input/output
    // polarities are swapped for obvious reasons.
    //
    // The CPU should use this as a stall signal for both instruction fetch
    // (IF) and memory (MEM) stages, from the instruction or data cache
    // respectively. If a memory request is made (`i_req_ren` for instruction
    // cache, or either `i_req_ren` or `i_req_wen` for data cache), this
    // should be asserted *combinationally* if the request results in a cache
    // miss.
    //
    // In case of a cache miss, the CPU must stall the respective pipeline
    // stage and deassert ren/wen on subsequent cycles, until the cache
    // deasserts `o_busy` to indicate it has serviced the cache miss. However,
    // the CPU must keep the other request lines constant. For example, the
    // CPU should not change the request address while stalling.
    output reg         o_busy,
    // 32-bit read/write address to access from the cache. This should be
    // 32-bit aligned (i.e. the two LSBs should be zero). See `i_req_mask` for
    // how to perform half-word and byte accesses to unaligned addresses.
    input  wire [31:0] i_req_addr,
    // When asserted, the cache should perform a read at the aligned address
    // specified by `i_req_addr` and return the 32-bit word at that address,
    // either immediately (i.e. combinationally) on a cache hit, or
    // synchronously on a cache miss. It is illegal to assert this and
    // `i_dmem_wen` on the same cycle.
    input  wire        i_req_ren,
    // When asserted, the cache should perform a write at the aligned address
    // specified by `i_req_addr` with the 32-bit word provided in
    // `o_req_wdata` (specified by the mask). This is necessarily synchronous,
    // but may either happen on the next clock edge (on a cache hit) or after
    // multiple cycles of latency (cache miss). As the cache is write-through
    // and write-allocate, writes must be applied to both the cache and
    // underlying memory.
    // It is illegal to assert this and `i_dmem_ren` on the same cycle.
    input  wire        i_req_wen,
    // The memory interface expects word (32 bit) aligned addresses. However,
    // the processor supports byte and half-word loads and stores at unaligned and
    // 16-bit aligned addresses, respectively. To support this, the access
    // mask specifies which bytes within the 32-bit word are actually read
    // from or written to memory.
    input  wire [ 3:0] i_req_mask,
    // The 32-bit word to write to memory, if the request is a write
    // (i_req_wen is asserted). Only the bytes corresponding to set bits in
    // the mask should be written into the cache (and to backing memory).
    input  wire [31:0] i_req_wdata,
    // THe 32-bit data word read from memory on a read request.
    output wire [31:0] o_res_rdata
);
    // These parameters are equivalent to those provided in the project
    // 6 specification. Feel free to use them, but hardcoding these numbers
    // rather than using the localparams is also permitted, as long as the
    // same values are used (and consistent with the project specification).
    //
    // 32 sets * 2 ways per set * 16 bytes per way = 1K cache
    localparam O = 4;            // 4 bit offset => 16 byte cache line
    localparam S = 5;            // 5 bit set index => 32 sets
    // ** and / are course-rules-banned (real hardware power/divide
    // operators synthesize poorly); O and S are fixed per the note above,
    // so these are equivalent shift-based constant expressions, not a
    // behavior change.
    localparam DEPTH = 1 << S;   // 32 sets
    localparam W = 2;            // 2 way set associative, NMRU
    localparam T = 32 - O - S;   // 23 bit tag
    localparam D = (1 << O) >> 2; // 16 bytes per line / 4 bytes per word = 4 words per line

    // The following memory arrays model the cache structure. As this is
    // an internal implementation detail, you are *free* to modify these
    // arrays as you please.

    // Backing memory, modeled as two separate ways.
    reg [   31:0] datas0 [DEPTH - 1:0][D - 1:0];  //data[set][word] : divided into ways 1 and 0 (tag also same)
    reg [   31:0] datas1 [DEPTH - 1:0][D - 1:0];
    reg [T - 1:0] tags0  [DEPTH - 1:0];           //tag[set]
    reg [T - 1:0] tags1  [DEPTH - 1:0];
    reg [DEPTH - 1:0] valid [1:0];                //valid[way][set]
    reg       nmru   [DEPTH - 1:0];                //nmru[set]


//////////////////////////////////////////////////////////

    wire [T-1:0] req_tag  = i_req_addr[31:9];
    wire [S-1:0] req_set  = i_req_addr[8:4];
    wire [1:0]   req_word = i_req_addr[3:2];

    //determine hit and cached word
    wire hit0 = valid[0][req_set] && (tags0[req_set] == req_tag);
    wire hit1 = valid[1][req_set] && (tags1[req_set] == req_tag);
    wire hit  = hit0 || hit1;

    //gens value even on a miss, depends on o_busy to invalidate that value
    wire [31:0] cached_word = hit0 ? datas0[req_set][req_word]
                                : datas1[req_set][req_word];

    //way to evict: first invalid then nmru
    wire victim_way = !valid[0][req_set] ? 1'b0 :
                        !valid[1][req_set] ? 1'b1 : nmru[req_set];

/////////////////////////////LINE BUFFER/////////////////////////////
    // Shared fully associative buffer for victim and prefetched lines, FIFO replacement
    localparam NB = 8;                          //buffer lines (limit is 16)
    reg [27:0]   buf_line  [NB - 1:0];          //line address = {tag, set}
    reg [31:0]   buf_data  [NB - 1:0][D - 1:0];
    reg [NB-1:0] buf_valid;
    reg [2:0]    buf_ptr;                       //next entry to fill

    // Next line prefetch state
    reg        pf_req;                          //a prefetch waits to start
    reg        pf_busy;                         //prefetch reads are in flight
    reg [27:0] pf_line;
    reg [2:0]  pf_issued;                       //reads accepted, from 0 through 4
    reg [1:0]  pf_word;                         //next word to return

    wire [27:0]  req_line = i_req_addr[31:4];
    wire [S-1:0] pf_set   = pf_line[S-1:0];
    wire [T-1:0] pf_tag   = pf_line[27:S];

    // Lines are in the main cache or in the buffer, never in both
    wire [NB-1:0] buf_match;                    //request line matches entry
    wire [NB-1:0] pf_match;                     //prefetch line matches entry
    genvar g;
    generate
        for (g = 0; g < NB; g = g + 1) begin : buf_cmp
            assign buf_match[g] = buf_valid[g] && buf_line[g] == req_line;
            assign pf_match[g]  = buf_valid[g] && buf_line[g] == pf_line;
        end
    endgenerate

    wire buf_hit   = |buf_match;
    wire pf_in_buf = |pf_match;
    // At most one entry matches, so OR the entry numbers to encode it
    wire [2:0] buf_idx = {|buf_match[7:4],
                          |{buf_match[7:6], buf_match[3:2]},
                          |{buf_match[7], buf_match[5], buf_match[3], buf_match[1]}};

    wire pf_in_main = (valid[0][pf_set] && tags0[pf_set] == pf_tag) ||
                      (valid[1][pf_set] && tags1[pf_set] == pf_tag);

    // Evicted line, read before the edge that replaces it
    wire [T-1:0] vic_tag = victim_way ? tags1[req_set] : tags0[req_set];
    wire         vic_valid = valid[victim_way][req_set];
    wire [31:0]  vic_w0 = victim_way ? datas1[req_set][0] : datas0[req_set][0];
    wire [31:0]  vic_w1 = victim_way ? datas1[req_set][1] : datas0[req_set][1];
    wire [31:0]  vic_w2 = victim_way ? datas1[req_set][2] : datas0[req_set][2];
    wire [31:0]  vic_w3 = victim_way ? datas1[req_set][3] : datas0[req_set][3];

    //allocate cache on r/w miss
    reg all_way;
    reg [1:0] all_word;
    // Memory may accept another word before the previous response returns.
    reg [2:0] issued_words;       // requests accepted, from 0 through 4
    reg write_allocate;
    wire miss = (i_req_ren || i_req_wen) && !hit;
    wire refill_done = i_mem_valid && all_word == 2'd3;

    // The CPU holds address, byte mask and write data stable throughout a stall

    //expand mask
    wire [31:0] byte_mask = {{8{i_req_mask[3]}}, {8{i_req_mask[2]}},
                             {8{i_req_mask[1]}}, {8{i_req_mask[0]}}};

    //update appropriate word depending on mask
    wire [31:0] merged_word = (cached_word & ~byte_mask) | (i_req_wdata & byte_mask);


    assign o_res_rdata = cached_word; // read for hart


/////////////////////////////////FSM///////////////////////////////////
    reg [1:0] state, nextState;
    localparam [1:0] IDLE=2'd0, FETCH=2'd1, MEM_WRITE=2'd2, WAIT_PF=2'd3;

    wire write_hit = (state == IDLE) && i_req_wen && hit;

    // Two entry FIFO for write throughs
    //head-> to be dequeued
    //tail-> got enqueued
    reg [31:0] pending_addr [0:1];
    reg [31:0] pending_wdata [0:1];
    reg head, tail;
    reg [1:0] pending_count;
    wire has_pending = (pending_count != 0);

    wire port_ready = i_mem_ready && !i_rst;
    wire dequeue = has_pending && port_ready;
    wire store_ready = (pending_count < 2) || dequeue;

    // During MEM_WRITE the hart holds the store data stable with wen low
    wire accept_store = (write_hit || state == MEM_WRITE) && store_ready;
    wire direct_write = accept_store && !has_pending && port_ready;
    wire enqueue = accept_store && !direct_write;

    assign o_mem_wdata = has_pending ? pending_wdata[head] : merged_word;

    // A miss waits in WAIT_PF while a prefetch is in flight, then checks the buffer again
    wire want        = (state == IDLE && miss) || state == WAIT_PF;
    wire is_wr       = (state == IDLE) ? i_req_wen : write_allocate;
    wire swap        = want && !pf_busy && buf_hit;
    wire start_fetch = want && !pf_busy && !buf_hit;
    wire fetch_ren   = start_fetch && !has_pending && port_ready;
    // A swapped in write finishes in MEM_WRITE
    wire [1:0] miss_next = start_fetch ? FETCH : !swap ? WAIT_PF : is_wr ? MEM_WRITE : IDLE;

    // Prefetch starts only when idle, and uses the port only when nothing else needs it
    wire pf_start = PREFETCH && pf_req && !pf_busy && state == IDLE && !miss;
    wire pf_drop  = pf_in_main || pf_in_buf;
    wire pf_issue = pf_busy && pf_issued < 3'd4 && !has_pending && !direct_write && port_ready;
    wire pf_done  = pf_busy && i_mem_valid && pf_word == 2'd3;

    always @(posedge i_clk) begin
        if(i_rst) begin
            head <= 0;
            tail <= 0;
            pending_count <= 0;
        end else begin
            if(enqueue) begin
                pending_addr[tail] <= i_req_addr;
                pending_wdata[tail] <= merged_word;
                tail <= ~tail;
            end
            if(dequeue)
                head <= ~head;
            case ({enqueue, dequeue})
                2'b10: pending_count <= pending_count + 2'd1;
                2'b01: pending_count <= pending_count - 2'd1;
                default: ;
            endcase
        end
    end

     //state register
    always@(posedge i_clk) begin
        if(i_rst)
            state <= IDLE;
        else
            state <= nextState;
    end

    //next state and output logic
    always@(*) begin

        //default vals
        nextState = state;
        o_busy = 0;
        // Port order: queued store, prefetch read, line refill or direct store
        o_mem_addr = has_pending ? pending_addr[head] :
                     pf_issue ? {pf_line, pf_issued[1:0], 2'b00} :
                     start_fetch ? {i_req_addr[31:4], 4'b0000} : i_req_addr;
        o_mem_ren = fetch_ren || pf_issue;
        o_mem_wen = dequeue || direct_write;

        case(state)
        //**Read hit satisfies combinationally through defaults

            IDLE: begin
                o_busy = miss || (write_hit && !store_ready);
                nextState = want ? miss_next : o_busy ? MEM_WRITE : IDLE;
            end

            WAIT_PF: begin
                o_busy = 1;
                nextState = miss_next;
            end

            FETCH: begin
                //get req data from mem
                o_busy = 1;

                // Older stores share this port and must precede the refill
                o_mem_addr = has_pending ? pending_addr[head]
                         : {i_req_addr[31:4], issued_words[1:0], 2'b00};

                o_mem_ren = ~has_pending && (issued_words < 3'd4) && port_ready;

                nextState = refill_done ? (write_allocate ? MEM_WRITE : IDLE) : FETCH;
            end

            MEM_WRITE: begin
                o_busy = 1;
                nextState = accept_store ? IDLE : MEM_WRITE;
            end
            default: nextState = IDLE;
        endcase
    end

    //clocked updates to the cache and allocate registers
    always@(posedge i_clk) begin

        //clear all valid bits on reset
        if(i_rst) begin
            valid[0] <= {DEPTH{1'b0}};
            valid[1] <= {DEPTH{1'b0}};
            buf_valid <= {NB{1'b0}};
            buf_ptr <= 0;
            pf_req <= 0;
            pf_busy <= 0;
        end

        else begin
            // A hit updates the cache on the request edge, even if memory is busy
            // A write miss applies the store after the line has been reallocated
            if(accept_store) begin
                if(hit0)
                    datas0[req_set][req_word] <= merged_word;
                else
                    datas1[req_set][req_word] <= merged_word;

                nmru[req_set] <= hit0;
            end

            //read hit update nmru
            if(state == IDLE && i_req_ren && hit)
                nmru[req_set] <= hit0; //if hit0 then mark way 1 as nmru

            //remember the request type, because the hart drops ren/wen while busy
            if(state == IDLE && miss)
                write_allocate <= i_req_wen;

            //miss in main and buffer: refill from memory, evicted line goes to the buffer
            if(start_fetch) begin
                all_way <= victim_way;
                all_word <= 2'b00;
                issued_words <= {2'b00, fetch_ren};
                valid[victim_way][req_set] <= 0; //partially overwritten line cannot hit
                if(VICTIM && vic_valid) begin
                    buf_line[buf_ptr] <= {vic_tag, req_set};
                    buf_data[buf_ptr][0] <= vic_w0;
                    buf_data[buf_ptr][1] <= vic_w1;
                    buf_data[buf_ptr][2] <= vic_w2;
                    buf_data[buf_ptr][3] <= vic_w3;
                    buf_valid[buf_ptr] <= 1;
                    buf_ptr <= buf_ptr + 1'b1;
                end
            end

            //miss in main, hit in buffer: swap the buffer line with the evicted line in one cycle
            if(swap) begin
                if(victim_way) begin
                    datas1[req_set][0] <= buf_data[buf_idx][0];
                    datas1[req_set][1] <= buf_data[buf_idx][1];
                    datas1[req_set][2] <= buf_data[buf_idx][2];
                    datas1[req_set][3] <= buf_data[buf_idx][3];
                    tags1[req_set] <= req_tag;
                end
                else begin
                    datas0[req_set][0] <= buf_data[buf_idx][0];
                    datas0[req_set][1] <= buf_data[buf_idx][1];
                    datas0[req_set][2] <= buf_data[buf_idx][2];
                    datas0[req_set][3] <= buf_data[buf_idx][3];
                    tags0[req_set] <= req_tag;
                end
                buf_data[buf_idx][0] <= vic_w0;
                buf_data[buf_idx][1] <= vic_w1;
                buf_data[buf_idx][2] <= vic_w2;
                buf_data[buf_idx][3] <= vic_w3;
                valid[victim_way][req_set] <= 1;
                nmru[req_set] <= ~victim_way;
                buf_line[buf_idx] <= {vic_tag, req_set};
                buf_valid[buf_idx] <= VICTIM && vic_valid;
            end

            //a line entered the main cache, so prefetch the next one
            if(PREFETCH && (swap || (state == FETCH && refill_done))) begin
                pf_req <= 1;
                pf_line <= req_line + 1'b1;
            end

            //start the prefetch into the oldest buffer entry, or drop it if the line is present
            if(pf_start) begin
                pf_req <= 0;
                if(!pf_drop) begin
                    pf_busy <= 1;
                    pf_issued <= 0;
                    pf_word <= 0;
                    buf_line[buf_ptr] <= pf_line;
                    buf_valid[buf_ptr] <= 0;
                end
            end

            //prefetch reads and responses; no refill runs at the same time
            if(pf_issue)
                pf_issued <= pf_issued + 3'd1;
            if(pf_busy && i_mem_valid) begin
                buf_data[buf_ptr][pf_word] <= i_mem_rdata;
                pf_word <= pf_word + 1'b1;
            end
            if(pf_done) begin
                buf_valid[buf_ptr] <= 1;
                buf_ptr <= buf_ptr + 1'b1;
                pf_busy <= 0;
            end

            case(state)
                FETCH: begin
                    // Count each accepted request independently of returned words.
                    if(o_mem_ren)
                        issued_words <= issued_words + 3'd1;

                    // Responses arrive in order, so all_word selects their destination.
                    if(i_mem_valid) begin
                        //allocate way word by word
                        if(all_way)
                            datas1[req_set][all_word] <= i_mem_rdata;
                        else
                            datas0[req_set][all_word] <= i_mem_rdata;

                        //update tag, valid and nmru when all data words are allocated
                        if(all_word == 2'd3) begin
                            if(all_way)
                                tags1[req_set] <= req_tag;
                            else
                                tags0[req_set] <= req_tag;
                            valid[all_way][req_set] <= 1;
                            nmru[req_set] <= ~all_way;
                        end
                        else
                            all_word <= all_word + 1'b1; //move on to next word
                    end
                end
                default: ;
            endcase
        end
    end

endmodule

`default_nettype wire

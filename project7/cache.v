`default_nettype none

// 1 KB, 2-way set-associative cache: 32 sets x 2 ways x 16-byte lines.
// Write-through, write-allocate, NMRU replacement.
//
// States (o_busy is 0 in IDLE and READ_DONE, which both accept a new request):
// IDLE: read hit answers now; write hit updates the line and queues the store.
// IDLE: read miss and write miss save the request and go to FETCH_LINE.
// IDLE: write hit with a full store queue saves the request and goes to WRITE.
// FETCH_LINE: read the 4 words of the line into the victim way, once the store queue is empty.
// FETCH_LINE: done and read go to READ_DONE; done and write go to WRITE (now a hit).
// WRITE: busy; update the line and queue the store when the queue has room, then IDLE.
// READ_DONE: o_busy 0, return the requested word.
//
// Stores go through a small queue so a write hit needs no stall.
// Address: tag [31:9] (23 b), set [8:4] (5 b), word [3:2], byte [1:0].
module cache (
    input  wire        i_clk,
    input  wire        i_rst,
    // Memory side (word accesses only, no mask).
    input  wire        i_mem_ready,
    output wire [31:0] o_mem_addr,
    output wire        o_mem_ren,
    output wire        o_mem_wen,
    output wire [31:0] o_mem_wdata,
    input  wire [31:0] i_mem_rdata,
    input  wire        i_mem_valid,
    // CPU side.
    output wire        o_busy,
    input  wire [31:0] i_req_addr,
    input  wire        i_req_ren,
    input  wire        i_req_wen,
    input  wire [ 3:0] i_req_mask,
    input  wire [31:0] i_req_wdata,
    output wire [31:0] o_res_rdata
);
    localparam O = 4;             // 16-byte line
    localparam S = 5;             // 32 sets
    localparam DEPTH = 1 << S;    // 32 sets
    localparam T = 32 - O - S;    // 23-bit tag
    localparam D = (1 << O) >> 2; // 4 words per line
    localparam Q = 4;             // store queue entries

    localparam IDLE       = 2'd0;
    localparam WRITE      = 2'd1;
    localparam FETCH_LINE = 2'd2;
    localparam READ_DONE  = 2'd3;

    // Cache arrays. Valid and MRU bits are flat vectors so reset clears them in one assignment.
    reg [   31:0] datas0 [DEPTH - 1:0][D - 1:0];
    reg [   31:0] datas1 [DEPTH - 1:0][D - 1:0];
    reg [T - 1:0] tags0  [DEPTH - 1:0];
    reg [T - 1:0] tags1  [DEPTH - 1:0];
    reg [DEPTH - 1:0] valid0;
    reg [DEPTH - 1:0] valid1;
    reg [DEPTH - 1:0] mru;        // way used most recently in each set

    reg [ 1:0] state;

    // Saved request, used by FETCH_LINE and WRITE.
    reg [31:0] addr_q;
    reg [ 3:0] mask_q;
    reg [31:0] wdata_q;
    reg        write_q;           // 1: the request is a store
    reg        way_q;             // victim way being filled

    // Line fill counters: words requested and words returned.
    reg [ 2:0] fill_req;          // 0..4
    reg [ 1:0] fill_rsp;          // 0..3

    // Store queue: stores already in the cache, waiting to go to memory in order.
    reg [31:0] sq_addr [Q - 1:0];
    reg [31:0] sq_data [Q - 1:0];
    reg [ 1:0] sq_head;
    reg [ 1:0] sq_tail;
    reg [ 2:0] sq_count;

    // A new CPU request can start in these states (o_busy is 0 there).
    wire accept = (state == IDLE) | (state == READ_DONE);

    // ---------------------------------------------------------------
    // Lookup: live request when a new one can start, else saved request.
    // ---------------------------------------------------------------
    wire [31:0] lk_addr  = accept ? i_req_addr  : addr_q;
    wire [ 3:0] lk_mask  = accept ? i_req_mask  : mask_q;
    wire [31:0] lk_wdata = accept ? i_req_wdata : wdata_q;
    wire [T - 1:0] lk_tag  = lk_addr[31:O + S];
    wire [S - 1:0] lk_set  = lk_addr[O + S - 1:O];
    wire [ 1:0]    lk_word = lk_addr[O - 1:2];

    wire hit0 = valid0[lk_set] & (tags0[lk_set] == lk_tag);
    wire hit1 = valid1[lk_set] & (tags1[lk_set] == lk_tag);
    wire hit  = hit0 | hit1;
    wire hit_way = hit1; // both ways never hold the same tag

    wire [31:0] word0 = datas0[lk_set][lk_word];
    wire [31:0] word1 = datas1[lk_set][lk_word];
    wire [31:0] hit_word = hit_way ? word1 : word0;

    // Victim: an invalid way first, else the way that is not MRU.
    wire victim = ~valid0[lk_set] ? 1'b0 :
                  ~valid1[lk_set] ? 1'b1 :
                  ~mru[lk_set];

    // Store merge: masked bytes from the store data, the rest from the cached word.
    wire [31:0] merged = {
        lk_mask[3] ? lk_wdata[31:24] : hit_word[31:24],
        lk_mask[2] ? lk_wdata[23:16] : hit_word[23:16],
        lk_mask[1] ? lk_wdata[15: 8] : hit_word[15: 8],
        lk_mask[0] ? lk_wdata[ 7: 0] : hit_word[ 7: 0]
    };

    // ---------------------------------------------------------------
    // Events
    // ---------------------------------------------------------------
    wire sq_drain   = (sq_count != 3'd0) & i_mem_ready;
    wire sq_room    = (sq_count != Q[2:0]) | sq_drain;
    wire store_hit  = ((accept & i_req_wen) | (state == WRITE)) & hit & sq_room;
    wire read_hit   = accept & i_req_ren & hit;
    wire read_miss  = accept & i_req_ren & ~hit;
    wire write_miss = accept & i_req_wen & ~hit;
    wire fill_word  = (state == FETCH_LINE) & i_mem_valid;
    wire fill_done  = fill_word & (fill_rsp == 2'd3);

    // ---------------------------------------------------------------
    // Outputs
    // ---------------------------------------------------------------
    // Busy when a request misses or a store finds the queue full, then until the access finishes.
    assign o_busy = accept ? ((i_req_wen & ~(hit & sq_room)) | read_miss) : 1'b1;

    // In READ_DONE the line is installed and the requester still holds the address.
    assign o_res_rdata = hit_word;

    // Queued stores go first. Fill reads go out one per i_mem_ready once the queue is empty.
    assign o_mem_wen   = sq_drain;
    assign o_mem_ren   = (state == FETCH_LINE) & (sq_count == 3'd0) & ~fill_req[2] & i_mem_ready;
    assign o_mem_addr  = sq_drain ? sq_addr[sq_head] :
                         {addr_q[31:O], fill_req[1:0], 2'b00};
    assign o_mem_wdata = sq_data[sq_head];

    // ---------------------------------------------------------------
    // State
    // ---------------------------------------------------------------
    always @(posedge i_clk) begin
        if (i_rst)
            state <= IDLE;
        else if (accept) begin
            if (read_miss | write_miss)
                state <= FETCH_LINE;
            else if (i_req_wen & ~sq_room)
                state <= WRITE;
            else
                state <= IDLE;
        end else if (state == WRITE) begin
            if (sq_room)
                state <= IDLE;
        end else if (fill_done)
            state <= write_q ? WRITE : READ_DONE;
    end

    // Save the request when it starts.
    always @(posedge i_clk) begin
        if (accept & (i_req_ren | i_req_wen)) begin
            addr_q  <= i_req_addr;
            mask_q  <= i_req_mask;
            wdata_q <= i_req_wdata;
            write_q <= i_req_wen;
        end
    end

    // Victim way and fill counters.
    always @(posedge i_clk) begin
        if (read_miss | write_miss) begin
            way_q    <= victim;
            fill_req <= 3'd0;
            fill_rsp <= 2'd0;
        end else begin
            if (o_mem_ren)
                fill_req <= fill_req + 3'd1;
            if (fill_word)
                fill_rsp <= fill_rsp + 2'd1;
        end
    end

    // Store queue. A store hit pushes the merged word, a memory write pops it.
    always @(posedge i_clk) begin
        if (i_rst) begin
            sq_head  <= 2'd0;
            sq_tail  <= 2'd0;
            sq_count <= 3'd0;
        end else begin
            if (store_hit) begin
                sq_addr[sq_tail] <= {lk_addr[31:2], 2'b00};
                sq_data[sq_tail] <= merged;
                sq_tail <= sq_tail + 2'd1;
            end
            if (sq_drain)
                sq_head <= sq_head + 2'd1;
            sq_count <= sq_count + {2'b00, store_hit} - {2'b00, sq_drain};
        end
    end

    // Data arrays. One write port per way: a fill word or a merged store.
    // Fills happen in FETCH_LINE, where the lookup address is the saved address.
    wire        data_we   = fill_word | store_hit;
    wire        data_way  = fill_word ? way_q : hit_way;
    wire [ 1:0] data_word = fill_word ? fill_rsp : lk_word;
    wire [31:0] data_in   = fill_word ? i_mem_rdata : merged;

    always @(posedge i_clk) begin
        if (data_we & ~data_way)
            datas0[lk_set][data_word] <= data_in;
        if (data_we & data_way)
            datas1[lk_set][data_word] <= data_in;
    end

    // Tags: installed when the fill finishes.
    always @(posedge i_clk) begin
        if (fill_done & ~way_q)
            tags0[lk_set] <= lk_tag;
        if (fill_done & way_q)
            tags1[lk_set] <= lk_tag;
    end

    // Valid and MRU. Every hit and every finished fill marks the way MRU.
    always @(posedge i_clk) begin
        if (i_rst) begin
            valid0 <= {DEPTH{1'b0}};
            valid1 <= {DEPTH{1'b0}};
            mru    <= {DEPTH{1'b0}};
        end else begin
            if (fill_done & ~way_q)
                valid0[lk_set] <= 1'b1;
            if (fill_done & way_q)
                valid1[lk_set] <= 1'b1;
            if (fill_done)
                mru[lk_set] <= way_q;
            else if (read_hit | store_hit)
                mru[lk_set] <= hit_way;
        end
    end
endmodule

`default_nettype wire

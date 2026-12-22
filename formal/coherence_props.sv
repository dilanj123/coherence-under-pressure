// Scoped formal properties for coherence_top (formal/coherence.sby;
// bounded BMC + cover, not an unbounded proof). Instantiated from
// coherence_top under `ifdef FORMAL, fed by debug ports so the
// properties can see cache/directory/memory state.
`default_nettype none
module coherence_props (
    input wire         clk,
    input wire         rst_n,
    input wire         req0_valid, req0_ready,
    input wire [1:0]   req0_op,
    input wire [5:0]   req0_addr,
    input wire [31:0]  req0_wdata,
    input wire         resp0_valid, resp0_ready,
    input wire [31:0]  resp0_data,
    input wire         resp0_hit,
    input wire         req1_valid, req1_ready,
    input wire [1:0]   req1_op,
    input wire [5:0]   req1_addr,
    input wire [31:0]  req1_wdata,
    input wire         resp1_valid, resp1_ready,
    input wire [31:0]  resp1_data,
    input wire         resp1_hit,
    input wire [3:0]   fsm_state,
    input wire [15:0]  dbg0_state, dbg1_state,
    input wire [31:0]  dbg0_tag, dbg1_tag,
    input wire [255:0] dbg0_data, dbg1_data,
    input wire [127:0] dbg_dir_state, dbg_dir_sharers,
    input wire [2047:0] dbg_mem
);
    // Encodings from coherence_pkg (Yosys has no import, so alias).
    localparam [1:0] I = coherence_pkg::I, S = coherence_pkg::S,
                     E = coherence_pkg::E, M = coherence_pkg::M;
    localparam [1:0] LOAD = coherence_pkg::LOAD,
                     STORE = coherence_pkg::STORE,
                     EVICT = coherence_pkg::EVICT;
    localparam [2:0] CMD_FILL = coherence_pkg::CMD_FILL,
                     CMD_UPDATE = coherence_pkg::CMD_UPDATE,
                     CMD_INV = coherence_pkg::CMD_INV,
                     CMD_TOUCH = coherence_pkg::CMD_TOUCH,
                     CMD_SET_STATE = coherence_pkg::CMD_SET_STATE;
    // Scoped formal properties (formal/coherence.sby; bounded BMC +
    // cover, not an unbounded proof). One symbolic line address
    // stands for all 64: properties are checked for that line under
    // arbitrary agent traffic to any address, so conflicts/evictions
    // are in scope. Only input assumption: req_op != 3 (undefined).
    // Properties live here, not in the wrapper, because the Yosys
    // frontend does not resolve hierarchical array references.
    (* anyconst *) wire [5:0] f_addr;
    wire [2:0] f_idx0 = {f_addr[1:0], 1'b0};
    wire [2:0] f_idx1 = {f_addr[1:0], 1'b1};
    wire f_c0_hit0 = dbg0_state[f_idx0*2 +: 2] != I &&
                     dbg0_tag[f_idx0*4 +: 4] == f_addr[5:2];
    wire f_c0_hit1 = dbg0_state[f_idx1*2 +: 2] != I &&
                     dbg0_tag[f_idx1*4 +: 4] == f_addr[5:2];
    wire f_c1_hit0 = dbg1_state[f_idx0*2 +: 2] != I &&
                     dbg1_tag[f_idx0*4 +: 4] == f_addr[5:2];
    wire f_c1_hit1 = dbg1_state[f_idx1*2 +: 2] != I &&
                     dbg1_tag[f_idx1*4 +: 4] == f_addr[5:2];
    wire [1:0] f_c0_state = f_c0_hit1 ? dbg0_state[f_idx1*2 +: 2] :
                            f_c0_hit0 ? dbg0_state[f_idx0*2 +: 2] : I;
    wire [1:0] f_c1_state = f_c1_hit1 ? dbg1_state[f_idx1*2 +: 2] :
                            f_c1_hit0 ? dbg1_state[f_idx0*2 +: 2] : I;
    wire [31:0] f_c0_data = f_c0_hit1 ? dbg0_data[f_idx1*32 +: 32]
                                      : dbg0_data[f_idx0*32 +: 32];
    wire [31:0] f_c1_data = f_c1_hit1 ? dbg1_data[f_idx1*32 +: 32]
                                      : dbg1_data[f_idx0*32 +: 32];

    // Hold reset low until clocked in once, so checking starts from
    // the known reset state. Later resets are allowed.
    reg f_seen_reset;
    initial f_seen_reset = 1'b0;
    initial assume(!rst_n);
    always @* if (!f_seen_reset) assume(!rst_n);
    always @(posedge clk) if (!rst_n) f_seen_reset <= 1'b1;
    always @* begin
        assume(req0_op != 2'd3);
        assume(req1_op != 2'd3);
    end

    // Shadow model: latest accepted store to f_addr wins; before any
    // store, the reset memory contents are expected.
    wire f_accept0 = req0_valid && req0_ready;
    wire f_accept1 = req1_valid && req1_ready;
    reg [31:0] f_shadow;
    reg        f_stored, f_pending_load, f_pending_agent;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            f_stored <= 1'b0; f_pending_load <= 1'b0; f_pending_agent <= 1'b0;
        end else if (f_accept0 && req0_addr == f_addr) begin
            if (req0_op == STORE) begin
                f_shadow <= req0_wdata; f_stored <= 1'b1;
            end
            f_pending_load  <= (req0_op == LOAD);
            f_pending_agent <= 1'b0;
        end else if (f_accept1 && req1_addr == f_addr) begin
            if (req1_op == STORE) begin
                f_shadow <= req1_wdata; f_stored <= 1'b1;
            end
            f_pending_load  <= (req1_op == LOAD);
            f_pending_agent <= 1'b1;
        end else if (f_pending_load &&
                     (f_pending_agent ? (resp1_valid && resp1_ready)
                                      : (resp0_valid && resp0_ready))) begin
            f_pending_load <= 1'b0;
        end
    end
    wire [31:0] f_expected = f_stored ? f_shadow
                                      : (32'hA500_0000 | {26'd0, f_addr});
    wire        f_resp_valid = f_pending_agent ? resp1_valid : resp0_valid;
    wire [31:0] f_resp_data  = f_pending_agent ? resp1_data  : resp0_data;

    // Remember stalled responses to check they hold.
    reg        f_stall0, f_stall1, f_stall0_hit, f_stall1_hit;
    reg [31:0] f_stall0_data, f_stall1_data;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            f_stall0 <= 1'b0; f_stall1 <= 1'b0;
            f_stall0_hit <= 1'b0; f_stall1_hit <= 1'b0;
            f_stall0_data <= 32'd0; f_stall1_data <= 32'd0;
        end else begin
            f_stall0 <= resp0_valid && !resp0_ready;
            f_stall0_data <= resp0_data; f_stall0_hit <= resp0_hit;
            f_stall1 <= resp1_valid && !resp1_ready;
            f_stall1_data <= resp1_data; f_stall1_hit <= resp1_hit;
        end
    end

    always @(posedge clk) begin
        if (f_seen_reset && rst_n) begin
            // SWMR: an M/E owner is the only copy.
            if (f_c0_state == M || f_c0_state == E) assert(f_c1_state == I);
            if (f_c1_state == M || f_c1_state == E) assert(f_c0_state == I);
    `ifndef FORMAL_NO_DATA
            // Clean copies match memory (so S copies agree).
            if (f_c0_state == S || f_c0_state == E)
                assert(f_c0_data == dbg_mem[f_addr*32 +: 32]);
            if (f_c1_state == S || f_c1_state == E)
                assert(f_c1_data == dbg_mem[f_addr*32 +: 32]);
    `endif
            // Directory exactly matches caches when quiescent.
            // Mid-transaction it legitimately lags (peer downgraded
            // or invalidated before the grant updates it).
            if (fsm_state == 4'd0 || fsm_state == 4'd13) begin
                if (f_c0_state == I && f_c1_state == I) begin
                    assert(dbg_dir_state[f_addr*2 +: 2] == I &&
                           dbg_dir_sharers[f_addr*2 +: 2] == 2'b00);
                end else if (f_c0_state == M || f_c0_state == E) begin
                    assert(dbg_dir_state[f_addr*2 +: 2] == f_c0_state &&
                           dbg_dir_sharers[f_addr*2 +: 2] == 2'b01);
                end else if (f_c1_state == M || f_c1_state == E) begin
                    assert(dbg_dir_state[f_addr*2 +: 2] == f_c1_state &&
                           dbg_dir_sharers[f_addr*2 +: 2] == 2'b10);
                end else begin
                    assert(dbg_dir_state[f_addr*2 +: 2] == S);
                    assert(dbg_dir_sharers[f_addr*2 +: 2] ==
                           {(f_c1_state == S), (f_c0_state == S)});
                end
            end
    `ifndef FORMAL_NO_DATA
            // Load returns latest store / reset data.
            if (f_pending_load && f_resp_valid)
                assert(f_resp_data == f_expected);
    `endif
    `ifndef FORMAL_NO_DATA
            // Stalled responses hold valid/data/hit.
            if (f_stall0) assert(resp0_valid &&
                                 resp0_data == f_stall0_data &&
                                 resp0_hit == f_stall0_hit);
            if (f_stall1) assert(resp1_valid &&
                                 resp1_data == f_stall1_data &&
                                 resp1_hit == f_stall1_hit);
    `endif
            // Reachability (cover task): assertions are not vacuous.
            cover(f_c0_state == M);
            cover(f_c0_state == S && f_c1_state == S);
            cover(f_c0_state == E || f_c1_state == E);
    `ifndef FORMAL_NO_DATA
            cover(f_pending_load && f_resp_valid && f_stored);
    `endif
        end
    end
endmodule
`default_nettype wire

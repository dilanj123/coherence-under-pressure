// The directory: per-line state + sharers, and the transaction FSM.
//
// One transaction at a time (serialized, so per-line ordering is
// trivially the acceptance order); the other agent sees req_ready
// low. Cache lookups come in from the two private caches (both look
// up lookup_addr); commands go back out one per cycle. Backing
// memory sits behind the mem_* ports. Counter events pulse out on
// inc_* in the cycle they happen.
`default_nettype none
module directory (
    input  wire        clk,
    input  wire        rst_n,
    // Agent ports.
    input  wire        req0_valid,
    output wire        req0_ready,
    input  wire [1:0]  req0_op,
    input  wire [5:0]  req0_addr,
    input  wire [31:0] req0_wdata,
    output wire        resp0_valid,
    input  wire        resp0_ready,
    output wire [31:0] resp0_data,
    output wire        resp0_hit,
    input  wire        req1_valid,
    output wire        req1_ready,
    input  wire [1:0]  req1_op,
    input  wire [5:0]  req1_addr,
    input  wire [31:0] req1_wdata,
    output wire        resp1_valid,
    input  wire        resp1_ready,
    output wire [31:0] resp1_data,
    output wire        resp1_hit,
    // Cache lookups (both caches look up lookup_addr).
    output wire [5:0]  lookup_addr,
    input  wire        c0_hit, c1_hit,
    input  wire [1:0]  c0_hit_state, c1_hit_state,
    input  wire [31:0] c0_hit_data, c1_hit_data,
    input  wire        c0_victim_way, c1_victim_way,
    input  wire [1:0]  c0_victim_state, c1_victim_state,
    input  wire [5:0]  c0_victim_addr, c1_victim_addr,
    input  wire [31:0] c0_victim_data, c1_victim_data,
    // Cache commands: one stream, aimed at requester or peer.
    output wire        cmd0_valid, cmd1_valid,
    output reg  [2:0]  cmd_op,
    output reg         cmd_way,
    output reg  [5:0]  cmd_addr,
    output reg  [1:0]  cmd_state,
    output reg  [31:0] cmd_data,
    output reg         cmd_write_data,
    // Backing memory.
    input  wire [31:0] mem_read_data,
    output reg         mem_write_valid,
    output reg  [5:0]  mem_write_addr,
    output reg  [31:0] mem_write_data,
    // Transport trace: one message per cycle when msg_valid.
    // 1 GetS 2 GetM 3 Upgrade 4 Inv 5 InvAck 6 Fwd 7 Data 8 Writeback
    // 9 CleanEvict 10 Grant. Sender: 0/1 agent, 2 directory.
    output reg         msg_valid,
    output reg  [3:0]  msg_code,
    output reg  [1:0]  msg_sender,
    // Counter event pulses.
    output wire inc_gets, inc_getm, inc_upgrade, inc_inv, inc_inv_ack,
    output wire inc_fwd, inc_intervention, inc_writeback,
    output wire inc_exclusive_grant, inc_silent_em, inc_clean_evict,
    output wire inc_hit, inc_miss
`ifdef FORMAL
    , output wire [3:0]   dbg_state,
      output wire [127:0] dbg_dir_state,
      output wire [127:0] dbg_dir_sharers
`endif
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
    localparam ST_IDLE = 4'd0, ST_LOOKUP = 4'd1, ST_VICTIM = 4'd2,
               ST_VICTIM_ACK = 4'd3, ST_PEER = 4'd4, ST_FWD = 4'd5,
               ST_DATA = 4'd6, ST_INV = 4'd7, ST_INV_ACK = 4'd8,
               ST_GRANT = 4'd9, ST_APPLY = 4'd10, ST_EVICT = 4'd11,
               ST_EVICT_ACK = 4'd12, ST_RESP = 4'd13;
    reg [3:0] state;

    // Latched transaction.
    reg        txn_agent, priority_agent;
    reg [1:0]  txn_op;
    reg [5:0]  txn_addr;
    reg [31:0] txn_wdata, resp_data;
    reg        resp_hit, after_inv_grant, grant_shared;
    reg [5:0]  victim_addr;
    reg [1:0]  victim_state;
    reg [31:0] victim_data;

    // Directory entries.
    reg [1:0]  dir_state   [0:63];
    reg [1:0]  dir_sharers [0:63];   // for E/M this is the owner bit

`ifdef FORMAL
    assign dbg_state = state;
    genvar g;
    generate
        for (g = 0; g < 64; g = g + 1) begin : dbg
            assign dbg_dir_state[g*2 +: 2]   = dir_state[g];
            assign dbg_dir_sharers[g*2 +: 2] = dir_sharers[g];
        end
    endgenerate
`endif

    assign lookup_addr = txn_addr;
    wire        req_hit        = txn_agent ? c1_hit : c0_hit;
    wire [1:0]  req_hit_state  = txn_agent ? c1_hit_state : c0_hit_state;
    wire [31:0] req_hit_data   = txn_agent ? c1_hit_data : c0_hit_data;
    wire [1:0]  peer_state     = txn_agent ? c0_hit_state : c1_hit_state;
    wire [31:0] peer_data      = txn_agent ? c0_hit_data : c1_hit_data;
    wire        req_victim_way = txn_agent ? c1_victim_way : c0_victim_way;
    // The directory, not a peek at the peer cache, decides who holds a line.
    wire        peer_holder = dir_sharers[txn_addr][~txn_agent];

    // --- agent ports ------------------------------------------------------
    wire chosen = (req0_valid && req1_valid) ? priority_agent :
                  req1_valid ? 1'b1 : 1'b0;
    assign req0_ready = (state == ST_IDLE) && !chosen && req0_valid;
    assign req1_ready = (state == ST_IDLE) &&  chosen && req1_valid;
    assign resp0_valid = (state == ST_RESP) && !txn_agent;
    assign resp1_valid = (state == ST_RESP) &&  txn_agent;
    assign resp0_data = resp_data;  assign resp1_data = resp_data;
    assign resp0_hit  = resp_hit;   assign resp1_hit  = resp_hit;
    wire resp_ready = txn_agent ? resp1_ready : resp0_ready;

    // --- message trace (combinational from state) -------------------------
    always @* begin
        msg_valid = 1'b1; msg_code = 4'd0; msg_sender = {1'b0, txn_agent};
        case (state)
            ST_LOOKUP: begin
                if (!req_hit && txn_op == LOAD)  msg_code = 4'd1;
                else if (!req_hit && txn_op == STORE) msg_code = 4'd2;
                else if (req_hit && txn_op == STORE && req_hit_state == S)
                    msg_code = 4'd3;
                else msg_valid = 1'b0;
            end
            ST_VICTIM, ST_EVICT: msg_code =
                ((state == ST_VICTIM ? victim_state : req_hit_state) == M)
                    ? 4'd8 : 4'd9;
            ST_FWD:     begin msg_code = 4'd6;  msg_sender = 2'd2; end
            ST_DATA:    begin msg_code = 4'd7;  msg_sender = {1'b0, ~txn_agent}; end
            ST_INV:     begin msg_code = 4'd4;  msg_sender = 2'd2; end
            ST_INV_ACK: begin msg_code = 4'd5;  msg_sender = {1'b0, ~txn_agent}; end
            ST_GRANT:   begin msg_code = 4'd10; msg_sender = 2'd2; end
            default: msg_valid = 1'b0;
        endcase
    end

    // --- cache command decode (combinational from state) ------------------
    reg cmd_valid, cmd_to_peer;
    always @* begin
        cmd_valid = 1'b0; cmd_to_peer = 1'b0; cmd_op = CMD_FILL;
        cmd_way = req_victim_way; cmd_addr = txn_addr; cmd_state = I;
        cmd_data = txn_wdata; cmd_write_data = 1'b0;
        case (state)
            ST_LOOKUP: begin
                if (req_hit && txn_op == LOAD) begin
                    cmd_valid = 1'b1; cmd_op = CMD_TOUCH;
                end else if (req_hit && txn_op == STORE &&
                             (req_hit_state == M || req_hit_state == E)) begin
                    cmd_valid = 1'b1; cmd_op = CMD_UPDATE; cmd_state = M;
                    cmd_write_data = 1'b1;
                end
            end
            ST_VICTIM: begin
                cmd_valid = 1'b1; cmd_op = CMD_INV; cmd_addr = victim_addr;
            end
            ST_EVICT: begin
                cmd_valid = 1'b1; cmd_op = CMD_INV;
            end
            ST_DATA: begin  // peer downgrades E/M -> S, data forwarded
                cmd_valid = 1'b1; cmd_to_peer = 1'b1;
                cmd_op = CMD_SET_STATE; cmd_state = S;
            end
            ST_INV: begin
                cmd_valid = 1'b1; cmd_to_peer = 1'b1; cmd_op = CMD_INV;
            end
            ST_GRANT: begin
                cmd_valid = 1'b1; cmd_op = CMD_FILL;
                if (txn_op == STORE) begin
                    cmd_state = M; cmd_data = txn_wdata;
                end else if (grant_shared) begin
                    cmd_state = S; cmd_data = mem_read_data;
                end else begin
                    cmd_state = E; cmd_data = mem_read_data;
                end
            end
            ST_APPLY: begin  // S-store after invalidation
                cmd_valid = 1'b1; cmd_op = CMD_UPDATE; cmd_state = M;
                cmd_write_data = 1'b1;
            end
            default: ;
        endcase
    end
    assign cmd0_valid = cmd_valid && ((txn_agent == 1'b0) != cmd_to_peer);
    assign cmd1_valid = cmd_valid && ((txn_agent == 1'b1) != cmd_to_peer);

    // --- memory write port (writebacks and interventions) -----------------
    always @* begin
        mem_write_valid = 1'b0;
        mem_write_addr  = txn_addr;
        mem_write_data  = peer_data;
        case (state)
            ST_VICTIM: if (victim_state == M) begin
                mem_write_valid = 1'b1;
                mem_write_addr  = victim_addr;
                mem_write_data  = victim_data;
            end
            ST_DATA:   if (peer_state == M) mem_write_valid = 1'b1;
            ST_INV:    if (peer_state == M) mem_write_valid = 1'b1;
            ST_EVICT:  if (req_hit_state == M) begin
                mem_write_valid = 1'b1;
                mem_write_data  = req_hit_data;
            end
            default: ;
        endcase
    end

    // --- counter events -----------------------------------------------------
    // Same conditions under which the FSM below takes each path.
    wire lookup_silent_em = (state == ST_LOOKUP) && txn_op != EVICT &&
        req_hit && txn_op != LOAD && req_hit_state == E;
    wire lookup_upgrade = (state == ST_LOOKUP) && txn_op != EVICT &&
        req_hit && txn_op != LOAD && req_hit_state != M &&
        req_hit_state != E;
    wire lookup_miss = (state == ST_LOOKUP) && txn_op != EVICT && !req_hit;
    assign inc_hit   = (state == ST_LOOKUP) && req_hit;
    assign inc_miss  = (state == ST_LOOKUP) && !req_hit;
    assign inc_silent_em = lookup_silent_em;
    assign inc_upgrade   = lookup_upgrade;
    assign inc_gets      = lookup_miss && txn_op == LOAD;
    assign inc_getm      = lookup_miss && txn_op != LOAD;
    assign inc_writeback =
        ((state == ST_VICTIM) && victim_state == M) ||
        ((state == ST_DATA)   && peer_state == M) ||
        ((state == ST_INV)    && peer_state == M) ||
        ((state == ST_EVICT)  && req_hit_state == M);
    assign inc_clean_evict =
        ((state == ST_VICTIM) && victim_state != M) ||
        ((state == ST_EVICT)  && req_hit_state != M);
    assign inc_fwd =
        (state == ST_DATA) ||
        ((state == ST_INV) && (peer_state == M || peer_state == E));
    assign inc_intervention =
        ((state == ST_DATA) && peer_state == M) ||
        ((state == ST_INV)  && peer_state == M);
    assign inc_inv     = (state == ST_INV);
    assign inc_inv_ack = (state == ST_INV_ACK);
    assign inc_exclusive_grant = (state == ST_GRANT) &&
        txn_op != STORE && !grant_shared;

    // Directory sharers after removing the requester from a line.
    wire [1:0] sharers_without_req =
        dir_sharers[victim_addr] & (txn_agent ? 2'b01 : 2'b10);
    wire [1:0] sharers_without_req_txn =
        dir_sharers[txn_addr] & (txn_agent ? 2'b01 : 2'b10);

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_IDLE; txn_agent <= 1'b0; priority_agent <= 1'b0;
            txn_op <= LOAD; txn_addr <= 6'd0; txn_wdata <= 32'd0;
            resp_data <= 32'd0; resp_hit <= 1'b0; after_inv_grant <= 1'b0; grant_shared <= 1'b0;
            victim_addr <= 6'd0; victim_state <= I; victim_data <= 32'd0;
            for (i = 0; i < 64; i = i + 1) begin
                dir_state[i] <= I; dir_sharers[i] <= 2'b00;
            end
        end else begin
            case (state)
            ST_IDLE: if (req0_valid || req1_valid) begin
                txn_agent <= chosen;
                priority_agent <= ~chosen;   // round-robin next time
                txn_op    <= chosen ? req1_op    : req0_op;
                txn_addr  <= chosen ? req1_addr  : req0_addr;
                txn_wdata <= chosen ? req1_wdata : req0_wdata;
                state <= ST_LOOKUP;
            end

            ST_LOOKUP: begin
                resp_hit <= req_hit;
                victim_addr  <= txn_agent ? c1_victim_addr : c0_victim_addr;
                victim_state <= txn_agent ? c1_victim_state : c0_victim_state;
                victim_data  <= txn_agent ? c1_victim_data : c0_victim_data;
                if (txn_op == EVICT) begin
                    resp_data <= req_hit ? req_hit_data : 32'd0;
                    state <= req_hit ? ST_EVICT : ST_RESP;
                end else if (req_hit && txn_op == LOAD) begin
                    resp_data <= req_hit_data; state <= ST_RESP;
                end else if (req_hit && req_hit_state == M) begin
                    resp_data <= txn_wdata; state <= ST_RESP;
                end else if (req_hit && req_hit_state == E) begin
                    // Silent E -> M: no message sent.
                    dir_state[txn_addr] <= M;
                    dir_sharers[txn_addr] <= txn_agent ? 2'b10 : 2'b01;
                    resp_data <= txn_wdata; state <= ST_RESP;
                end else if (req_hit) begin               // S store: upgrade
                    after_inv_grant <= 1'b0;
                    state <= peer_holder ? ST_INV : ST_APPLY;
                end else begin                            // miss
                    state <= ((txn_agent ? c1_victim_state : c0_victim_state) != I)
                             ? ST_VICTIM : ST_PEER;
                end
            end

            ST_VICTIM: begin  // write back / drop victim before the fill
                dir_sharers[victim_addr] <= sharers_without_req;
                dir_state[victim_addr] <=
                    (sharers_without_req != 2'b00) ? S : I;
                state <= ST_VICTIM_ACK;
            end
            ST_VICTIM_ACK: state <= ST_PEER;

            ST_PEER: begin  // what does the directory say the peer holds?
                grant_shared <= (txn_op == LOAD) && peer_holder;
                if (txn_op == LOAD && peer_holder && dir_state[txn_addr] != S)
                    state <= ST_FWD;               // E/M: forward request
                else if (txn_op == STORE && peer_holder) begin
                    after_inv_grant <= 1'b1; state <= ST_INV;
                end else
                    state <= ST_GRANT;
            end

            ST_FWD: state <= ST_DATA;
            ST_DATA: state <= ST_GRANT;  // peer downgraded, data forwarded

            ST_INV: state <= ST_INV_ACK;
            ST_INV_ACK: state <= after_inv_grant ? ST_GRANT : ST_APPLY;

            ST_GRANT: begin
                if (txn_op == STORE) begin
                    dir_state[txn_addr] <= M;
                    dir_sharers[txn_addr] <= txn_agent ? 2'b10 : 2'b01;
                    resp_data <= txn_wdata;
                end else if (grant_shared) begin
                    dir_state[txn_addr] <= S;
                    dir_sharers[txn_addr] <= 2'b11;
                    resp_data <= mem_read_data;
                end else begin
                    dir_state[txn_addr] <= E;
                    dir_sharers[txn_addr] <= txn_agent ? 2'b10 : 2'b01;
                    resp_data <= mem_read_data;
                end
                state <= ST_RESP;
            end

            ST_APPLY: begin
                dir_state[txn_addr] <= M;
                dir_sharers[txn_addr] <= txn_agent ? 2'b10 : 2'b01;
                resp_data <= txn_wdata;
                state <= ST_RESP;
            end

            ST_EVICT: begin
                dir_sharers[txn_addr] <= sharers_without_req_txn;
                dir_state[txn_addr] <=
                    (sharers_without_req_txn != 2'b00) ? S : I;
                state <= ST_EVICT_ACK;
            end
            ST_EVICT_ACK: state <= ST_RESP;

            ST_RESP: if (resp_ready) state <= ST_IDLE;
            default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire

// Coherence Under Pressure: directory MESI for two agents.
//
// Two private 4-set x 2-way write-back caches, one directory, 64 lines of
// backing SRAM. Single clock. The directory runs ONE transaction at a time
// (serialized, so per-line ordering is trivially the acceptance order);
// the other agent simply sees req_ready low. That is the deliberate scope:
// no CPU, no NoC, no CHI, no multiple outstanding transactions.
//
// Agent ops: 0 load, 1 store, 2 evict (explicit). Response data is the
// loaded word, the stored word, or the evicted word (0 if absent).
// Memory resets to 0xA500_0000 | addr so tests can tell lines apart.
`default_nettype none
module coherence_top (
    input  wire        clk,
    input  wire        rst_n,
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
    // Transport trace: one message per cycle when msg_valid.
    // 1 GetS 2 GetM 3 Upgrade 4 Inv 5 InvAck 6 Fwd 7 Data 8 Writeback
    // 9 CleanEvict 10 Grant. Sender: 0/1 agent, 2 directory.
    output reg         msg_valid,
    output reg  [3:0]  msg_code,
    output reg  [1:0]  msg_sender,
    // Event counters (match model/coherence_oracle.py counts).
    output reg  [15:0] cnt_gets, cnt_getm, cnt_upgrade, cnt_inv, cnt_inv_ack,
    output reg  [15:0] cnt_fwd, cnt_intervention, cnt_writeback,
    output reg  [15:0] cnt_exclusive_grant, cnt_silent_em, cnt_clean_evict,
    output reg  [15:0] cnt_hit, cnt_miss
);
    localparam I = 2'd0, S = 2'd1, E = 2'd2, M = 2'd3;
    localparam LOAD = 2'd0, STORE = 2'd1, EVICT = 2'd2;
    localparam CMD_FILL = 3'd0, CMD_UPDATE = 3'd1, CMD_INV = 3'd2,
               CMD_TOUCH = 3'd3, CMD_SET_STATE = 3'd4;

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

    // Directory + backing SRAM.
    reg [1:0]  dir_state   [0:63];
    reg [1:0]  dir_sharers [0:63];   // for E/M this is the owner bit
    reg [31:0] mem         [0:63];

    // --- caches ---------------------------------------------------------
    wire        c_hit [0:1];
    wire [1:0]  c_hit_state [0:1];
    wire [31:0] c_hit_data [0:1];
    wire        c_victim_way [0:1];
    wire [1:0]  c_victim_state [0:1];
    wire [5:0]  c_victim_addr [0:1];
    wire [31:0] c_victim_data [0:1];

    // One command stream, aimed at the requester or the peer each cycle.
    reg        cmd_valid, cmd_to_peer, cmd_way, cmd_write_data;
    reg [2:0]  cmd_op;
    reg [5:0]  cmd_addr;
    reg [1:0]  cmd_state;
    reg [31:0] cmd_data;
    wire cmd0_valid = cmd_valid && ((txn_agent == 1'b0) != cmd_to_peer);
    wire cmd1_valid = cmd_valid && ((txn_agent == 1'b1) != cmd_to_peer);

    private_cache cache0 (.clk(clk), .rst_n(rst_n), .lookup_addr(txn_addr),
        .hit(c_hit[0]), .hit_state(c_hit_state[0]),
        .hit_data(c_hit_data[0]), .victim_way(c_victim_way[0]),
        .victim_state(c_victim_state[0]), .victim_addr(c_victim_addr[0]),
        .victim_data(c_victim_data[0]), .cmd_valid(cmd0_valid),
        .cmd_op(cmd_op), .cmd_way(cmd_way), .cmd_addr(cmd_addr),
        .cmd_state(cmd_state), .cmd_data(cmd_data),
        .cmd_write_data(cmd_write_data));
    private_cache cache1 (.clk(clk), .rst_n(rst_n), .lookup_addr(txn_addr),
        .hit(c_hit[1]), .hit_state(c_hit_state[1]),
        .hit_data(c_hit_data[1]), .victim_way(c_victim_way[1]),
        .victim_state(c_victim_state[1]), .victim_addr(c_victim_addr[1]),
        .victim_data(c_victim_data[1]), .cmd_valid(cmd1_valid),
        .cmd_op(cmd_op), .cmd_way(cmd_way), .cmd_addr(cmd_addr),
        .cmd_state(cmd_state), .cmd_data(cmd_data),
        .cmd_write_data(cmd_write_data));

    wire        req_hit        = c_hit[txn_agent];
    wire [1:0]  req_hit_state  = c_hit_state[txn_agent];
    wire [31:0] req_hit_data   = c_hit_data[txn_agent];
    wire [1:0]  peer_state     = c_hit_state[~txn_agent];
    wire [31:0] peer_data      = c_hit_data[~txn_agent];
    wire        req_victim_way = c_victim_way[txn_agent];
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
                    cmd_state = S; cmd_data = mem[txn_addr];
                end else begin
                    cmd_state = E; cmd_data = mem[txn_addr];
                end
            end
            ST_APPLY: begin  // S-store after invalidation
                cmd_valid = 1'b1; cmd_op = CMD_UPDATE; cmd_state = M;
                cmd_write_data = 1'b1;
            end
            default: ;
        endcase
    end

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
            cnt_gets <= 0; cnt_getm <= 0; cnt_upgrade <= 0; cnt_inv <= 0;
            cnt_inv_ack <= 0; cnt_fwd <= 0; cnt_intervention <= 0;
            cnt_writeback <= 0; cnt_exclusive_grant <= 0; cnt_silent_em <= 0;
            cnt_clean_evict <= 0; cnt_hit <= 0; cnt_miss <= 0;
            for (i = 0; i < 64; i = i + 1) begin
                dir_state[i] <= I; dir_sharers[i] <= 2'b00;
                mem[i] <= 32'hA500_0000 | i[31:0];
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
                if (req_hit) cnt_hit <= cnt_hit + 1;
                else         cnt_miss <= cnt_miss + 1;
                victim_addr  <= c_victim_addr[txn_agent];
                victim_state <= c_victim_state[txn_agent];
                victim_data  <= c_victim_data[txn_agent];
                if (txn_op == EVICT) begin
                    resp_data <= req_hit ? req_hit_data : 32'd0;
                    state <= req_hit ? ST_EVICT : ST_RESP;
                end else if (req_hit && txn_op == LOAD) begin
                    resp_data <= req_hit_data; state <= ST_RESP;
                end else if (req_hit && req_hit_state == M) begin
                    resp_data <= txn_wdata; state <= ST_RESP;
                end else if (req_hit && req_hit_state == E) begin
                    cnt_silent_em <= cnt_silent_em + 1;   // no message sent
                    dir_state[txn_addr] <= M;
                    dir_sharers[txn_addr] <= txn_agent ? 2'b10 : 2'b01;
                    resp_data <= txn_wdata; state <= ST_RESP;
                end else if (req_hit) begin               // S store: upgrade
                    cnt_upgrade <= cnt_upgrade + 1;
                    after_inv_grant <= 1'b0;
                    state <= peer_holder ? ST_INV : ST_APPLY;
                end else begin                            // miss
                    if (txn_op == LOAD) cnt_gets <= cnt_gets + 1;
                    else                cnt_getm <= cnt_getm + 1;
                    state <= (c_victim_state[txn_agent] != I)
                             ? ST_VICTIM : ST_PEER;
                end
            end

            ST_VICTIM: begin  // write back / drop victim before the fill
                if (victim_state == M) begin
                    mem[victim_addr] <= victim_data;
                    cnt_writeback <= cnt_writeback + 1;
                end else begin
                    cnt_clean_evict <= cnt_clean_evict + 1;
                end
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
            ST_DATA: begin  // dirty intervention: data to requester + memory
                cnt_fwd <= cnt_fwd + 1;
                if (peer_state == M) begin
                    mem[txn_addr] <= peer_data;
                    cnt_intervention <= cnt_intervention + 1;
                    cnt_writeback <= cnt_writeback + 1;
                end
                state <= ST_GRANT;
            end

            ST_INV: begin
                cnt_inv <= cnt_inv + 1;
                if (peer_state == M) begin
                    mem[txn_addr] <= peer_data;
                    cnt_intervention <= cnt_intervention + 1;
                    cnt_writeback <= cnt_writeback + 1;
                    cnt_fwd <= cnt_fwd + 1;
                end else if (peer_state == E) begin
                    cnt_fwd <= cnt_fwd + 1;
                end
                state <= ST_INV_ACK;
            end
            ST_INV_ACK: begin
                cnt_inv_ack <= cnt_inv_ack + 1;
                state <= after_inv_grant ? ST_GRANT : ST_APPLY;
            end

            ST_GRANT: begin
                if (txn_op == STORE) begin
                    dir_state[txn_addr] <= M;
                    dir_sharers[txn_addr] <= txn_agent ? 2'b10 : 2'b01;
                    resp_data <= txn_wdata;
                end else if (grant_shared) begin
                    dir_state[txn_addr] <= S;
                    dir_sharers[txn_addr] <= 2'b11;
                    resp_data <= mem[txn_addr];
                end else begin
                    cnt_exclusive_grant <= cnt_exclusive_grant + 1;
                    dir_state[txn_addr] <= E;
                    dir_sharers[txn_addr] <= txn_agent ? 2'b10 : 2'b01;
                    resp_data <= mem[txn_addr];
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
                if (req_hit_state == M) begin
                    mem[txn_addr] <= req_hit_data;
                    cnt_writeback <= cnt_writeback + 1;
                end else begin
                    cnt_clean_evict <= cnt_clean_evict + 1;
                end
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

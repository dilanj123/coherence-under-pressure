// Coherence Under Pressure: directory MESI for two agents.
//
// Two private 4-set x 2-way write-back caches, one directory, 64
// lines of backing SRAM. Single clock, one transaction at a time.
// No CPU, no NoC, no CHI, no multiple outstanding transactions.
//
// Agent ops: 0 load, 1 store, 2 evict (explicit). Response data is
// the loaded word, the stored word, or the evicted word (0 if
// absent). This file is just wiring; the pieces are in
// private_cache.sv, directory.sv, backing_sram.sv and
// coherence_counters.sv.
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
    output wire        msg_valid,
    output wire [3:0]  msg_code,
    output wire [1:0]  msg_sender,
    // Event counters (match model/coherence_oracle.py counts).
    output wire [15:0] cnt_gets, cnt_getm, cnt_upgrade, cnt_inv, cnt_inv_ack,
    output wire [15:0] cnt_fwd, cnt_intervention, cnt_writeback,
    output wire [15:0] cnt_exclusive_grant, cnt_silent_em, cnt_clean_evict,
    output wire [15:0] cnt_hit, cnt_miss
);
    wire [5:0]  lookup_addr;
    wire        c0_hit, c1_hit;
    wire [1:0]  c0_hit_state, c1_hit_state;
    wire [31:0] c0_hit_data, c1_hit_data;
    wire        c0_victim_way, c1_victim_way;
    wire [1:0]  c0_victim_state, c1_victim_state;
    wire [5:0]  c0_victim_addr, c1_victim_addr;
    wire [31:0] c0_victim_data, c1_victim_data;

    wire        cmd0_valid, cmd1_valid, cmd_way, cmd_write_data;
    wire [2:0]  cmd_op;
    wire [5:0]  cmd_addr;
    wire [1:0]  cmd_state;
    wire [31:0] cmd_data;

    wire [31:0] mem_read_data, mem_write_data;
    wire        mem_write_valid;
    wire [5:0]  mem_write_addr;

    wire inc_gets, inc_getm, inc_upgrade, inc_inv, inc_inv_ack;
    wire inc_fwd, inc_intervention, inc_writeback;
    wire inc_exclusive_grant, inc_silent_em, inc_clean_evict;
    wire inc_hit, inc_miss;

`ifdef FORMAL
    wire [15:0]   dbg0_state, dbg1_state;
    wire [31:0]   dbg0_tag, dbg1_tag;
    wire [255:0]  dbg0_data, dbg1_data;
    wire [3:0]    dbg_fsm_state;
    wire [127:0]  dbg_dir_state, dbg_dir_sharers;
    wire [2047:0] dbg_mem;
`endif

    private_cache cache0 (
        .clk(clk), .rst_n(rst_n), .lookup_addr(lookup_addr),
        .hit(c0_hit), .hit_state(c0_hit_state), .hit_data(c0_hit_data),
        .victim_way(c0_victim_way), .victim_state(c0_victim_state),
        .victim_addr(c0_victim_addr), .victim_data(c0_victim_data),
        .cmd_valid(cmd0_valid), .cmd_op(cmd_op), .cmd_way(cmd_way),
        .cmd_addr(cmd_addr), .cmd_state(cmd_state), .cmd_data(cmd_data),
        .cmd_write_data(cmd_write_data)
`ifdef FORMAL
        , .dbg_state(dbg0_state), .dbg_tag(dbg0_tag), .dbg_data(dbg0_data)
`endif
    );

    private_cache cache1 (
        .clk(clk), .rst_n(rst_n), .lookup_addr(lookup_addr),
        .hit(c1_hit), .hit_state(c1_hit_state), .hit_data(c1_hit_data),
        .victim_way(c1_victim_way), .victim_state(c1_victim_state),
        .victim_addr(c1_victim_addr), .victim_data(c1_victim_data),
        .cmd_valid(cmd1_valid), .cmd_op(cmd_op), .cmd_way(cmd_way),
        .cmd_addr(cmd_addr), .cmd_state(cmd_state), .cmd_data(cmd_data),
        .cmd_write_data(cmd_write_data)
`ifdef FORMAL
        , .dbg_state(dbg1_state), .dbg_tag(dbg1_tag), .dbg_data(dbg1_data)
`endif
    );

    directory dir (
        .clk(clk), .rst_n(rst_n),
        .req0_valid(req0_valid), .req0_ready(req0_ready),
        .req0_op(req0_op), .req0_addr(req0_addr), .req0_wdata(req0_wdata),
        .resp0_valid(resp0_valid), .resp0_ready(resp0_ready),
        .resp0_data(resp0_data), .resp0_hit(resp0_hit),
        .req1_valid(req1_valid), .req1_ready(req1_ready),
        .req1_op(req1_op), .req1_addr(req1_addr), .req1_wdata(req1_wdata),
        .resp1_valid(resp1_valid), .resp1_ready(resp1_ready),
        .resp1_data(resp1_data), .resp1_hit(resp1_hit),
        .lookup_addr(lookup_addr),
        .c0_hit(c0_hit), .c1_hit(c1_hit),
        .c0_hit_state(c0_hit_state), .c1_hit_state(c1_hit_state),
        .c0_hit_data(c0_hit_data), .c1_hit_data(c1_hit_data),
        .c0_victim_way(c0_victim_way), .c1_victim_way(c1_victim_way),
        .c0_victim_state(c0_victim_state),
        .c1_victim_state(c1_victim_state),
        .c0_victim_addr(c0_victim_addr), .c1_victim_addr(c1_victim_addr),
        .c0_victim_data(c0_victim_data), .c1_victim_data(c1_victim_data),
        .cmd0_valid(cmd0_valid), .cmd1_valid(cmd1_valid),
        .cmd_op(cmd_op), .cmd_way(cmd_way), .cmd_addr(cmd_addr),
        .cmd_state(cmd_state), .cmd_data(cmd_data),
        .cmd_write_data(cmd_write_data),
        .mem_read_data(mem_read_data),
        .mem_write_valid(mem_write_valid),
        .mem_write_addr(mem_write_addr), .mem_write_data(mem_write_data),
        .msg_valid(msg_valid), .msg_code(msg_code),
        .msg_sender(msg_sender),
        .inc_gets(inc_gets), .inc_getm(inc_getm),
        .inc_upgrade(inc_upgrade), .inc_inv(inc_inv),
        .inc_inv_ack(inc_inv_ack), .inc_fwd(inc_fwd),
        .inc_intervention(inc_intervention),
        .inc_writeback(inc_writeback),
        .inc_exclusive_grant(inc_exclusive_grant),
        .inc_silent_em(inc_silent_em),
        .inc_clean_evict(inc_clean_evict),
        .inc_hit(inc_hit), .inc_miss(inc_miss)
`ifdef FORMAL
        , .dbg_state(dbg_fsm_state),
          .dbg_dir_state(dbg_dir_state),
          .dbg_dir_sharers(dbg_dir_sharers)
`endif
    );

    backing_sram sram (
        .clk(clk), .rst_n(rst_n),
        .read_addr(lookup_addr), .read_data(mem_read_data),
        .write_valid(mem_write_valid), .write_addr(mem_write_addr),
        .write_data(mem_write_data)
`ifdef FORMAL
        , .dbg_mem(dbg_mem)
`endif
    );

    coherence_counters counters (
        .clk(clk), .rst_n(rst_n),
        .inc_gets(inc_gets), .inc_getm(inc_getm),
        .inc_upgrade(inc_upgrade), .inc_inv(inc_inv),
        .inc_inv_ack(inc_inv_ack), .inc_fwd(inc_fwd),
        .inc_intervention(inc_intervention),
        .inc_writeback(inc_writeback),
        .inc_exclusive_grant(inc_exclusive_grant),
        .inc_silent_em(inc_silent_em),
        .inc_clean_evict(inc_clean_evict),
        .inc_hit(inc_hit), .inc_miss(inc_miss),
        .cnt_gets(cnt_gets), .cnt_getm(cnt_getm),
        .cnt_upgrade(cnt_upgrade), .cnt_inv(cnt_inv),
        .cnt_inv_ack(cnt_inv_ack), .cnt_fwd(cnt_fwd),
        .cnt_intervention(cnt_intervention),
        .cnt_writeback(cnt_writeback),
        .cnt_exclusive_grant(cnt_exclusive_grant),
        .cnt_silent_em(cnt_silent_em),
        .cnt_clean_evict(cnt_clean_evict),
        .cnt_hit(cnt_hit), .cnt_miss(cnt_miss)
    );

`ifdef FORMAL
    coherence_props props (
        .clk(clk), .rst_n(rst_n),
        .req0_valid(req0_valid), .req0_ready(req0_ready),
        .req0_op(req0_op), .req0_addr(req0_addr), .req0_wdata(req0_wdata),
        .resp0_valid(resp0_valid), .resp0_ready(resp0_ready),
        .resp0_data(resp0_data), .resp0_hit(resp0_hit),
        .req1_valid(req1_valid), .req1_ready(req1_ready),
        .req1_op(req1_op), .req1_addr(req1_addr), .req1_wdata(req1_wdata),
        .resp1_valid(resp1_valid), .resp1_ready(resp1_ready),
        .resp1_data(resp1_data), .resp1_hit(resp1_hit),
        .fsm_state(dbg_fsm_state),
        .dbg0_state(dbg0_state), .dbg0_tag(dbg0_tag),
        .dbg0_data(dbg0_data),
        .dbg1_state(dbg1_state), .dbg1_tag(dbg1_tag),
        .dbg1_data(dbg1_data),
        .dbg_dir_state(dbg_dir_state),
        .dbg_dir_sharers(dbg_dir_sharers),
        .dbg_mem(dbg_mem)
    );
`endif
endmodule
`default_nettype wire

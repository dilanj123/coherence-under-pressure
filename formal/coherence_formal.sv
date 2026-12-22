// Formal harness for coherence_top (SymbiYosys, coherence.sby).
// The properties themselves live in rtl/coherence_top.sv under
// `ifdef FORMAL (SWMR, clean-data, directory consistency at
// quiescent points, load-returns-latest-store shadow model,
// response stability, plus cover points) -- they need cache /
// directory internals that hierarchical references cannot reach
// in the Yosys frontend. This wrapper just leaves both agent
// ports unconstrained; counters/trace are unconnected so they
// prune out of the solver problem.
`default_nettype none
module coherence_formal (
    input wire        clk,
    input wire        rst_n,
    input wire        req0_valid,
    input wire [1:0]  req0_op,
    input wire [5:0]  req0_addr,
    input wire [31:0] req0_wdata,
    input wire        resp0_ready,
    input wire        req1_valid,
    input wire [1:0]  req1_op,
    input wire [5:0]  req1_addr,
    input wire [31:0] req1_wdata,
    input wire        resp1_ready
);
    wire        req0_ready, resp0_valid, resp0_hit;
    wire        req1_ready, resp1_valid, resp1_hit;
    wire [31:0] resp0_data, resp1_data;

    coherence_top dut (
        .clk(clk), .rst_n(rst_n),
        .req0_valid(req0_valid), .req0_ready(req0_ready),
        .req0_op(req0_op), .req0_addr(req0_addr), .req0_wdata(req0_wdata),
        .resp0_valid(resp0_valid), .resp0_ready(resp0_ready),
        .resp0_data(resp0_data), .resp0_hit(resp0_hit),
        .req1_valid(req1_valid), .req1_ready(req1_ready),
        .req1_op(req1_op), .req1_addr(req1_addr), .req1_wdata(req1_wdata),
        .resp1_valid(resp1_valid), .resp1_ready(resp1_ready),
        .resp1_data(resp1_data), .resp1_hit(resp1_hit),
        .msg_valid(), .msg_code(), .msg_sender(),
        .cnt_gets(), .cnt_getm(), .cnt_upgrade(), .cnt_inv(),
        .cnt_inv_ack(), .cnt_fwd(), .cnt_intervention(), .cnt_writeback(),
        .cnt_exclusive_grant(), .cnt_silent_em(), .cnt_clean_evict(),
        .cnt_hit(), .cnt_miss());
endmodule
`default_nettype wire

// Out-of-context shell for ECP5 core timing only (see README.md).
// coherence_top has 84 input bits and 285 output bits (the 13 counters
// are most of it) and there is no board/pinout, so routing the bare top
// would measure pin placement, not the core. Instead every core input
// is driven by a shift-register FF fed from serial_in, every core
// output is captured in a FF, and the captured bits are XOR-reduced
// through a register to one pin so nothing is trimmed.
// Not a functional top: it says nothing about real IO timing.
`default_nettype none
module coherence_ooc (
    input  wire clk,
    input  wire rst_n,
    input  wire serial_in,
    output wire xor_out
);
    reg [83:0]  in_shift;
    reg [284:0] out_capture;
    reg         xor_reg;

    wire        req0_valid, resp0_ready, req1_valid, resp1_ready;
    wire [1:0]  req0_op, req1_op;
    wire [5:0]  req0_addr, req1_addr;
    wire [31:0] req0_wdata, req1_wdata;
    assign {req0_valid, req0_op, req0_addr, req0_wdata, resp0_ready,
            req1_valid, req1_op, req1_addr, req1_wdata, resp1_ready}
        = in_shift;

    wire        req0_ready, resp0_valid, resp0_hit;
    wire        req1_ready, resp1_valid, resp1_hit;
    wire [31:0] resp0_data, resp1_data;
    wire        msg_valid;
    wire [3:0]  msg_code;
    wire [1:0]  msg_sender;
    wire [15:0] cnt_gets, cnt_getm, cnt_upgrade, cnt_inv, cnt_inv_ack;
    wire [15:0] cnt_fwd, cnt_intervention, cnt_writeback;
    wire [15:0] cnt_exclusive_grant, cnt_silent_em, cnt_clean_evict;
    wire [15:0] cnt_hit, cnt_miss;

    wire [284:0] core_out = {
        req0_ready, resp0_valid, resp0_data, resp0_hit,
        req1_ready, resp1_valid, resp1_data, resp1_hit,
        msg_valid, msg_code, msg_sender,
        cnt_gets, cnt_getm, cnt_upgrade, cnt_inv, cnt_inv_ack,
        cnt_fwd, cnt_intervention, cnt_writeback,
        cnt_exclusive_grant, cnt_silent_em, cnt_clean_evict,
        cnt_hit, cnt_miss};

    always @(posedge clk) begin
        if (!rst_n) in_shift <= 84'd0;
        else        in_shift <= {in_shift[82:0], serial_in};
        out_capture <= core_out;
        xor_reg     <= ^out_capture;
    end
    assign xor_out = xor_reg;

    coherence_top u_core (
        .clk(clk), .rst_n(rst_n),
        .req0_valid(req0_valid), .req0_ready(req0_ready),
        .req0_op(req0_op), .req0_addr(req0_addr), .req0_wdata(req0_wdata),
        .resp0_valid(resp0_valid), .resp0_ready(resp0_ready),
        .resp0_data(resp0_data), .resp0_hit(resp0_hit),
        .req1_valid(req1_valid), .req1_ready(req1_ready),
        .req1_op(req1_op), .req1_addr(req1_addr), .req1_wdata(req1_wdata),
        .resp1_valid(resp1_valid), .resp1_ready(resp1_ready),
        .resp1_data(resp1_data), .resp1_hit(resp1_hit),
        .msg_valid(msg_valid), .msg_code(msg_code), .msg_sender(msg_sender),
        .cnt_gets(cnt_gets), .cnt_getm(cnt_getm),
        .cnt_upgrade(cnt_upgrade), .cnt_inv(cnt_inv),
        .cnt_inv_ack(cnt_inv_ack), .cnt_fwd(cnt_fwd),
        .cnt_intervention(cnt_intervention), .cnt_writeback(cnt_writeback),
        .cnt_exclusive_grant(cnt_exclusive_grant),
        .cnt_silent_em(cnt_silent_em), .cnt_clean_evict(cnt_clean_evict),
        .cnt_hit(cnt_hit), .cnt_miss(cnt_miss));
endmodule
`default_nettype wire

// Event counters, matching model/coherence_oracle.py counts.
// The directory pulses one inc_* input per event, in the cycle the
// event happens; counters saturate nowhere (16 bits is plenty here).
`default_nettype none
module coherence_counters (
    input wire clk,
    input wire rst_n,
    input wire inc_gets, inc_getm, inc_upgrade, inc_inv, inc_inv_ack,
    input wire inc_fwd, inc_intervention, inc_writeback,
    input wire inc_exclusive_grant, inc_silent_em, inc_clean_evict,
    input wire inc_hit, inc_miss,
    output reg [15:0] cnt_gets, cnt_getm, cnt_upgrade, cnt_inv, cnt_inv_ack,
    output reg [15:0] cnt_fwd, cnt_intervention, cnt_writeback,
    output reg [15:0] cnt_exclusive_grant, cnt_silent_em, cnt_clean_evict,
    output reg [15:0] cnt_hit, cnt_miss
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt_gets <= 0; cnt_getm <= 0; cnt_upgrade <= 0; cnt_inv <= 0;
            cnt_inv_ack <= 0; cnt_fwd <= 0; cnt_intervention <= 0;
            cnt_writeback <= 0; cnt_exclusive_grant <= 0; cnt_silent_em <= 0;
            cnt_clean_evict <= 0; cnt_hit <= 0; cnt_miss <= 0;
        end else begin
            if (inc_gets)            cnt_gets <= cnt_gets + 1;
            if (inc_getm)            cnt_getm <= cnt_getm + 1;
            if (inc_upgrade)         cnt_upgrade <= cnt_upgrade + 1;
            if (inc_inv)             cnt_inv <= cnt_inv + 1;
            if (inc_inv_ack)         cnt_inv_ack <= cnt_inv_ack + 1;
            if (inc_fwd)             cnt_fwd <= cnt_fwd + 1;
            if (inc_intervention)    cnt_intervention <= cnt_intervention + 1;
            if (inc_writeback)       cnt_writeback <= cnt_writeback + 1;
            if (inc_exclusive_grant) cnt_exclusive_grant <= cnt_exclusive_grant + 1;
            if (inc_silent_em)       cnt_silent_em <= cnt_silent_em + 1;
            if (inc_clean_evict)     cnt_clean_evict <= cnt_clean_evict + 1;
            if (inc_hit)             cnt_hit <= cnt_hit + 1;
            if (inc_miss)            cnt_miss <= cnt_miss + 1;
        end
    end
endmodule
`default_nettype wire

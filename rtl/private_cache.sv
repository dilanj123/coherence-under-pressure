// One private cache: 4 sets x 2 ways, write-back, one 32-bit word per line.
// Line address is 6 bits: index = addr[1:0], tag = addr[5:2].
// States: I=0, S=1, E=2, M=3. Replacement is LRU within each set.
`default_nettype none
module private_cache (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [5:0]  lookup_addr,
    output wire        hit,
    output wire [1:0]  hit_state,
    output wire [31:0] hit_data,
    output wire        victim_way,
    output wire [1:0]  victim_state,
    output wire [5:0]  victim_addr,
    output wire [31:0] victim_data,
    // Commands, one per cycle from the directory FSM.
    input  wire        cmd_valid,
    input  wire [2:0]  cmd_op,      // 0 fill, 1 update+touch, 2 invalidate, 3 touch, 4 set state
    input  wire        cmd_way,     // fill only
    input  wire [5:0]  cmd_addr,
    input  wire [1:0]  cmd_state,
    input  wire [31:0] cmd_data,
    input  wire        cmd_write_data
`ifdef FORMAL
    // Formal-only observation of all ways, index {set, way} packed
    // MSB-first (way 7 in the top bits). Not in synthesis/simulation.
    , output wire [15:0]  dbg_state,
      output wire [31:0]  dbg_tag,
      output wire [255:0] dbg_data
`endif
);
    reg [1:0]  state [0:7];         // index {set, way}
    reg [3:0]  tag   [0:7];
    reg [31:0] data  [0:7];
    reg        lru   [0:3];         // way to evict next, per set

`ifdef FORMAL
    assign dbg_state = {state[7], state[6], state[5], state[4],
                        state[3], state[2], state[1], state[0]};
    assign dbg_tag   = {tag[7], tag[6], tag[5], tag[4],
                        tag[3], tag[2], tag[1], tag[0]};
    assign dbg_data  = {data[7], data[6], data[5], data[4],
                        data[3], data[2], data[1], data[0]};
`endif

    wire [1:0] set = lookup_addr[1:0];
    wire hit0 = (state[{set, 1'b0}] != 2'd0) && (tag[{set, 1'b0}] == lookup_addr[5:2]);
    wire hit1 = (state[{set, 1'b1}] != 2'd0) && (tag[{set, 1'b1}] == lookup_addr[5:2]);
    assign hit       = hit0 | hit1;
    assign hit_state = hit1 ? state[{set, 1'b1}] : state[{set, 1'b0}];
    assign hit_data  = hit1 ? data[{set, 1'b1}]  : data[{set, 1'b0}];

    // Prefer an empty way, otherwise the LRU way.
    assign victim_way   = (state[{set, 1'b0}] == 2'd0) ? 1'b0 :
                          (state[{set, 1'b1}] == 2'd0) ? 1'b1 : lru[set];
    assign victim_state = state[{set, victim_way}];
    assign victim_addr  = {tag[{set, victim_way}], set};
    assign victim_data  = data[{set, victim_way}];

    // Command-side lookup (cmd_addr may differ from lookup_addr for evictions).
    wire [1:0] cset = cmd_addr[1:0];
    wire chit0 = (state[{cset, 1'b0}] != 2'd0) && (tag[{cset, 1'b0}] == cmd_addr[5:2]);
    wire chit1 = (state[{cset, 1'b1}] != 2'd0) && (tag[{cset, 1'b1}] == cmd_addr[5:2]);
    wire chit = chit0 | chit1;

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 8; i = i + 1) begin
                state[i] <= 2'd0; tag[i] <= 4'd0; data[i] <= 32'd0;
            end
            for (i = 0; i < 4; i = i + 1) lru[i] <= 1'b0;
        end else if (cmd_valid) begin
            case (cmd_op)
                3'd0: begin  // fill
                    state[{cset, cmd_way}] <= cmd_state;
                    tag[{cset, cmd_way}]   <= cmd_addr[5:2];
                    data[{cset, cmd_way}]  <= cmd_data;
                    lru[cset] <= ~cmd_way;
                end
                3'd1: if (chit) begin  // update state (and maybe data) of hit
                    state[{cset, chit1}] <= cmd_state;
                    if (cmd_write_data) data[{cset, chit1}] <= cmd_data;
                    lru[cset] <= ~chit1;
                end
                3'd2: if (chit) state[{cset, chit1}] <= 2'd0;  // invalidate
                3'd3: if (chit) lru[cset] <= ~chit1;           // touch
                3'd4: if (chit) state[{cset, chit1}] <= cmd_state;  // downgrade, no touch
                default: ;
            endcase
        end
    end
endmodule
`default_nettype wire

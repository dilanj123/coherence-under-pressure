// Backing memory: 64 lines of one 32-bit word.
// Resets to 0xA500_0000 | addr so tests can tell lines apart.
// Combinational read, one write port (writebacks/interventions).
`default_nettype none
module backing_sram (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [5:0]  read_addr,
    output wire [31:0] read_data,
    input  wire        write_valid,
    input  wire [5:0]  write_addr,
    input  wire [31:0] write_data
`ifdef FORMAL
    , output wire [2047:0] dbg_mem
`endif
);
    reg [31:0] mem [0:63];
    assign read_data = mem[read_addr];
`ifdef FORMAL
    genvar g;
    generate
        for (g = 0; g < 64; g = g + 1) begin : dbg
            assign dbg_mem[g*32 +: 32] = mem[g];
        end
    endgenerate
`endif
    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 64; i = i + 1)
                mem[i] <= 32'hA500_0000 | i[31:0];
        end else if (write_valid) begin
            mem[write_addr] <= write_data;
        end
    end
endmodule
`default_nettype wire

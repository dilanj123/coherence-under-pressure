// Shared encodings for the coherence system.
package coherence_pkg;
    // Line states.
    localparam logic [1:0] I = 2'd0, S = 2'd1, E = 2'd2, M = 2'd3;
    // Agent operations.
    localparam logic [1:0] LOAD = 2'd0, STORE = 2'd1, EVICT = 2'd2;
    // Commands from the directory to a private cache.
    localparam logic [2:0] CMD_FILL      = 3'd0,
                           CMD_UPDATE    = 3'd1,
                           CMD_INV       = 3'd2,
                           CMD_TOUCH     = 3'd3,
                           CMD_SET_STATE = 3'd4;
endpackage

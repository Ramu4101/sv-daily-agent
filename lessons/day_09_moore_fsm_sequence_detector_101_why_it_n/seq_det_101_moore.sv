// Overlapping Moore FSM Sequence Detector for pattern "101"
// Note: A true Moore detector for "101" needs 4 states (IDLE + 3 match
// states: S_1, S_10, S_101) because outputs depend only on current state.
// (A 3-state "101" detector is a Mealy machine where output depends on din.)
module seq_det_101_moore (
    input  logic clk,
    input  logic rst_n,     // Active-low asynchronous reset
    input  logic din,       // Serial input bit
    output logic detected   // High for 1 cycle when "101" is observed
);

    // 4 states encoded in 2 bits
    typedef enum logic [1:0] {
        S_IDLE = 2'b00,     // No matching prefix
        S_1    = 2'b01,     // Seen "1"
        S_10   = 2'b10,     // Seen "10"
        S_101  = 2'b11      // Seen "101" (output asserted)
    } state_t;

    state_t state, next_state;

    // 1. State register (sequential)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    // 2. Next-state logic (combinational, overlapping)
    always_comb begin
        next_state = S_IDLE;
        case (state)
            S_IDLE:  next_state = din ? S_1   : S_IDLE;
            S_1:     next_state = din ? S_1   : S_10;
            S_10:    next_state = din ? S_101 : S_IDLE;
            // Overlap: trailing "1" of "101" can begin the next "101"
            S_101:   next_state = din ? S_1   : S_10;
            default: next_state = S_IDLE;
        endcase
    end

    // 3. Moore output logic (depends strictly on current state)
    assign detected = (state == S_101);

endmodule

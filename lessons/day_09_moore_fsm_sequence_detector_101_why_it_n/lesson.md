# Day 9: Moore FSM Sequence Detector (101) - Why It Needs 4 States, Not 3

**Level:** Intermediate

## Yesterday's Interview Question — Answer

If load has higher priority than en inside param_counter, asserting load simultaneously on both stages works logically without being corrupted by lower_tc. However, two issues can still arise: (1) if en has higher priority than load, or if lower_tc is ungated (count == MAX without && en), an active lower_tc can cause the upper stage to increment instead of holding or loading; (2) chaining combinational lower_tc directly into upper_en creates a ripple combinational path (and temporary glitches while lower bits skew after clock edges or load), while registering tc outright introduces a 1-cycle rollover delay. For a clean single-cycle rollover and load, give load priority over en, define tc = (count == MAX) && en (or gate at top level with upper_en = lower_tc & lower_en & ~load), and for wider multi-stage counters use carry lookahead (ANDing all lower terminal counts in parallel) or pre-decode tc one cycle early when scaling to high clock frequencies.

## Concept Summary

In a Moore FSM, outputs depend strictly on the current state rather than directly on inputs. This makes Moore outputs synchronous, glitch-free with respect to mid-cycle input changes, and easier to reason about for timing closure - at the cost of extra states and one cycle of detection latency.

A classic interview trap is calling a Moore "101" sequence detector a 3-state FSM. By state minimization, a true Moore "101" detector actually requires 4 states: S_IDLE (no prefix matched) plus the 3 pattern-progress states S_1 (seen "1"), S_10 (seen "10"), and S_101 (seen "101", output = 1). Because S_101 is the only state with detected = 1, it cannot be merged with S_IDLE, S_1, or S_10; only a Mealy "101" detector fits in 3 states (since it asserts output combinationally when state == S_10 and din == 1).

For overlapping detection, seeing "101" leaves a trailing "1" that can begin the next "101". From S_101, a 0 transitions back to S_10 (forming "10") and a 1 transitions to S_1 (forming "1"). This lets the input stream "10101" trigger two detections.

## Design / Example (`seq_det_101_moore.sv`)

```systemverilog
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
```

## Testbench (`tb_seq_det_101_moore.sv`)

```systemverilog
`timescale 1ns/1ps
module tb_seq_det_101_moore;
    logic clk, rst_n, din, detected;
    logic [2:0] hist;
    int errors = 0, checks = 0;

    // 14-bit stream covering overlaps & false prefixes: 10101100110101
    localparam int N_BITS = 14;
    localparam logic [N_BITS-1:0] STIM = 14'b10_1011_0011_0101;

    seq_det_101_moore dut (
        .clk(clk), .rst_n(rst_n), .din(din), .detected(detected)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task apply_reset();
        rst_n = 1'b0; din = 1'b0; hist = 3'b000;
        repeat (2) @(posedge clk);
        #1; checks++;
        if (detected !== 1'b0) begin
            $error("FAIL: detected=%0b during reset", detected);
            errors++;
        end
        rst_n = 1'b1;
    endtask

    task step_and_check(input logic bit_in);
        logic exp;
        din = bit_in;
        hist = {hist[1:0], bit_in};
        exp = (hist == 3'b101);
        @(posedge clk);
        #1; checks++;
        if (detected !== exp) begin
            $error("FAIL hist=%03b (din=%0b): exp=%0b, got=%0b",
                   hist, bit_in, exp, detected);
            errors++;
        end
    endtask

    initial begin
        $dumpfile("tb_seq_det_101_moore.vcd");
        $dumpvars(0, tb_seq_det_101_moore);
        apply_reset();

        // Test 1: Directed overlapping sequence (MSB first)
        for (int i = N_BITS - 1; i >= 0; i--) begin
            step_and_check(STIM[i]);
            // Test 2: Confirm Moore output ignores mid-cycle din toggles
            if (detected === 1'b1) begin
                din = 1'b0; #1; checks++;
                if (detected !== 1'b1) begin
                    $error("FAIL: Moore violation when din=0"); errors++;
                end
                din = 1'b1; #1; checks++;
                if (detected !== 1'b1) begin
                    $error("FAIL: Moore violation when din=1"); errors++;
                end
            end
        end

        // Test 3: Mid-sequence reset must clear partial "10" prefix
        step_and_check(1'b1);
        step_and_check(1'b0);
        apply_reset();
        step_and_check(1'b1); // Must NOT detect "101"

        if (errors == 0)
            $display("PASS: All %0d checks passed!", checks);
        else
            $display("FAIL: %0d error(s) out of %0d checks.", errors, checks);
        $finish;
    end
endmodule
```

## Key Takeaways

- A Moore "101" sequence detector requires 4 states (IDLE, S_1, S_10, S_101), not 3 - only a Mealy detector can implement "101" in 3 states because its output depends on both state and din.
- Always keep Moore output assignments strictly a function of current state (e.g., assign detected = (state == S_101);); mixing in din turns the design into a Mealy FSM and exposes outputs to input glitches.
- Check overlapping vs. non-overlapping requirements carefully: from S_101, overlapping transitions go to S_10 (on 0) and S_1 (on 1), whereas non-overlapping would go to S_IDLE (on 0) and S_1 (on 1) or S_IDLE on both depending on spec.
- Include both a default assignment before case(state) and a default: branch inside always_comb to prevent inferred latches and recover safely from illegal binary states.
- In verification, actively toggle din mid-cycle while detected is asserted to prove the Moore property, and test mid-sequence resets to confirm partial prefixes are cleared.

## Today's Interview Question

Compare a 4-state Moore and a 3-state Mealy overlapping "101" sequence detector in terms of output latency, glitch susceptibility, and register count. How would the next-state transitions out of S_101 change if the specification switched to non-overlapping detection (after "101", restart completely from the next bit)?

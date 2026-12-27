# Day 9: Moore FSM Sequence Detector for 101 (4-State vs. 3-State Mealy)

**Level:** Beginner

## Concept Summary

A sequence detector inspects a serial bitstream one bit per clock cycle and asserts detected when the pattern 101 appears. Because a Moore machine's output depends solely on its current state (never directly on the live input din), an overlapping Moore detector for a 3-bit pattern actually requires 4 states: S_IDLE (no match), S_1 (seen 1), S_10 (seen 10), and S_101 (seen 101, output high). A 3-state 101 detector is instead a Mealy machine where detected asserts combinationaly when in S_10 and din == 1.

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
    // Using if/else instead of ternary avoids enum-to-vector type-cast
    // errors in Icarus Verilog (iverilog -g2012).
    always_comb begin
        next_state = S_IDLE;
        case (state)
            S_IDLE: begin
                if (din) next_state = S_1;
                else     next_state = S_IDLE;
            end
            S_1: begin
                if (din) next_state = S_1;
                else     next_state = S_10;
            end
            S_10: begin
                if (din) next_state = S_101;
                else     next_state = S_IDLE;
            end
            S_101: begin
                // Overlap: trailing "1" of "101" can begin the next "101"
                if (din) next_state = S_1;
                else     next_state = S_10;
            end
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

- In SystemVerilog, assigning a ternary expression (cond ? ENUM_A : ENUM_B) directly to an enum variable triggers an explicit cast error in Icarus Verilog (iverilog -g2012) because it evaluates the ternary result as the underlying vector type; use if/else inside the case branches to keep assignments strongly typed and portable.
- A true overlapping Moore detector for an N-bit pattern requires N+1 states (here 4 states for "101"), whereas an equivalent Mealy detector needs only N states (3 states).
- For overlapping "101" detection, the trailing "1" in state S_101 is already the start of the next possible match, so din=1 transitions to S_1 and din=0 transitions to S_10 rather than returning to S_IDLE.
- Always assign a default next_state at the top of always_comb and include a default case branch to prevent unintended latches and handle illegal encodings cleanly.
- To verify true Moore behavior in a testbench, toggle din mid-cycle while detected is high and confirm the output remains completely unchanged until the next clock edge.

## Today's Interview Question

Why does an overlapping Moore sequence detector for the 3-bit pattern "101" require 4 states while a Mealy detector needs only 3, and what are the timing and glitch trade-offs between the two?

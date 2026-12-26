# Day 4: Day 4: Blocking (=) vs Non-Blocking (<=) Assignments and Pitfalls

**Level:** Beginner

## Yesterday's Interview Question — Answer

Non-blocking assignments (<=) are required inside always_ff because all RHS expressions are sampled before any LHS updates commit in the NBA region. This faithfully models parallel edge-triggered flip-flops, prevents shoot-through bugs inside sequential chains, and eliminates race conditions between clocked blocks (unlike =, which updates immediately in the Active region and depends on statement and block execution order). For resets, synchronous reset filters out reset glitches at the clock edge and keeps timing closure purely setup/hold based, though it requires a running clock and can add a mux in front of the D input. Asynchronous reset clears flip-flops immediately even without a clock (useful for power-on and gated-clock domains) and uses a dedicated reset pin, but it is sensitive to glitches on the reset line and requires a reset synchronizer (async assert, sync deassert) so reset release satisfies recovery time (minimum time reset must be deasserted before the active clock edge, like setup) and removal time (minimum time reset must remain asserted after the active clock edge, like hold) to avoid metastability.

## Concept Summary

In SystemVerilog, assignment semantics are governed by the stratified event queue. A blocking assignment (=) evaluates the right-hand side (RHS) and updates the left-hand side (LHS) immediately within the Active region, blocking subsequent statements in the same procedural block until the update finishes. This sequential behavior matches combinational logic, making (=) the right choice inside always_comb blocks. By contrast, a non-blocking assignment (<=) evaluates all RHS expressions in the Active region but defers updating the LHS until the Non-Blocking Assignment (NBA) region, after all active evaluations for that time step complete. This parallel snapshot-and-update model matches edge-triggered flip-flops, making (<=) essential inside always_ff blocks. The most common beginner pitfall is using blocking assignments inside always_ff: in a multi-stage shift register, the new value shoots straight through every stage on a single clock edge, collapsing multiple flip-flops into one. Equally dangerous, using (=) across two separate always_ff blocks causes simulator-dependent race conditions because either block may execute first in the Active region. Conversely, using (<=) inside always_comb can delay dependent updates within the same block, waste delta cycles, and confuse readers or lint tools. Mixing (=) and (<=) in the same block or assigning the same variable from multiple blocks should also be avoided.

## Design / Example (`shift_reg_compare.sv`)

```systemverilog
/* Compares correct non-blocking (<=) vs buggy blocking (=) 2-stage shift register */ module shift_reg_compare ( input logic clk, input logic rst_n, input logic din, output logic q_nb, output logic q_blk, output logic q_diff ); logic nb_s1, nb_s2; logic blk_s1, blk_s2; /* CORRECT: non-blocking assignments update in NBA region, preserving 2 flip-flops */ always_ff @(posedge clk or negedge rst_n) begin if (!rst_n) begin nb_s1 <= 1'b0; nb_s2 <= 1'b0; end else begin nb_s1 <= din; nb_s2 <= nb_s1; end end /* PITFALL: blocking assignments execute sequentially, collapsing 2 stages into 1 */ always_ff @(posedge clk or negedge rst_n) begin if (!rst_n) begin blk_s1 = 1'b0; blk_s2 = 1'b0; end else begin blk_s1 = din; blk_s2 = blk_s1; end end /* CORRECT: blocking assignments inside always_comb for combinational logic */ always_comb begin q_nb = nb_s2; q_blk = blk_s2; q_diff = nb_s2 ^ blk_s2; end endmodule
```

## Testbench (`tb_shift_reg_compare.sv`)

```systemverilog
/* Self-checking testbench comparing non-blocking vs blocking shift register outputs */ module tb_shift_reg_compare; logic clk; logic rst_n; logic din; logic q_nb; logic q_blk; logic q_diff; int errors; shift_reg_compare dut ( .clk(clk), .rst_n(rst_n), .din(din), .q_nb(q_nb), .q_blk(q_blk), .q_diff(q_diff) ); /* Free-running clock with 10-unit period */ initial clk = 1'b0; always #5 clk = ~clk; /* Helper task: drive input on negedge, verify outputs after posedge */ task drive_and_check( input logic d, input logic exp_nb, input logic exp_blk, input logic exp_diff ); begin @(negedge clk); din = d; @(posedge clk); #1; if (q_nb !== exp_nb || q_blk !== exp_blk || q_diff !== exp_diff) begin $error("FAIL t=%0t din=%b got(nb=%b blk=%b diff=%b) exp(nb=%b blk=%b diff=%b)", $time, d, q_nb, q_blk, q_diff, exp_nb, exp_blk, exp_diff); errors = errors + 1; end else begin $display("PASS t=%0t din=%b q_nb=%b q_blk=%b q_diff=%b", $time, d, q_nb, q_blk, q_diff); end end endtask initial begin errors = 0; rst_n = 1'b0; din = 1'b0; @(posedge clk); #1; if (q_nb !== 1'b0 || q_blk !== 1'b0 || q_diff !== 1'b0) begin $error("FAIL reset check at t=%0t", $time); errors = errors + 1; end else begin $display("PASS reset check at t=%0t", $time); end rst_n = 1'b1; /* Stream input bits and verify 2-cycle (q_nb) vs 1-cycle (q_blk) behavior */ drive_and_check(1'b1, 1'b0, 1'b1, 1'b1); drive_and_check(1'b0, 1'b1, 1'b0, 1'b1); drive_and_check(1'b0, 1'b0, 1'b0, 1'b0); drive_and_check(1'b1, 1'b0, 1'b1, 1'b1); drive_and_check(1'b1, 1'b1, 1'b1, 1'b0); drive_and_check(1'b0, 1'b1, 1'b0, 1'b1); /* Verify mid-cycle asynchronous reset clears both registers immediately */ rst_n = 1'b0; #1; if (q_nb !== 1'b0 || q_blk !== 1'b0 || q_diff !== 1'b0) begin $error("FAIL async reset at t=%0t", $time); errors = errors + 1; end else begin $display("PASS async reset at t=%0t", $time); end rst_n = 1'b1; drive_and_check(1'b0, 1'b0, 1'b0, 1'b0); if (errors == 0) begin $display("ALL TESTS PASSED"); end else begin $error("TESTBENCH FAILED with %0d error(s)", errors); end $finish; end endmodule
```

## Key Takeaways

- Always use non-blocking (<=) for sequential logic in always_ff and blocking (=) for combinational logic in always_comb (Cummings' golden coding rules).
- Using (=) in a sequential shift register updates stages immediately in statement order, causing shoot-through that collapses multiple flip-flops into one.
- Using (=) to pass values between two separate always_ff blocks creates simulation race conditions whose result depends on arbitrary simulator block ordering.
- Never mix (=) and (<=) in the same always block, and never assign the same signal from more than one always block.
- Remember the event queue: Active region evaluates all RHS expressions and executes (=); NBA region commits all scheduled (<=) updates together.

## Today's Interview Question

Suppose two flip-flops a and b are intended to swap values on every posedge clk using two separate always_ff blocks: block 1 executes a = b; and block 2 executes b = a;. What happens in simulation and why? How do non-blocking assignments (<=) fix it in terms of the SystemVerilog event scheduling regions, and what about a single always_ff block with temp = a; a = b; b = temp;?

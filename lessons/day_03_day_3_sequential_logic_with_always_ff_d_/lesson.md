# Day 3: Day 3: Sequential Logic with always_ff (D Flip-Flop with Async Reset)

**Level:** Beginner

## Yesterday's Interview Question — Answer

An unintended latch is inferred inside always_comb when an assigned variable is not given a value on every possible execution path (such as a missing else branch or missing default case), forcing hardware to hold its prior value. Guarantee it never happens by assigning default values to every output at the top of the always_comb block, completing all else/default branches, and reviewing lint/synthesis warnings for latches. In synthesis, an if / else if chain encodes priority and typically builds a cascaded priority-encoder structure with deeper logic and uneven path delays, whereas a case statement with mutually exclusive items typically synthesizes into a flatter, balanced parallel multiplexer with shorter critical paths.

## Concept Summary

Sequential logic stores state across clock cycles, and the D flip-flop is its fundamental building block. In SystemVerilog, you model flip-flops with always_ff rather than generic always so simulators and synthesis tools explicitly verify that the block describes edge-triggered storage. Inside always_ff, always use non-blocking assignments (<=) because all right-hand sides are sampled before any left-hand side updates, preventing simulation race conditions between chained registers. An active-low asynchronous reset (rst_n) is added to the sensitivity list as @(posedge clk or negedge rst_n) so it immediately clears the output to zero regardless of the clock state. Placing if (!rst_n) first guarantees reset has the highest priority, while an optional synchronous enable (else if (en)) updates q only on posedge clk when enabled. Unlike always_comb, leaving out the final else branch inside always_ff does not infer an unintended latch—it intentionally tells synthesis to hold the flip-flop's previous value.

## Design / Example (`dff_async_rst.sv`)

```systemverilog
/* Parameterized D Flip-Flop with active-low async reset and sync enable */ module dff_async_rst #(parameter WIDTH = 8) (input logic clk, input logic rst_n, input logic en, input logic [WIDTH-1:0] d, output logic [WIDTH-1:0] q); /* Sequential block: triggered on rising clock edge or falling reset edge */ always_ff @(posedge clk or negedge rst_n) begin if (!rst_n) begin /* Asynchronous reset takes highest priority; clears all bits to 0 */ q <= {WIDTH{1'b0}}; end else if (en) begin /* Capture input d on posedge clk only when enabled; otherwise hold q */ q <= d; end end endmodule
```

## Testbench (`tb_dff_async_rst.sv`)

```systemverilog
/* Self-checking testbench for dff_async_rst */ module tb_dff_async_rst; localparam WIDTH = 8; logic clk; logic rst_n; logic en; logic [WIDTH-1:0] d; logic [WIDTH-1:0] q; int tests; int errors; /* Instantiate the Device Under Test (DUT) */ dff_async_rst #(.WIDTH(WIDTH)) dut (.clk(clk), .rst_n(rst_n), .en(en), .d(d), .q(q)); /* Generate a 10-time-unit clock (period = 10, 50% duty cycle) */ always #5 clk = ~clk; initial begin clk = 1'b0; rst_n = 1'b1; en = 1'b0; d = 8'hAA; tests = 0; errors = 0; /* Test 1: Assert async reset before the first rising clock edge */ #1; rst_n = 1'b0; #1; tests = tests + 1; if (q !== 8'h00) begin errors = errors + 1; $error("Test 1 FAIL: async reset got %h expected 00", q); end /* Test 2: Release reset on negedge clk and load 0xA5 with en=1 */ @(negedge clk); rst_n = 1'b1; en = 1'b1; d = 8'hA5; @(posedge clk); #1; tests = tests + 1; if (q !== 8'hA5) begin errors = errors + 1; $error("Test 2 FAIL: load got %h expected a5", q); end /* Test 3: Hold previous value when en=0 despite d changing */ @(negedge clk); en = 1'b0; d = 8'h3C; @(posedge clk); #1; tests = tests + 1; if (q !== 8'hA5) begin errors = errors + 1; $error("Test 3 FAIL: hold got %h expected a5", q); end /* Test 4: Re-enable and capture new value 0xFF */ @(negedge clk); en = 1'b1; d = 8'hFF; @(posedge clk); #1; tests = tests + 1; if (q !== 8'hFF) begin errors = errors + 1; $error("Test 4 FAIL: reload got %h expected ff", q); end /* Test 5: Assert async reset mid-cycle while en=1 and d=0xFF */ rst_n = 1'b0; #1; tests = tests + 1; if (q !== 8'h00) begin errors = errors + 1; $error("Test 5 FAIL: mid-cycle reset got %h expected 00", q); end /* Test 6: Confirm reset overrides enable across the next posedge clk */ @(posedge clk); #1; tests = tests + 1; if (q !== 8'h00) begin errors = errors + 1; $error("Test 6 FAIL: reset priority got %h expected 00", q); end /* Test 7: Release reset and verify normal capture of 0x5A */ @(negedge clk); rst_n = 1'b1; en = 1'b1; d = 8'h5A; @(posedge clk); #1; tests = tests + 1; if (q !== 8'h5A) begin errors = errors + 1; $error("Test 7 FAIL: recovery got %h expected 5a", q); end /* Print final pass/fail summary and exit cleanly */ if (errors == 0) begin $display("PASS: All %0d tests passed for dff_async_rst.", tests); end else begin $display("FAIL: %0d of %0d tests failed for dff_async_rst.", errors, tests); end $finish; end endmodule
```

## Key Takeaways

- Always use non-blocking assignments (<=) inside always_ff to prevent simulation race conditions and accurately model edge-triggered flip-flops.
- Include only the clock edge and any asynchronous reset edge in the always_ff sensitivity list; never add data (d) or enable (en) signals.
- Omitting an else branch inside always_ff does not infer a latch—it cleanly instructs the flip-flop to hold its current value when en is low.
- Drive testbench stimulus on negedge clk and check outputs shortly after posedge clk using case inequality (!==) so unexpected X or Z values fail loudly.
- Use always_ff instead of plain always so tools flag illegal constructs such as driving the same flip-flop output from multiple procedural blocks.

## Today's Interview Question

Why must you use non-blocking assignments (<=) instead of blocking assignments (=) inside always_ff blocks, and what are the trade-offs between synchronous reset and asynchronous reset (including reset deassertion recovery and removal timing) in synthesized flip-flops?

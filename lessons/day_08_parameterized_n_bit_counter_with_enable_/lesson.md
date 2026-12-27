# Day 8: Parameterized N-Bit Counter with Enable and Load

**Level:** Intermediate

## Yesterday's Interview Question — Answer

Fields in a packed struct are placed MSB-first in declaration order across [15:0]: version is [15:12] (4 bits), msg_type is [11:8] (4 bits), and addr is [7:0] (8 bits). Per IEEE 1800, because at least one member (msg_type) is 4-state (logic), the entire packed struct hdr_t is treated as a 4-state 16-bit vector; however, mixing 2-state and 4-state members is discouraged in RTL/TB because assigning or reading individual 2-state fields (version, addr) can coerce X/Z values to 0 while whole-struct operations preserve X. Choose an unpacked struct when you do not need contiguous bit-vector operations (slicing, casting, or bus packing), when members include non-packable types (strings, reals, unpacked/dynamic arrays, queues, or class handles), or when modeling heterogeneous transaction records in a testbench.

## Concept Summary

A parameterized counter lets one verified RTL module serve any bit width and reset value without copy-pasting code. By declaring parameter int WIDTH = 8 and parameter [WIDTH-1:0] RST_VAL = {WIDTH{1'b0}}, callers can customize both size and startup state at instantiation time using named parameter overrides such as #(.WIDTH(4), .RST_VAL(4'd3)). Defining typed or sized localparams (ONE and MAX_VAL) prevents width-mismatch lint warnings across all widths including WIDTH = 1. A well-structured counter also defines explicit synchronous control priority inside always_ff @(posedge clk): rst_n overrides load, load overrides en, and when all are inactive the register holds its value. Qualifying the terminal count output with enable (tc = (count == MAX_VAL) && en) generates a clean rollover pulse that can drive the enable input of a higher-order counter stage without creating spurious pulses while paused.

## Design / Example (`param_counter.sv`)

```systemverilog
/* Parameterized N-bit synchronous up-counter with enable and parallel load */ module param_counter #(parameter int WIDTH = 8, parameter [WIDTH-1:0] RST_VAL = {WIDTH{1'b0}}) (input logic clk, input logic rst_n /* Active-low synchronous reset */, input logic load /* Synchronous load, priority over en */, input logic en /* Count enable */, input logic [WIDTH-1:0] load_val /* Parallel load data */, output logic [WIDTH-1:0] count /* Current counter value */, output logic tc /* Enable-qualified terminal count */); /* Sized localparams avoid width-mismatch warnings for any WIDTH >= 1 */ localparam [WIDTH-1:0] ONE = 1; localparam [WIDTH-1:0] MAX_VAL = {WIDTH{1'b1}}; /* Priority: rst_n > load > en > hold */ always_ff @(posedge clk) begin if (!rst_n) begin count <= RST_VAL; end else if (load) begin count <= load_val; end else if (en) begin count <= count + ONE; end end /* Combinational rollover pulse suitable for cascading multi-stage counters */ assign tc = (count == MAX_VAL) && en; endmodule
```

## Testbench (`tb_param_counter.sv`)

```systemverilog
/* Self-checking testbench for param_counter (WIDTH=4, RST_VAL=3) */ module tb_param_counter; localparam int W = 4; localparam [W-1:0] INIT = 4'd3; localparam [W-1:0] ONE = 1; localparam [W-1:0] MAX_VAL = {W{1'b1}}; logic clk; logic rst_n; logic load; logic en; logic [W-1:0] load_val; logic [W-1:0] count; logic tc; logic [W-1:0] exp_count; logic exp_tc; int pass_cnt; int err_cnt; int step_num; /* Instantiate DUT with non-default width and non-zero reset value */ param_counter #(.WIDTH(W), .RST_VAL(INIT)) u_dut (.clk(clk), .rst_n(rst_n), .load(load), .en(en), .load_val(load_val), .count(count), .tc(tc)); /* 10 time-unit clock period */ initial clk = 1'b0; always #5 clk = ~clk; /* Drive on negedge, update golden model, check 1 unit after posedge */ task automatic step_and_check(input logic i_rst_n, input logic i_load, input logic i_en, input logic [W-1:0] i_load_val); begin @(negedge clk); rst_n = i_rst_n; load = i_load; en = i_en; load_val = i_load_val; /* Mirror RTL priority: reset > load > enable > hold */ if (!i_rst_n) exp_count = INIT; else if (i_load) exp_count = i_load_val; else if (i_en) exp_count = exp_count + ONE; exp_tc = (exp_count == MAX_VAL) && i_en; @(posedge clk); #1; step_num = step_num + 1; if (count !== exp_count || tc !== exp_tc) begin $error("FAIL step %0d (t=%0t): count=%0d exp=%0d | tc=%0b exp_tc=%0b", step_num, $time, count, exp_count, tc, exp_tc); err_cnt = err_cnt + 1; end else begin pass_cnt = pass_cnt + 1; end end endtask initial begin rst_n = 1'b0; load = 1'b0; en = 1'b0; load_val = {W{1'b0}}; exp_count = INIT; exp_tc = 1'b0; pass_cnt = 0; err_cnt = 0; step_num = 0; /* Reset and reset priority over load and enable */ step_and_check(1'b0, 1'b0, 1'b0, 4'd0); step_and_check(1'b0, 1'b1, 1'b1, 4'd9); /* Hold when disabled */ step_and_check(1'b1, 1'b0, 1'b0, 4'd0); /* Normal counting up */ step_and_check(1'b1, 1'b0, 1'b1, 4'd0); step_and_check(1'b1, 1'b0, 1'b1, 4'd0); /* Load overrides enable */ step_and_check(1'b1, 1'b1, 1'b1, 4'd14); /* Reach MAX_VAL (tc=1), pause (tc=0), wrap to 0 (tc=0) */ step_and_check(1'b1, 1'b0, 1'b1, 4'd0); step_and_check(1'b1, 1'b0, 1'b0, 4'd0); step_and_check(1'b1, 1'b0, 1'b1, 4'd0); /* Load MAX_VAL with en=0 so tc must stay 0 */ step_and_check(1'b1, 1'b1, 1'b0, 4'd15); /* Count through wraparound and return to reset */ step_and_check(1'b1, 1'b0, 1'b1, 4'd0); step_and_check(1'b1, 1'b0, 1'b1, 4'd0); step_and_check(1'b0, 1'b0, 1'b0, 4'd0); $display("TEST SUMMARY: %0d passed, %0d failed", pass_cnt, err_cnt); if (err_cnt == 0) $display("RESULT: ALL TESTS PASSED"); else $error("RESULT: TESTBENCH FAILED"); $finish; end endmodule
```

## Key Takeaways

- Always test non-default parameter values (e.g., WIDTH=4 and a non-zero RST_VAL) so hardcoded widths or constants fail fast in simulation.
- Use explicit control priority (rst_n > load > en > hold) with if / else if inside always_ff, and verify colliding controls such as load=1 with en=1.
- Avoid count + 1 width-mismatch lint warnings and WIDTH=1 zero-replication bugs by declaring localparam [WIDTH-1:0] ONE = 1; and using {WIDTH{1'b0}} for RST_VAL.
- Qualify tc with en (assign tc = (count == MAX_VAL) && en;) when cascading counters so downstream stages do not advance while paused; be mindful that tc is combinational and reflects current en.
- Use 4-state inequality (!==) in self-checking testbenches so unintended X or Z values are immediately caught as failures.

## Today's Interview Question

Suppose you cascade two param_counter instances to build a 16-bit counter by connecting lower_tc to upper_en. Explain whether any timing/glitch or logic issue occurs when load is asserted simultaneously on both stages, and how you would modify tc or the top-level connection for a clean single-cycle rollover and load.

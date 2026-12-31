# Day 20: Clocking Blocks and Race Condition Prevention

**Level:** Advanced

## Yesterday's Interview Question — Answer

In a for loop with fork...join_none, child threads do not begin executing until the parent thread blocks or exits, so by the time they run the loop has usually finished and i equals 4. Every thread shares the same loop variable i and therefore sees 4 instead of 0, 1, 2, 3; declaring an automatic copy inside the loop body (e.g., automatic int id = i;) gives each iteration its own private value. Calling disable fork directly after a fork...join_any kills all active descendant threads of the enclosing process—including unrelated background fork...join_none threads launched earlier in the same task. To scope the kill safely, wrap the fork...join_any and its disable fork inside an extra outer fork...join block (creating an isolated child process scope), or track and terminate specific threads with process handles via process::self() and p.kill().

## Concept Summary

In traditional testbenches, both RTL always_ff blocks and testbench procedural code often drive and sample signals on the same posedge clk inside the Active event region. Because SystemVerilog does not mandate execution order across separate processes in the same region, a testbench can sample a post-edge value instead of a pre-edge value (sampling race), or a DUT can latch either the old or newly driven stimulus (driving race). A clocking block (declared inside a verification interface) eliminates these races by establishing explicit sampling and driving skews relative to a clock event. With default input #1step, inputs are sampled in the Preponed region—capturing the stable value just before the clock edge before any Active or NBA updates execute. Clocking outputs default to #0 skew (driven in the Re-NBA region after Active/NBA updates), while a positive skew such as output #1 pushes the drive explicitly after the active edge so RTL hold timing and waveforms stay unambiguous. Testbench code waits on @(cb) instead of @(posedge clk) and updates outputs only via synchronous non-blocking drives (cb.sig <= val;). Pairing a clocking block with a modport cleanly exposes the verification view to drivers and monitors (often through a virtual interface handle in class-based/UVM environments), while keeping the RTL module purely synthesizable and completely free of clocking blocks.

## Design / Example (`sync_pipeline_reg.sv`)

```systemverilog
module sync_pipeline_reg #(parameter int WIDTH = 8) (input logic clk, input logic rst_n, input logic valid_in, input logic [WIDTH-1:0] data_in, output logic valid_out, output logic [WIDTH-1:0] data_out); /* Pure synthesizable RTL: clocking blocks belong only in verification interfaces */ always_ff @(posedge clk or negedge rst_n) begin if (!rst_n) begin valid_out <= 1'b0; data_out <= '0; end else begin valid_out <= valid_in; data_out <= valid_in ? (data_in + WIDTH'(1)) : '0; end end endmodule
```

## Testbench (`tb_sync_pipeline_reg.sv`)

```systemverilog
`timescale 1ns/1ps /* Verification interface with clocking block to eliminate TB-DUT races */ interface pipe_if (input logic clk); logic rst_n; logic valid_in; logic [7:0] data_in; logic valid_out; logic [7:0] data_out; /* default input #1step samples Preponed region; output #1 drives 1ns post-edge */ clocking cb @(posedge clk); default input #1step output #1; output valid_in; output data_in; input valid_out; input data_out; endclocking modport tb (clocking cb, output rst_n); endinterface module tb_sync_pipeline_reg; logic clk = 1'b0; always #5 clk = ~clk; pipe_if u_if (.clk(clk)); virtual pipe_if.tb vif; sync_pipeline_reg #(.WIDTH(8)) u_dut (.clk(u_if.clk), .rst_n(u_if.rst_n), .valid_in(u_if.valid_in), .data_in(u_if.data_in), .valid_out(u_if.valid_out), .data_out(u_if.data_out)); logic [7:0] exp_q[$]; logic [7:0] vecs[4]; int pass_cnt = 0; int err_cnt = 0; initial begin logic [7:0] exp_data; vecs = '{8'h0A, 8'h1F, 8'h7F, 8'hFF}; vif = u_if.tb; vif.rst_n = 1'b0; /* Initialize stimulus through cb only to avoid multi-driver conflicts */ @(vif.cb); vif.cb.valid_in <= 1'b0; vif.cb.data_in <= 8'd0; @(vif.cb); vif.rst_n <= 1'b1; /* Monitor runs after vif is assigned so it never dereferences a null handle */ fork forever begin @(vif.cb); if (vif.rst_n && vif.cb.valid_out) begin if (exp_q.size() == 0) begin $error("Unexpected valid_out at t=%0t: data_out=0x%02h", $time, vif.cb.data_out); err_cnt++; end else begin exp_data = exp_q.pop_front(); if (vif.cb.data_out !== exp_data) begin $error("Mismatch at t=%0t: got 0x%02h, exp 0x%02h", $time, vif.cb.data_out, exp_data); err_cnt++; end else begin pass_cnt++; $display("[PASS] t=%0t: data_out=0x%02h", $time, vif.cb.data_out); end end end end join_none /* Drive transactions using synchronous clocking drives (<= only) */ for (int i = 0; i < 4; i++) begin @(vif.cb); vif.cb.valid_in <= 1'b1; vif.cb.data_in <= vecs[i]; exp_q.push_back(vecs[i] + 8'd1); end @(vif.cb); vif.cb.valid_in <= 1'b0; vif.cb.data_in <= 8'd0; /* Drain pipeline and check scoreboard queue */ repeat (2) @(vif.cb); if (exp_q.size() != 0) begin $error("Missing outputs: %0d item(s) left in queue", exp_q.size()); err_cnt++; end if (err_cnt == 0 && pass_cnt == 4) begin $display("TEST PASSED: %0d/4 transactions verified via clocking block.", pass_cnt); end else begin $error("TEST FAILED: pass_cnt=%0d, err_cnt=%0d", pass_cnt, err_cnt); end $finish; end endmodule
```

## Key Takeaways

- Clocking blocks are strictly verification constructs—declare them inside interfaces (not synthesizable RTL) and always drive clocking outputs with non-blocking synchronous drives (cb.sig <= val;).
- The default input #1step skew samples signals in the Preponed region right before the clock edge, guaranteeing race-free visibility of the DUT's previous-cycle outputs without capturing same-edge updates.
- Do not mix direct procedural assignments (intf.sig = val) and clocking block drives (intf.cb.sig <= val) on the same variable, as this causes multi-driver errors or subtle race bugs across commercial simulators.
- Never read a clocking block output or write a clocking block input; declare signals as inout only if bidirectional access through the clocking block is genuinely required.
- When writing monitor or driver logic that waits on @(vif.cb), never start it before assigning the virtual interface handle (vif = u_if.tb;), or you will trigger a null virtual interface dereference at time 0.

## Today's Interview Question

In a SystemVerilog clocking block with default input #1step output #0, which IEEE 1800 event scheduling regions are used for sampling inputs and driving outputs, why is it illegal to drive a clocking block output using a blocking assignment (=), and how does input #1step differ from input #0?

# Day 11: SystemVerilog Interfaces and Modports (Valid/Ready Pipeline)

**Level:** Intermediate

## Concept Summary

A SystemVerilog interface bundles related signals (such as valid, ready, and data in a handshake protocol) into a single named construct, replacing repetitive port lists across modules with one connection. Inside an interface, modports declare directional views for each role (for example, modport src drives valid and data while reading ready, and modport dst does the reverse), allowing compilers and lint tools to catch reversed connections at compile time.

In a real design flow using VCS, Questa, Xcelium, or Verilator, modules connect with dotted modport ports like valid_ready_if.src bus and valid_ready_if.dst bus. However, Icarus Verilog (iverilog -g2012) does not support dotted modport syntax in module port declarations (reporting syntax errors on valid_ready_if.src and valid_ready_if.dst) and has incomplete interface-port elaboration.

To keep today's lesson both interview-ready and 100% simulatable under iverilog -g2012, the RTL shows the canonical IEEE 1800 interface/modport definition in a reference comment block and implements the exact same valid/ready pipeline contract using flat, role-grouped logic ports (bus_valid, bus_data, bus_ready) with identical timing and backpressure behavior.

## Design / Example (`valid_ready_pipe.sv`)

```systemverilog
// Canonical IEEE 1800 interface/modport syntax (VCS/Questa/Xcelium/Verilator):
//   interface valid_ready_if;
//     logic       valid;
//     logic       ready;
//     logic [7:0] data;
//     modport src (output valid, output data, input ready);
//     modport dst (input valid, input data, output ready);
//   endinterface
//
// Note: iverilog -g2012 rejects dotted modport ports (e.g. valid_ready_if.src)
// in module port declarations. Below is the exact functionally equivalent RTL
// using explicit role-grouped logic ports so it compiles and simulates cleanly.

// Producer driving valid/data and holding them steady during backpressure
module vr_source (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       send_en,
  input  logic [7:0] send_data,
  output logic       can_send,
  // Equivalent to valid_ready_if.src modport
  output logic       bus_valid,
  output logic [7:0] bus_data,
  input  logic       bus_ready
);
  logic       valid_r;
  logic [7:0] data_r;

  // Shadow outputs locally so we never read a modport output port
  assign can_send  = !valid_r || bus_ready;
  assign bus_valid = valid_r;
  assign bus_data  = data_r;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_r <= 1'b0;
      data_r  <= 8'h00;
    end else if (can_send) begin
      valid_r <= send_en;
      if (send_en) begin
        data_r <= send_data;
      end
    end
  end
endmodule

// Consumer registering each accepted valid&&ready transfer
module vr_sink (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       bp_en,
  output logic       rx_valid,
  output logic [7:0] rx_data,
  // Equivalent to valid_ready_if.dst modport
  input  logic       bus_valid,
  input  logic [7:0] bus_data,
  output logic       bus_ready
);
  assign bus_ready = !bp_en;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_valid <= 1'b0;
      rx_data  <= 8'h00;
    end else begin
      rx_valid <= bus_valid && bus_ready;
      if (bus_valid && bus_ready) begin
        rx_data <= bus_data;
      end
    end
  end
endmodule

// Top wrapper declaring the shared bus bundle and connecting both endpoints
module valid_ready_pipe (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       send_en,
  input  logic [7:0] send_data,
  output logic       can_send,
  input  logic       bp_en,
  output logic       rx_valid,
  output logic [7:0] rx_data
);
  // Shared valid/ready channel signals (interface bundle equivalent)
  logic       bus_valid;
  logic       bus_ready;
  logic [7:0] bus_data;

  vr_source u_src (
    .clk       (clk),
    .rst_n     (rst_n),
    .send_en   (send_en),
    .send_data (send_data),
    .can_send  (can_send),
    .bus_valid (bus_valid),
    .bus_data  (bus_data),
    .bus_ready (bus_ready)
  );

  vr_sink u_sink (
    .clk       (clk),
    .rst_n     (rst_n),
    .bp_en     (bp_en),
    .rx_valid  (rx_valid),
    .rx_data   (rx_data),
    .bus_valid (bus_valid),
    .bus_data  (bus_data),
    .bus_ready (bus_ready)
  );
endmodule
```

## Testbench (`tb_valid_ready_pipe.sv`)

```systemverilog
module tb_valid_ready_pipe;
  logic       clk, rst_n, send_en, can_send, bp_en, rx_valid;
  logic [7:0] send_data, rx_data;

  // Scoreboard storage and monitor state
  logic [7:0] exp_q [0:15];
  integer     wr_ptr, rd_ptr, rx_count, stall_checks, err_count;
  logic       prev_valid, prev_ready;
  logic [7:0] prev_data;

  valid_ready_pipe dut (
    .clk(clk), .rst_n(rst_n), .send_en(send_en), .send_data(send_data),
    .can_send(can_send), .bp_en(bp_en), .rx_valid(rx_valid), .rx_data(rx_data)
  );

  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  // Synchronous protocol checker and scoreboard monitor
  always @(posedge clk) begin
    if (!rst_n) begin
      prev_valid <= 1'b0;
      prev_ready <= 1'b0;
      prev_data  <= 8'h00;
    end else begin
      // During a stall, valid must remain high and data must not change
      if (prev_valid && !prev_ready) begin
        if (dut.bus_valid !== 1'b1 || dut.bus_data !== prev_data) begin
          $error("Stall violation at %0t: valid=%b data=0x%02h exp=0x%02h",
                 $time, dut.bus_valid, dut.bus_data, prev_data);
          err_count = err_count + 1;
        end else begin
          stall_checks = stall_checks + 1;
        end
      end
      prev_valid <= dut.bus_valid;
      prev_ready <= dut.bus_ready;
      prev_data  <= dut.bus_data;
      if (send_en && can_send) begin
        exp_q[wr_ptr] = send_data;
        wr_ptr = wr_ptr + 1;
      end
      if (rx_valid) begin
        if (rx_data !== exp_q[rd_ptr]) begin
          $error("Data mismatch at %0t: got=0x%02h exp=0x%02h",
                 $time, rx_data, exp_q[rd_ptr]);
          err_count = err_count + 1;
        end
        rd_ptr   = rd_ptr + 1;
        rx_count = rx_count + 1;
      end
    end
  end

  // Drive inputs cleanly on negedge, then sample on next posedge
  task automatic step_cycle(input logic en, input logic [7:0] d, input logic bp);
    @(negedge clk);
    send_en   = en;
    send_data = d;
    bp_en     = bp;
    @(posedge clk);
  endtask

  initial begin
    wr_ptr = 0; rd_ptr = 0; rx_count = 0; stall_checks = 0; err_count = 0;
    rst_n = 1'b0; send_en = 1'b0; send_data = 8'h00; bp_en = 1'b0;
    repeat (2) @(posedge clk);
    @(negedge clk); rst_n = 1'b1;
    step_cycle(1'b1, 8'hA5, 1'b0); // Accept A5
    step_cycle(1'b1, 8'h3C, 1'b1); // Stall A5 (cycle 1)
    step_cycle(1'b1, 8'h3C, 1'b1); // Stall A5 (cycle 2)
    step_cycle(1'b1, 8'h3C, 1'b0); // Release stall; send A5, accept 3C
    step_cycle(1'b1, 8'h7E, 1'b0); // Full throughput
    step_cycle(1'b1, 8'h11, 1'b0); // Full throughput
    step_cycle(1'b0, 8'h00, 1'b0); // Idle bubble
    step_cycle(1'b1, 8'h99, 1'b1); // Buffer 99 while bp_en=1
    step_cycle(1'b1, 8'h5A, 1'b1); // Stall 99
    step_cycle(1'b1, 8'h5A, 1'b0); // Release stall; send 99, accept 5A
    repeat (3) step_cycle(1'b0, 8'h00, 1'b0); // Drain pipeline
    if (err_count == 0 && rx_count == 6 && wr_ptr == 6 && stall_checks == 3)
      $display("PASS: %0d beats verified, %0d stall checks passed.", rx_count, stall_checks);
    else begin
      $display("FAIL: err=%0d rx=%0d wr=%0d stalls=%0d", err_count, rx_count, wr_ptr, stall_checks);
      $error("tb_valid_ready_pipe failed");
    end
    $finish;
  end
endmodule
```

## Key Takeaways

- Interfaces reduce boilerplate and keep protocol signals grouped consistently across producer, consumer, and monitor blocks.
- Always define explicit modports (e.g., src/dst/mon) in full SystemVerilog toolchains so wrong signal directions fail at compile time instead of causing subtle multi-driver bugs.
- Shadow output signals in local registers (valid_r, data_r) so a producer never reads back its own modport output port.
- In a valid/ready handshake, once valid is asserted with ready low, both valid and data must remain strictly stable until ready goes high.
- Simulator portability matters: Icarus Verilog (-g2012) rejects dotted modport port syntax (if_name.modport port_name), so flat role-grouped ports are the safe fallback when targeting iverilog.

## Today's Interview Question

What is the difference between passing an interface with a modport versus without a modport to an RTL module, and what synthesis or lint bugs can omitting modports hide?

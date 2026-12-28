# Day 11: SystemVerilog Interfaces and Modports

**Level:** Intermediate

## Yesterday's Interview Question — Answer

Use a Moore output (ideally registered) or a registered Mealy output—never a raw combinational Mealy output. Combinational Mealy outputs depend directly on primary inputs, so input transitions or routing skew can create glitches that an external pad or CDC synchronizer may latch as false events; registering the output guarantees glitch-free transitions synchronous to the source clock (and registered Mealy still achieves Mealy-style 1-cycle-faster response). As for next_state = din ? MOORE_RISE : MOORE_ZERO;, strict SystemVerilog forbids implicit assignment from an integral/base type to a strongly typed enum: if the two branches of ?: belong to different enum types (or one is a plain vector/integer literal), the ternary expression degrades to the common base integral type and fails to compile without an explicit cast.

## Concept Summary

As RTL designs grow, passing dozens of related bus signals (like AXI, APB, or valid/ready channels) through every module port list becomes verbose and error-prone. A SystemVerilog interface bundles those signals into a single named connection, much like a structured wiring harness between modules. You instantiate the interface once in a parent wrapper and pass that single handle to every endpoint, eliminating repetitive port declarations and reducing wiring bugs.

By itself, an interface grants every connected module unrestricted read/write access to all bundled signals—which can accidentally create multi-driver conflicts. A modport solves this by defining a role-specific directional view of the interface (for example, src drives valid and data while reading ready, and dst does the opposite). Synthesis and lint tools use modports to enforce clean directionality at compile time, catching accidental drivers before simulation or synthesis.

When connecting an interface instance to a module port qualified with a modport, prefer passing the bare instance name (e.g., .bus(u_bus)) rather than .bus(u_bus.src) for maximum cross-tool compatibility, including Icarus Verilog. Also keep clocks and resets as explicit ports on synthesizable modules and shadow modport output signals with local registers inside the producer so you never read an output port internally.

## Design / Example (`valid_ready_pipe.sv`)

```systemverilog
// Handshake interface bundling data and valid/ready control signals
interface valid_ready_if;
  logic       valid;
  logic       ready;
  logic [7:0] data;

  // Modports enforce signal direction for each connected role
  modport src (output valid, output data, input ready);
  modport dst (input valid, input data, output ready);
endinterface

// Producer driving valid/data and holding them steady during backpressure
module vr_source (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       send_en,
  input  logic [7:0] send_data,
  output logic       can_send,
  valid_ready_if.src bus
);
  logic       valid_r;
  logic [7:0] data_r;

  // Shadow outputs locally so we never read a modport output port
  assign can_send  = !valid_r || bus.ready;
  assign bus.valid = valid_r;
  assign bus.data  = data_r;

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
  valid_ready_if.dst bus
);
  assign bus.ready = !bp_en;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_valid <= 1'b0;
      rx_data  <= 8'h00;
    end else begin
      rx_valid <= bus.valid && bus.ready;
      if (bus.valid && bus.ready) begin
        rx_data <= bus.data;
      end
    end
  end
endmodule

// Top wrapper instantiating the interface and connecting both endpoints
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
  valid_ready_if u_bus();
  vr_source u_src (.clk(clk), .rst_n(rst_n), .send_en(send_en),
                   .send_data(send_data), .can_send(can_send), .bus(u_bus));
  vr_sink   u_sink(.clk(clk), .rst_n(rst_n), .bp_en(bp_en),
                   .rx_valid(rx_valid), .rx_data(rx_data), .bus(u_bus));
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
        if (dut.u_bus.valid !== 1'b1 || dut.u_bus.data !== prev_data) begin
          $error("Stall violation at %0t: valid=%b data=0x%02h exp=0x%02h",
                 $time, dut.u_bus.valid, dut.u_bus.data, prev_data);
          err_count = err_count + 1;
        end else begin
          stall_checks = stall_checks + 1;
        end
      end
      prev_valid <= dut.u_bus.valid;
      prev_ready <= dut.u_bus.ready;
      prev_data  <= dut.u_bus.data;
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

- Interfaces group related signals into a reusable bundle, cutting port-list boilerplate and preventing mismatched bit widths or swapped wires.
- Modports enforce per-endpoint signal directions (input/output), catching accidental multi-drivers and illegal writes at compile time.
- Do not read a modport output port internally (e.g., inside vr_source); mirror it with a local register such as valid_r and assign bus.valid = valid_r for strict tool compliance.
- In valid/ready protocols, once valid is asserted while ready is low, both valid and data must remain unchanged until the transfer handshake completes (valid && ready).
- For portable SystemVerilog (including Icarus Verilog), pass the bare interface instance name .bus(u_bus) to a modport-qualified port and keep clk/rst_n as explicit module ports.

## Today's Interview Question

If you forget to specify a modport on a module port (writing valid_ready_if bus instead of valid_ready_if.src bus), what risks does that introduce in RTL design and synthesis? Also, how does a modport differ from a clocking block in verification?

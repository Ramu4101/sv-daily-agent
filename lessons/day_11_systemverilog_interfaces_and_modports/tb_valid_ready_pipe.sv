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

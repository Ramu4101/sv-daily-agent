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

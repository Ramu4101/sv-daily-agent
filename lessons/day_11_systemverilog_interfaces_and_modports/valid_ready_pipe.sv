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

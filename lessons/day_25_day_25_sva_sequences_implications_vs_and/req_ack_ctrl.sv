// Synthesizable Req-Ack responder with configurable 1..4 cycle latency
module req_ack_ctrl (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       req,
  input  logic [1:0] ack_delay, // 0..3 -> ACK latency of 1..4 cycles
  output logic       ack
);
  typedef enum logic [1:0] {IDLE, WAIT, ACK_PULSE} state_t;
  state_t     state;
  logic [1:0] cnt;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state <= IDLE;
      cnt   <= 2'd0;
      ack   <= 1'b0;
    end else begin
      ack <= 1'b0; // Default single-cycle pulse
      case (state)
        IDLE: begin
          if (req) begin
            if (ack_delay == 2'd0) begin
              ack   <= 1'b1;
              state <= ACK_PULSE;
            end else begin
              cnt   <= ack_delay;
              state <= WAIT;
            end
          end
        end
        WAIT: begin
          if (!req) begin
            state <= IDLE; // Abort if requester drops req early
            cnt   <= 2'd0;
          end else if (cnt == 2'd1) begin
            ack   <= 1'b1;
            state <= ACK_PULSE;
            cnt   <= 2'd0;
          end else begin
            cnt <= cnt - 2'd1;
          end
        end
        ACK_PULSE: begin
          if (!req)
            state <= IDLE;
        end
        default: state <= IDLE;
      endcase
    end
  end
endmodule

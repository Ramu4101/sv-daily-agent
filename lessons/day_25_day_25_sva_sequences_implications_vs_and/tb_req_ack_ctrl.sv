// SVA protocol checker kept separate from synthesizable RTL
module req_ack_sva (
  input logic clk,
  input logic rst_n,
  input logic req,
  input logic ack
);
  default clocking cb @(posedge clk); endclocking
  default disable iff (!rst_n);

  sequence s_req_rise;      $rose(req);    endsequence
  sequence s_ack_in_window; ##[1:4] ack;   endsequence

  // Overlapping |-> with ##[1:4] (equivalent to s_req_rise |=> ##[0:3] ack)
  property p_ack_latency;    s_req_rise |-> s_ack_in_window;         endproperty
  // Non-overlapping |=> checks next cycle: ACK must be a 1-cycle pulse
  property p_ack_single;     ack |=> !ack;                           endproperty
  // Overlapping |-> checks same cycle: no spurious ACK without REQ
  property p_no_spur_ack;    ack |-> req;                            endproperty
  // Hold REQ until ACK arrives (if ACK is not already high on rise)
  property p_req_held;       ($rose(req) && !ack) |=> (req throughout ack[->1]); endproperty

  a_ack_lat:    assert property (p_ack_latency) else $error("ACK latency out of [1:4]");
  a_ack_single: assert property (p_ack_single)  else $error("ACK held > 1 cycle");
  a_no_spur:    assert property (p_no_spur_ack) else $error("Spurious ACK while REQ=0");
  a_req_held:   assert property (p_req_held)    else $error("REQ dropped before ACK");

  // Covers prove real (non-vacuous) hits on min/max latency boundaries
  c_min_lat: cover property ($rose(req) ##1 ack) $display("[COV] Min latency (1) hit");
  c_max_lat: cover property ($rose(req) ##4 ack) $display("[COV] Max latency (4) hit");
endmodule

bind req_ack_ctrl req_ack_sva u_sva (.clk(clk), .rst_n(rst_n), .req(req), .ack(ack));

module tb_req_ack_ctrl;
  logic       clk = 1'b0;
  logic       rst_n, req, ack;
  logic [1:0] ack_delay;
  int         pass_cnt = 0, err_cnt = 0;

  always #5 clk = ~clk;

  req_ack_ctrl dut (
    .clk(clk), .rst_n(rst_n), .req(req), .ack_delay(ack_delay), .ack(ack)
  );

  task automatic run_req(input logic [1:0] d);
    int lat = 0;
    @(negedge clk);
    req       = 1'b1;
    ack_delay = d;
    @(posedge clk); // Cycle where $rose(req) is sampled
    do begin
      @(posedge clk);
      lat++;
    end while (!ack && lat < 6);
    if (!ack || lat != (int'(d) + 1)) begin
      $error("Delay %0d: ack=%0b lat=%0d (exp %0d)", d, ack, lat, int'(d) + 1);
      err_cnt++;
    end else begin
      pass_cnt++;
    end
    @(negedge clk);
    req = 1'b0;
    @(posedge clk); // Idle cycle before next request
  endtask

  initial begin
    rst_n = 1'b0; req = 1'b0; ack_delay = 2'd0;
    repeat (2) @(posedge clk);
    @(negedge clk); rst_n = 1'b1;
    @(posedge clk);
    for (int d = 0; d < 4; d++) run_req(2'(d));
    repeat (2) @(posedge clk);
    if (err_cnt == 0) $display("PASS: %0d handshakes verified", pass_cnt);
    else              $display("FAIL: %0d errors, %0d passes", err_cnt, pass_cnt);
    $finish;
  end
endmodule

# Day 25: Day 25: SVA Sequences, Implications (|-> vs |=>), and Req-Ack

**Level:** Advanced

## Yesterday's Interview Question — Answer

On the rising edge where `q <= d` executes: (1) a simple immediate assertion inside the same `always_ff` runs in the Active region before the NBA region updates `q`, so it sees the OLD value of `q`; (2) a concurrent `assert property @(posedge clk)` evaluates in the Observed region using values sampled in the Preponed region (before the edge), so it also sees the OLD value of `q`; (3) an `assert final` inside `always_comb` defers evaluation to the Postponed region after Active/NBA settling—since `always_comb` re-triggers when `q` updates, it sees the NEW, glitch-free settled value of `q`. For regression sign-off, distinguish real from vacuous passes by pairing implications with explicit `cover property` checks (proving antecedent+consequent matched), inspecting simulator non-vacuous vs. vacuous pass counters (disabling vacuous counts or using `$assertnonvacuouson`), and checking `disable iff` hit counts so reset doesn't silently mask assertions.

## Concept Summary

SystemVerilog Assertions (SVA) let you describe multi-cycle protocol rules declaratively instead of writing brittle procedural monitors. A sequence defines a reusable temporal pattern across clock edges using cycle delays (##n or ##[m:n]) and sampled value functions ($rose, $fell, $stable). A property wraps one or more sequences with an implication operator to express cause-and-effect contracts.

Choosing between overlapping implication (|->) and non-overlapping implication (|=>) is one of the most common sources of off-by-one bugs. With A |-> B, when sequence A finishes matching on cycle T, sequence B is checked starting on the SAME cycle T. With A |=> B, B is checked starting on the NEXT cycle T+1 (equivalent to A |-> ##1 B). If the antecedent A does not match on a given clock edge, the implication completes vacuously without failing.

In a classic Req-Ack handshake, combining bounded delays (##[1:4]), same-cycle checks (ack |-> req), next-cycle checks (ack |=> !ack), and throughout/goto repetition (req throughout ack[->1]) captures the full protocol in a few readable lines. Always isolate assertions in a dedicated checker module attached via bind so RTL stays synthesizable, and pair implication assertions with cover properties to prove real (non-vacuous) stimulus exercised boundary delays.

## Design / Example (`req_ack_ctrl.sv`)

```systemverilog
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
```

## Testbench (`tb_req_ack_ctrl.sv`)

```systemverilog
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
```

## Key Takeaways

- Overlapping implication (|->) starts checking the consequent on the same clock cycle the antecedent completes; non-overlapping (|=>) starts on the next clock cycle (A |=> B is identical to A |-> ##1 B).
- Factor recurring temporal fragments like $rose(req) and ##[1:4] ack into named sequences so assertions and cover properties stay concise, consistent, and self-documenting.
- Pair implication assertions with cover properties hitting boundary conditions (min and max latency) so vacuous passes never disguise dead or under-stimulated logic.
- When checking req stability until ack with ($rose(req) && !ack) |=> (req throughout ack[->1]), guarding with !ack avoids failing if a zero-latency slave asserts ack on the same cycle.
- Isolate SVA checkers in a separate module connected via bind with default clocking and default disable iff (!rst_n) to keep synthesizable RTL completely clean.

## Today's Interview Question

Compare `req |-> ##[1:4] ack` versus `$rose(req) |=> ##[0:3] ack` when `req` stays asserted for 3 consecutive cycles before `ack` arrives. On which clock cycle(s) does each property launch a thread, why can the first form cause unintended duplicate threads or failures after `ack` returns, and how would you write an SVA rule to forbid a second `req` while a handshake is still pending?

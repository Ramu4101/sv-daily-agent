# Day 2: Combinational Logic with always_comb: MUX and Priority Encoder

**Level:** Beginner

## Yesterday's Interview Question — Answer

Prefer 4-state logic over 2-state bit because its extra X and Z states expose uninitialized registers, reset bugs, and bus contention during simulation, whereas bit silently defaults to 0 and can mask real bugs. Connecting a logic variable to two separate drivers is a compile-time error in SystemVerilog because logic enforces single-driver semantics (unlike a resolved net such as wire), helping catch accidental multi-driver bugs early.

## Concept Summary

In SystemVerilog, always_comb is the preferred procedural block for modeling combinational logic. Compared to Verilog's always @(*), always_comb automatically tracks all read signals (including inside called functions), executes once at time 0 to prevent stale initial outputs, and clearly communicates design intent to linters and synthesis tools—including catching accidental multiple drivers on the same variable.

The two most common combinational structures inside always_comb are case statements and if / else if chains. A case statement naturally models parallel, mutually exclusive selection like a multiplexer (MUX), while an if / else if chain models prioritized selection like a priority encoder, where the first true condition wins and masks all lower-priority inputs.

Always use blocking assignments (=) inside always_comb so values propagate sequentially within the block just like combinational equations. To guarantee pure combinational hardware with no unintended latches, assign default values to every output at the top of the block and include a default branch in every case statement.

## Design / Example (`comb_mux_penc.sv`)

```systemverilog
// Day 2: Combinational Logic with always_comb

// Parameterized 4-to-1 MUX using case (parallel selection)
module mux4to1 #(
  parameter int WIDTH = 4
) (
  input  logic [WIDTH-1:0] d0, d1, d2, d3,
  input  logic [1:0]       sel,
  output logic [WIDTH-1:0] y
);
  always_comb begin
    case (sel)
      2'b00:   y = d0;
      2'b01:   y = d1;
      2'b10:   y = d2;
      2'b11:   y = d3;
      default: y = {WIDTH{1'b0}}; // Defensive default prevents latches
    endcase
  end
endmodule

// 4-to-2 Priority Encoder using if / else if (req[3] = highest priority)
module priority_enc4to2 (
  input  logic [3:0] req,
  output logic [1:0] code,
  output logic       valid
);
  always_comb begin
    // Default assignments at top guarantee every path drives all outputs
    code  = 2'b00;
    valid = 1'b0;

    if (req[3]) begin
      code  = 2'b11;
      valid = 1'b1;
    end else if (req[2]) begin
      code  = 2'b10;
      valid = 1'b1;
    end else if (req[1]) begin
      code  = 2'b01;
      valid = 1'b1;
    end else if (req[0]) begin
      code  = 2'b00;
      valid = 1'b1;
    end
  end
endmodule
```

## Testbench (`tb_comb_mux_penc.sv`)

```systemverilog
`timescale 1ns/1ps

module tb_comb_mux_penc;
  logic [3:0] d0, d1, d2, d3, y, exp_y, req;
  logic [1:0] sel, code, exp_c;
  logic       valid, exp_v;
  logic [2:0] i;
  logic [4:0] r;
  int         errors;

  // Instantiate both combinational DUTs
  mux4to1 #(.WIDTH(4)) u_mux (
    .d0(d0), .d1(d1), .d2(d2), .d3(d3), .sel(sel), .y(y)
  );
  priority_enc4to2 u_penc (.req(req), .code(code), .valid(valid));

  // Reusable checker task for the priority encoder
  task automatic check_penc(
    input logic [3:0] req_in,
    input logic [1:0] gold_code,
    input logic       gold_valid
  );
    req = req_in;
    #1; // Let always_comb settle
    if (code !== gold_code || valid !== gold_valid) begin
      $error("PENC FAIL: req=%b got (%b,%b), exp (%b,%b)",
             req, code, valid, gold_code, gold_valid);
      errors = errors + 1;
    end
  endtask

  initial begin
    errors = 0;

    // 1. Test 4:1 MUX across all valid selects
    d0 = 4'hA; d1 = 4'h5; d2 = 4'hC; d3 = 4'h3;
    for (i = 3'd0; i < 3'd4; i = i + 3'd1) begin
      sel = i[1:0];
      #1;
      case (sel)
        2'b00:   exp_y = d0;
        2'b01:   exp_y = d1;
        2'b10:   exp_y = d2;
        default: exp_y = d3;
      endcase
      if (y !== exp_y) begin
        $error("MUX FAIL: sel=%b got y=%h, exp=%h", sel, y, exp_y);
        errors = errors + 1;
      end
    end

    // Verify unknown select hits default branch (4-state case equality)
    sel = 2'b0x;
    #1;
    if (y !== 4'h0) begin
      $error("MUX FAIL: sel=%b got y=%h, exp=0", sel, y);
      errors = errors + 1;
    end

    // 2. Exhaustively test all 16 inputs of the priority encoder
    for (r = 5'd0; r < 5'd16; r = r + 5'd1) begin
      exp_c = 2'b00;
      exp_v = 1'b0;
      if      (r[3]) begin exp_c = 2'b11; exp_v = 1'b1; end
      else if (r[2]) begin exp_c = 2'b10; exp_v = 1'b1; end
      else if (r[1]) begin exp_c = 2'b01; exp_v = 1'b1; end
      else if (r[0]) begin exp_c = 2'b00; exp_v = 1'b1; end
      check_penc(r[3:0], exp_c, exp_v);
    end

    if (errors == 0)
      $display("PASS: All MUX and Priority Encoder tests passed.");
    else
      $display("FAIL: %0d error(s) found.", errors);
    $finish;
  end
endmodule
```

## Key Takeaways

- Always use blocking assignments (=) inside always_comb; reserve non-blocking (<=) for clocked always_ff blocks.
- Assign default values at the top of always_comb (and include default: in every case) so no branch leaves an output unassigned and infers an unintended latch.
- Prefer always_comb over always @(*)—it triggers automatically at time 0, tracks dependencies reliably, and flags accidental multiple drivers.
- Use case for flat parallel selection (MUX) and if / else if when priority matters (priority encoder or arbiter); keep in mind that deep if / else if chains create longer combinational delay paths.
- Standard case uses 4-state equality (===), so an X/Z select falls into default; assigning 0 gives deterministic behavior, while assigning {WIDTH{1'bx}} is an alternative technique to catch X-propagation bugs during simulation.

## Today's Interview Question

What causes an unintended latch to be inferred inside an always_comb block, how can you guarantee it never happens, and how does the synthesized hardware typically differ between a case statement and an if / else if chain?

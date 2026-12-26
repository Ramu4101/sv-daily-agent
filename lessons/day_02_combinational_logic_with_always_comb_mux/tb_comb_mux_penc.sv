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

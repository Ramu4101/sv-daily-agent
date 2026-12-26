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

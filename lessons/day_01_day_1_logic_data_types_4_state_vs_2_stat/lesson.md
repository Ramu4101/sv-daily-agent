# Day 1: Day 1: Logic Data Types & 4-State vs 2-State Variables

**Level:** Beginner

## Concept Summary

SystemVerilog introduces the 4-state logic data type to replace Verilog's confusing split between reg and wire for most signals. A 4-state variable stores 0, 1, X (unknown), or Z (high-impedance), while a 2-state variable stores only 0 or 1. Common 4-state types include logic, reg, wire, and integer (32-bit signed); common 2-state types include bit, byte, shortint, int (32-bit signed), and longint. In simulation, uninitialized 4-state variables start at X to expose missing resets or uninitialized memory, whereas uninitialized 2-state variables silently start at 0. When a 4-state value containing X or Z is assigned to a 2-state variable, both X and Z silently convert to 0. Because of this, use 4-state logic for RTL signals and DUT interfaces so bugs are never masked, and reserve 2-state types like bit and int for testbench loop counters, error tallies, and scoreboards where X/Z are not meaningful and faster simulation is helpful. Finally, note that logic allows only a single driver (either one procedural block or one continuous assign); use a net type like wire only when multiple drivers exist, such as a tri-state bus.

## Design / Example (`logic_mux4.sv`)

```systemverilog
/* Day 1: 4-bit 2:1 mux using 4-state logic type */ module logic_mux4 (input logic [3:0] a, input logic [3:0] b, input logic sel, input logic en, output logic [3:0] y, output logic valid); /* logic replaces both reg and wire for single-driver RTL signals */ logic [3:0] mux_out; /* always_comb automatically infers the full sensitivity list */ always_comb begin mux_out = sel ? b : a; if (en) begin y = mux_out; valid = 1'b1; end else begin y = 4'b0000; valid = 1'b0; end end endmodule
```

## Testbench (`tb_logic_mux4.sv`)

```systemverilog
/* Day 1 self-checking testbench: 4-state (logic, integer) vs 2-state (bit, int) */ module tb_logic_mux4; /* 4-state variables initialize to X and can hold 0, 1, X, Z */ logic [3:0] a; logic [3:0] b; logic sel; logic en; logic [3:0] y; logic valid; logic [3:0] uninit_logic; integer uninit_integer; /* 2-state variables initialize to 0 and can only hold 0 or 1 */ bit [3:0] y_2state; bit [3:0] uninit_bit; int uninit_int; int errors; logic_mux4 dut (.a(a), .b(b), .sel(sel), .en(en), .y(y), .valid(valid)); task check_case(input logic [3:0] exp_y, input logic exp_valid, input logic [3:0] exp_2state); begin #1; y_2state = y; /* Use case inequality (!==) to compare X and Z literally */ if (y !== exp_y || valid !== exp_valid) begin $error("Mismatch: en=%b sel=%b a=%b b=%b got y=%b valid=%b exp y=%b valid=%b", en, sel, a, b, y, valid, exp_y, exp_valid); errors = errors + 1; end if (y_2state !== exp_2state) begin $error("2-state mismatch: got y_2state=%b exp=%b", y_2state, exp_2state); errors = errors + 1; end end endtask initial begin errors = 0; /* Verify default initialization values before driving anything */ if (uninit_logic !== 4'bxxxx) begin $error("Expected uninit_logic=4'bxxxx, got %b", uninit_logic); errors = errors + 1; end if (uninit_integer !== 32'hxxxx_xxxx) begin $error("Expected uninit_integer=X, got %h", uninit_integer); errors = errors + 1; end if (uninit_bit !== 4'b0000) begin $error("Expected uninit_bit=4'b0000, got %b", uninit_bit); errors = errors + 1; end if (uninit_int !== 0) begin $error("Expected uninit_int=0, got %0d", uninit_int); errors = errors + 1; end /* Case 1: disabled */ a = 4'b1010; b = 4'b0101; sel = 1'b0; en = 1'b0; check_case(4'b0000, 1'b0, 4'b0000); /* Case 2: enabled, select a */ en = 1'b1; sel = 1'b0; check_case(4'b1010, 1'b1, 4'b1010); /* Case 3: enabled, select b */ sel = 1'b1; check_case(4'b0101, 1'b1, 4'b0101); /* Case 4: X on input a propagates in logic, coerces to 0 in bit */ sel = 1'b0; a = 4'b10x1; check_case(4'b10x1, 1'b1, 4'b1001); /* Case 5: Z on input b propagates in logic, coerces to 0 in bit */ sel = 1'b1; b = 4'bz101; check_case(4'bz101, 1'b1, 4'b0101); if (errors == 0) begin $display("PASS: all logic_mux4 and 4-state/2-state checks passed."); end else begin $display("FAIL: %0d error(s) detected.", errors); end $finish; end endmodule
```

## Key Takeaways

- Use 4-state logic for RTL signals and DUT interfaces so uninitialized states (X) and floating buses (Z) are visible in simulation instead of being hidden as 0.
- Converting a 4-state value to a 2-state type (bit, int) silently maps every X and Z bit to 0, which can mask serious reset or connectivity bugs in testbenches.
- In testbenches, use case equality (=== and !==) when checking for X or Z; logical equality (== and !=) returns X if either operand contains X or Z, and an if statement treats X as false.
- A logic variable permits only a single driver; if a net truly needs multiple drivers (such as a bidirectional or tri-state bus), use a net type like wire.

## Today's Interview Question

Why should you prefer 4-state logic over 2-state bit for RTL signals, and what happens if you connect a logic variable to two separate drivers?

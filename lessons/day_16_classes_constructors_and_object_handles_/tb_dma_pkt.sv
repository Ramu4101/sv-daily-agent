// tb_dma_pkt.sv - Self-checking TB for classes, constructors, and handles
module tb_dma_pkt;
  import dma_pkt_pkg::*;

  int err_cnt = 0;

  // Lightweight self-check helper
  function void check(input bit cond, input string msg);
    if (!cond) begin
      $error("FAIL: %s", msg);
      err_cnt++;
    end else begin
      $display("PASS: %s", msg);
    end
  endfunction

  initial begin
    // Declaring handles allocates NO objects; all start as null
    dma_pkt p_def, p1, p_alias, p_clone, p_shallow;

    check(p1 == null, "Uninitialized handle defaults to null");

    // 1. Default constructor vs parameterized constructor
    p_def = new();
    p1    = new(.addr(32'h1000_0004), .data(32'hDEAD_BEEF), .is_write(1'b1));
    check(p_def.addr == 32'h0 && p_def.is_write == 1'b0,
          "Default constructor initializes fields to default values");
    check(p1.addr == 32'h1000_0004 && p1.data == 32'hDEAD_BEEF && p1.is_write,
          "Parameterized constructor assigns fields via 'this.'");
    check(dma_pkt::get_total_created() == 2,
          "Static counter tracks explicit new() calls (expected 2)");

    // 2. Handle assignment aliases the SAME object (NOT a copy!)
    p_alias      = p1;
    p_alias.data = 32'hCAFE_BABE;
    check(p_alias == p1, "Handle assignment points both handles to same object");
    check(p1.data == 32'hCAFE_BABE,
          "Mutating via p_alias also mutates p1 (aliasing behavior)");

    // 3. Explicit clone() creates an independent object and calls new()
    p_clone      = p1.clone();
    p_clone.data = 32'h1234_5678;
    check(p_clone != p1, "clone() returns a distinct object handle");
    check(p1.data == 32'hCAFE_BABE && p_clone.data == 32'h1234_5678,
          "Mutating p_clone does not affect p1");
    check(dma_pkt::get_total_created() == 3,
          "clone() invokes new() so total_created increments to 3");

    // 4. Built-in shallow copy 'new src' bypasses user-defined new()
    p_shallow      = new p1;
    p_shallow.addr = 32'h2000_0000;
    check(p_shallow != p1 && p1.addr == 32'h1000_0004,
          "Shallow copy 'new p1' creates a separate object for scalar fields");
    check(dma_pkt::get_total_created() == 3,
          "Shallow copy does not invoke user-defined new() (still 3)");

    // 5. Null safety and handle lifetime
    check(p1.compare(null) == 1'b0, "compare(null) safely returns 0");
    p_alias = null;
    check(p_alias == null && p1 != null,
          "Nulling p_alias leaves p1 alive until all handles are cleared");

    p1.display("p1");
    p_clone.display("p_clone");
    p_shallow.display("p_shallow");

    if (err_cnt == 0) begin
      $display("=== TEST PASSED (0 errors) ===");
    end else begin
      $display("=== TEST FAILED (%0d errors) ===", err_cnt);
    end
    $finish;
  end
endmodule : tb_dma_pkt

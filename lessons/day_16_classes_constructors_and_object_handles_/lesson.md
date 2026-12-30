# Day 16: Classes, Constructors, and Object Handles in SystemVerilog

**Level:** Intermediate

## Yesterday's Interview Question — Answer

Choose (a) a dynamic array (e.g., byte payload[];) for variable-length packet payloads allocated at runtime per packet, (b) a queue (e.g., dma_txn exp_q[$];) for the in-order completion FIFO scoreboard using push_back() and pop_front(), and (c) an associative array (e.g., byte mem[bit [63:0]];) for the sparse 64-bit memory model so storage is allocated only for accessed addresses. Common bugs: calling arr = new[M]; on a dynamic array discards all existing elements and fills M fresh default-initialized entries—use arr = new[M](arr); to preserve prior data (up to min(old_size, M)). Reading an uninitialized key from an associative array does not throw a fatal error; it silently returns the element type's default value ('0, 'x, or null) and may only emit a simulator warning, masking missing-write bugs—always guard reads with mem.exists(addr).

## Concept Summary

In SystemVerilog verification environments, classes are the blueprint for dynamic objects such as transactions, drivers, and scoreboards. Unlike static hardware modules instantiated at elaboration time, class objects are allocated dynamically on the heap at runtime and reclaimed automatically by garbage collection once no handles reference them. Declaring a class variable such as 'dma_pkt p;' creates only a handle (a reference/pointer) initialized to null—it does not allocate an object or reserve field memory. You must call the constructor with 'p = new(...);' to create the object and initialize its properties before dereferencing 'p'. A critical distinction for both coding and interviews is handle assignment versus object copying. Executing 'p2 = p1;' copies only the handle, meaning both variables alias the exact same object in memory; modifying a field through 'p2' immediately changes what 'p1' sees. To create an independent copy, SystemVerilog provides the built-in shallow copy constructor ('p3 = new p1;'), which duplicates scalar properties but bypasses the user-defined new() constructor and still copies nested object handles by reference. For complete isolation (especially when classes contain nested handles), implement an explicit clone() method.

## Design / Example (`dma_pkt_pkg.sv`)

```systemverilog
// dma_pkt_pkg.sv - Class, constructor, and handle fundamentals
package dma_pkt_pkg;

  class dma_pkt;
    // Instance properties (unique per constructed object)
    bit [31:0] addr;
    bit [31:0] data;
    bit        is_write;

    // Class (static) property shared across all instances
    static int unsigned total_created = 0;

    // Constructor: no return type allowed; defaults allow empty new()
    function new(
      bit [31:0] addr     = 32'h0000_0000,
      bit [31:0] data     = 32'h0000_0000,
      bit        is_write = 1'b0
    );
      // Use 'this.' when argument names match class property names
      this.addr     = addr;
      this.data     = data;
      this.is_write = is_write;
      total_created++;
    endfunction

    // Explicit copy method (returns a brand-new independent object)
    function dma_pkt clone();
      dma_pkt cp;
      cp = new(this.addr, this.data, this.is_write);
      return cp;
    endfunction

    // Null-safe equality check against another handle
    function bit compare(dma_pkt other);
      if (other == null) begin
        return 1'b0;
      end
      return (this.addr     == other.addr) &&
             (this.data     == other.data) &&
             (this.is_write == other.is_write);
    endfunction

    // Formatted debug print helper
    function void display(string tag = "PKT");
      $display("[%s] addr=0x%08h data=0x%08h is_write=%0b",
               tag, this.addr, this.data, this.is_write);
    endfunction

    // Static method can be called without an object handle
    static function int unsigned get_total_created();
      return total_created;
    endfunction
  endclass : dma_pkt

endpackage : dma_pkt_pkg
```

## Testbench (`tb_dma_pkt.sv`)

```systemverilog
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
```

## Key Takeaways

- Declaring a class variable creates only a null handle—always call new() before accessing fields or methods to avoid fatal null-handle dereference errors.
- Class constructors (function new(...)) must never declare a return type (not even void); use 'this.field = field;' to prevent argument shadowing bugs.
- Handle assignment (b = a;) aliases the same object rather than copying it. Compare handles with == or != to check object identity, not field equality.
- Built-in shallow copy (b = new a;) allocates a separate object for scalar fields but does NOT call the user-defined new() constructor and still aliases any nested object handles—write a deep-copy clone() method when nested handles exist.
- Static properties and methods belong to the class itself rather than an instance and can be accessed via ClassName::member without constructing an object.

## Today's Interview Question

Suppose a SystemVerilog class 'txn' contains a scalar 'bit [31:0] addr' and a nested object handle 'cfg_obj cfg;'. Starting with t1.addr == 32'h0 and t1.cfg.mode == 1, you execute: 'txn t2 = t1; txn t3 = new t1; t2.addr = 32'hA; t3.addr = 32'hB; t3.cfg.mode = 2;'. What are the resulting values of t1.addr, t1.cfg.mode, and t2.cfg.mode, and how do you prevent the unintended mutation of t1.cfg.mode? Also, if you pass t1 by default input direction into 'function void modify(txn t)', what is the difference between executing 't.addr = 32'hF;' versus 't = new();' inside modify()?

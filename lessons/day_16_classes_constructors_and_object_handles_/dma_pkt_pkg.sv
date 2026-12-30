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

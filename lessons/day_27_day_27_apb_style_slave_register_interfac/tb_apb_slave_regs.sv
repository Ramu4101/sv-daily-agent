`timescale 1ns/1ps
module tb_apb_slave_regs;
    logic        pclk = 0, presetn = 0, psel = 0, penable = 0, pwrite = 0;
    logic [7:0]  paddr = 0, cfg_ctrl;
    logic [31:0] pwdata = 0, prdata;
    logic [3:0]  pstrb = 0;
    logic        pready, pslverr, hw_busy = 0, hw_ovf_pulse = 0;
    int          errs = 0, checks = 0;

    always #5 pclk = ~pclk;

    apb_slave_regs dut (
        .pclk(pclk), .presetn(presetn), .psel(psel), .penable(penable),
        .pwrite(pwrite), .paddr(paddr), .pwdata(pwdata), .pstrb(pstrb),
        .prdata(prdata), .pready(pready), .pslverr(pslverr),
        .hw_busy(hw_busy), .hw_ovf_pulse(hw_ovf_pulse), .cfg_ctrl(cfg_ctrl)
    );

    task check(input logic cond, input string msg);
        checks++;
        if (cond !== 1'b1) begin
            $error("FAIL: %s (t=%0t)", msg, $time);
            errs++;
        end
    endtask

    // APB4 write BFM verifying pslverr and wait-state count
    task apb_write(input logic [7:0] addr, input logic [31:0] data,
                   input logic [3:0] strb, input logic exp_err, input int exp_waits);
        int waits;
        waits = 0;
        @(posedge pclk);
        psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b1;
        paddr <= addr; pwdata <= data; pstrb <= strb;
        @(posedge pclk);
        penable <= 1'b1;
        do begin @(posedge pclk); if (!pready) waits++; end while (!pready);
        check(pslverr === exp_err, "WR pslverr");
        check(waits == exp_waits,  "WR wait count");
        psel <= 1'b0; penable <= 1'b0; pwrite <= 1'b0; pstrb <= 4'h0;
    endtask

    // APB4 read BFM verifying prdata, pslverr, and wait-state count
    task apb_read(input logic [7:0] addr, input logic [31:0] exp_data,
                  input logic exp_err, input int exp_waits);
        int waits;
        waits = 0;
        @(posedge pclk);
        psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b0;
        paddr <= addr; pstrb <= 4'h0;
        @(posedge pclk);
        penable <= 1'b1;
        do begin @(posedge pclk); if (!pready) waits++; end while (!pready);
        check(prdata === exp_data, "RD prdata");
        check(pslverr === exp_err, "RD pslverr");
        check(waits == exp_waits,  "RD wait count");
        psel <= 1'b0; penable <= 1'b0;
    endtask

    initial begin
        repeat (2) @(posedge pclk);
        presetn <= 1'b1;
        // 1. Reset values and fixed ID
        apb_read(8'h0C, 32'hA5B4_0027, 1'b0, 0);
        apb_read(8'h00, 32'h0000_0000, 1'b0, 0);
        apb_read(8'h08, 32'h0000_0000, 1'b0, 1);
        // 2. CTRL reserved-bit mask and ignored upper-byte strobe
        apb_write(8'h00, 32'hFFFF_FFFF, 4'b1111, 1'b0, 0);
        apb_write(8'h00, 32'h0000_0000, 4'b0010, 1'b0, 0);
        apb_read (8'h00, 32'h0000_00F3, 1'b0, 0);
        check(cfg_ctrl === 8'hF3, "cfg_ctrl output");
        // 3. DATA 1-wait-state + partial pstrb merge
        apb_write(8'h08, 32'h1122_3344, 4'b1111, 1'b0, 1);
        apb_write(8'h08, 32'hAA00_BB55, 4'b0101, 1'b0, 1);
        apb_read (8'h08, 32'h1100_3355, 1'b0, 1);
        // 4. STATUS RO busy, sticky ovf, W1C, and simultaneous HW-set/SW-W1C race
        hw_busy <= 1'b1; hw_ovf_pulse <= 1'b1;
        @(posedge pclk); hw_ovf_pulse <= 1'b0;
        apb_read (8'h04, 32'h0000_0003, 1'b0, 0);
        apb_write(8'h04, 32'h0000_0000, 4'b0001, 1'b0, 0);
        fork
            apb_write(8'h04, 32'h0000_0002, 4'b0001, 1'b0, 0);
            begin @(posedge pclk); @(posedge pclk); hw_ovf_pulse <= 1'b1; @(posedge pclk); hw_ovf_pulse <= 1'b0; end
        join
        apb_read (8'h04, 32'h0000_0003, 1'b0, 0);
        hw_busy <= 1'b0;
        apb_write(8'h04, 32'h0000_0002, 4'b0001, 1'b0, 0);
        apb_read (8'h04, 32'h0000_0000, 1'b0, 0);
        // 5. Errors: RO write, unaligned read, unmapped write
        apb_write(8'h0C, 32'hDEAD_BEEF, 4'b1111, 1'b1, 0);
        apb_read (8'h0C, 32'hA5B4_0027, 1'b0, 0);
        apb_read (8'h02, 32'h0000_0000, 1'b1, 0);
        apb_write(8'h10, 32'h1234_5678, 4'b1111, 1'b1, 0);
        if (errs == 0) $display("PASS: all %0d checks passed", checks);
        else           $display("FAIL: %0d/%0d checks failed", errs, checks);
        $finish;
    end
endmodule

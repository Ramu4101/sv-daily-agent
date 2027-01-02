# Day 27: Day 27: APB-Style Slave Register Interface Design & Testbench

**Level:** Advanced

## Yesterday's Interview Question — Answer

(a) Combinational timing paths: A 2-entry skid buffer (s_ready = !skid_valid) registers both forward (m_valid/m_data) and backward (s_ready) paths, breaking timing in both directions. A 1-entry forward slice (s_ready = m_ready || !m_valid) registers m_valid/m_data but leaves a combinational path from m_ready back to s_ready across the slice. (b) Peak throughput: Both sustain full 1 transfer/cycle throughput when downstream is ready, unlike a bubble-prone slice using s_ready = !m_valid (which caps at 50%). (c) Deadlock risk: Safe, because m_valid is registered and independent of m_ready, so a slave waiting to see m_valid before asserting m_ready still proceeds normally. By contrast, assign m_valid = s_valid && m_ready; violates valid/ready protocol rules and creates a combinational loop / cyclic deadlock: the slave waits for m_valid before asserting m_ready while the master waits for m_ready before asserting m_valid, permanently stalling the interface.

## Concept Summary

AMBA APB (Advanced Peripheral Bus) is the workhorse low-power control-plane bus for configuring IP registers across SoCs. Every transfer executes in two phases: a single-cycle SETUP phase (psel=1, penable=0) followed by an ACCESS phase (psel=1, penable=1) that holds all request signals steady until the slave asserts pready=1. APB4 adds pstrb[3:0] for byte-masked writes and pslverr for reporting illegal accesses.

Real-world register banks rarely behave like plain RAMs. They combine multiple hardware/software semantics on the same bus: reserved bits that ignore writes and read zero, read-only (RO) ID registers that raise pslverr on writes, wait-stated registers that deassert pready for one or more cycles, and write-1-to-clear (W1C) sticky status bits where hardware set pulses must take priority over simultaneous software clears so no interrupt/error event is ever dropped.

In today's RTL and self-checking testbench, every write commit, read strobe, and pslverr assertion is gated by the single completion term apb_fire = psel && penable && pready. The testbench wraps the protocol into reusable BFM tasks that check data, pslverr, exact wait-state counts, and a simultaneous HW-set vs. SW-W1C race using 4-state comparisons (!== 1'b1) so X/Z bugs fail loudly.

## Design / Example (`apb_slave_regs.sv`)

```systemverilog
// APB4-style slave register bank: pstrb, wait state, W1C, and pslverr
module apb_slave_regs (
    input  logic        pclk,
    input  logic        presetn,
    input  logic        psel,
    input  logic        penable,
    input  logic        pwrite,
    input  logic [7:0]  paddr,
    input  logic [31:0] pwdata,
    input  logic [3:0]  pstrb,
    output logic [31:0] prdata,
    output logic        pready,
    output logic        pslverr,
    input  logic        hw_busy,
    input  logic        hw_ovf_pulse,
    output logic [7:0]  cfg_ctrl
);
    // Word-aligned register map
    localparam logic [7:0]  ADDR_CTRL   = 8'h00; // RW: [7:4] thresh, [1:0] mode/en
    localparam logic [7:0]  ADDR_STATUS = 8'h04; // [1] W1C ovf, [0] RO busy
    localparam logic [7:0]  ADDR_DATA   = 8'h08; // RW: 32b data (1 wait state)
    localparam logic [7:0]  ADDR_ID     = 8'h0C; // RO: fixed device ID
    localparam logic [31:0] SLAVE_ID    = 32'hA5B4_0027;

    logic [7:0]  reg_ctrl;
    logic        reg_ovf, wait_done;
    logic [31:0] reg_data, strb_mask;
    logic        apb_access, need_wait, apb_fire, wr_fire, rd_fire;
    logic        addr_invalid, ro_write_err, sw_w1c_ovf;

    // Handshake, wait-state stall (DATA only), and error decode
    assign apb_access   = psel && penable;
    assign need_wait    = apb_access && (paddr == ADDR_DATA) && !wait_done;
    assign pready       = !need_wait;
    assign apb_fire     = apb_access && pready;
    assign wr_fire      = apb_fire && pwrite;
    assign rd_fire      = apb_fire && !pwrite;
    assign addr_invalid = (paddr[1:0] != 2'b00) || (paddr > ADDR_ID);
    assign ro_write_err = pwrite && (paddr == ADDR_ID);
    assign pslverr      = apb_fire && (addr_invalid || ro_write_err);
    assign sw_w1c_ovf   = wr_fire && (paddr == ADDR_STATUS) && pstrb[0] && pwdata[1];
    assign strb_mask    = {{8{pstrb[3]}}, {8{pstrb[2]}}, {8{pstrb[1]}}, {8{pstrb[0]}}};
    assign cfg_ctrl     = reg_ctrl;

    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            reg_ctrl  <= 8'h00;
            reg_ovf   <= 1'b0;
            reg_data  <= 32'h0;
            wait_done <= 1'b0;
        end else begin
            // Insert 1 wait state on ADDR_DATA; recover cleanly if psel drops
            if (need_wait)               wait_done <= 1'b1;
            else if (apb_fire || !psel)  wait_done <= 1'b0;

            // CTRL: ignore writes to reserved bits [3:2]
            if (wr_fire && (paddr == ADDR_CTRL) && pstrb[0]) begin
                reg_ctrl[1:0] <= pwdata[1:0];
                reg_ctrl[7:4] <= pwdata[7:4];
            end
            // DATA: byte-masked write using APB4 pstrb
            if (wr_fire && (paddr == ADDR_DATA))
                reg_data <= (reg_data & ~strb_mask) | (pwdata & strb_mask);
            // STATUS.ovf: HW set wins over simultaneous SW W1C
            if (hw_ovf_pulse)      reg_ovf <= 1'b1;
            else if (sw_w1c_ovf)   reg_ovf <= 1'b0;
        end
    end

    // Read mux: drive 0 outside valid completing reads
    always_comb begin
        prdata = 32'h0;
        if (rd_fire && !addr_invalid) begin
            case (paddr)
                ADDR_CTRL:   prdata = {24'h0, reg_ctrl};
                ADDR_STATUS: prdata = {30'h0, reg_ovf, hw_busy};
                ADDR_DATA:   prdata = reg_data;
                ADDR_ID:     prdata = SLAVE_ID;
                default:     prdata = 32'h0;
            endcase
        end
    end
endmodule
```

## Testbench (`tb_apb_slave_regs.sv`)

```systemverilog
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
```

## Key Takeaways

- Gate every register update, read-data decode, and pslverr assertion with the full completion term apb_fire = psel && penable && pready; gating only on psel && pwrite causes wait-stated writes to commit multiple times.
- Apply APB4 pstrb byte-masking only when pwrite=1 and ignore pstrb on reads; pair it with explicit reserved-bit masking so software cannot modify unimplemented fields.
- Give hardware event pulses priority over simultaneous software W1C writes on sticky status bits—otherwise an error pulse arriving on the exact W1C clock edge is silently lost.
- Reset wait-state tracking logic on both apb_fire and !psel so back-to-back transfers always start cleanly and aborted transfers cannot lock the slave in a wrong state.
- In self-checking testbenches, use 4-state inequality (cond !== 1'b1) rather than !cond so unexpected X/Z values fail loudly, and verify wait-state counts alongside read data and pslverr.

## Today's Interview Question

Your APB slave inserts variable wait states by holding pready low until a slower asynchronous clock domain completes a register access via a req/ack toggle handshake. (a) What breaks if an errant master drops psel mid-wait before pready asserts? (b) Why is it unsafe to assert pready directly from the synchronized ack without completing the full req-low/ack-low (or toggle) handshake before launching the next back-to-back transfer? (c) How would you prevent a stale ack from falsely completing the next APB transaction?

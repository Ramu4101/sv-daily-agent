`timescale 1ns/1ps
module tb_seq_det_101_moore;
    logic clk, rst_n, din, detected;
    logic [2:0] hist;
    int errors = 0, checks = 0;

    // 14-bit stream covering overlaps & false prefixes: 10101100110101
    localparam int N_BITS = 14;
    localparam logic [N_BITS-1:0] STIM = 14'b10_1011_0011_0101;

    seq_det_101_moore dut (
        .clk(clk), .rst_n(rst_n), .din(din), .detected(detected)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task apply_reset();
        rst_n = 1'b0; din = 1'b0; hist = 3'b000;
        repeat (2) @(posedge clk);
        #1; checks++;
        if (detected !== 1'b0) begin
            $error("FAIL: detected=%0b during reset", detected);
            errors++;
        end
        rst_n = 1'b1;
    endtask

    task step_and_check(input logic bit_in);
        logic exp;
        din = bit_in;
        hist = {hist[1:0], bit_in};
        exp = (hist == 3'b101);
        @(posedge clk);
        #1; checks++;
        if (detected !== exp) begin
            $error("FAIL hist=%03b (din=%0b): exp=%0b, got=%0b",
                   hist, bit_in, exp, detected);
            errors++;
        end
    endtask

    initial begin
        $dumpfile("tb_seq_det_101_moore.vcd");
        $dumpvars(0, tb_seq_det_101_moore);
        apply_reset();

        // Test 1: Directed overlapping sequence (MSB first)
        for (int i = N_BITS - 1; i >= 0; i--) begin
            step_and_check(STIM[i]);
            // Test 2: Confirm Moore output ignores mid-cycle din toggles
            if (detected === 1'b1) begin
                din = 1'b0; #1; checks++;
                if (detected !== 1'b1) begin
                    $error("FAIL: Moore violation when din=0"); errors++;
                end
                din = 1'b1; #1; checks++;
                if (detected !== 1'b1) begin
                    $error("FAIL: Moore violation when din=1"); errors++;
                end
            end
        end

        // Test 3: Mid-sequence reset must clear partial "10" prefix
        step_and_check(1'b1);
        step_and_check(1'b0);
        apply_reset();
        step_and_check(1'b1); // Must NOT detect "101"

        if (errors == 0)
            $display("PASS: All %0d checks passed!", checks);
        else
            $display("FAIL: %0d error(s) out of %0d checks.", errors, checks);
        $finish;
    end
endmodule

`timescale 1ns/1ps

module tb_rate_limit;

    parameter MAX_TOKENS    = 8;
    parameter REFILL_CYCLES = 100;

    reg  clk, rst_n;
    reg  request;
    wire allow;

    rate_limit #(.MAX_TOKENS(MAX_TOKENS), .REFILL_CYCLES(REFILL_CYCLES)) dut (
        .clk(clk), .rst_n(rst_n),
        .request(request), .allow(allow)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input exp_allow;
        begin
            test_num = test_num + 1;
            if (allow !== exp_allow) begin
                $display("FAIL test %0d: request=%b allow=%b(exp %b)",
                         test_num, request, allow, exp_allow);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    integer i;

    initial begin
        clk = 0; rst_n = 0; request = 0;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;

        // Test 1: no request, no allow
        request = 0; #1;
        check(1'b0);

        // Test 2: first request, should be allowed (8 tokens)
        request = 1; #1;
        check(1'b1);
        @(posedge clk); #1;

        // Tests 3-8: burst of 7 more requests (consuming tokens 7 down to 1)
        // After test 2's posedge, tokens = 7
        request = 1; #1; check(1'b1); @(posedge clk); #1;  // tokens -> 6
        request = 1; #1; check(1'b1); @(posedge clk); #1;  // tokens -> 5
        request = 1; #1; check(1'b1); @(posedge clk); #1;  // tokens -> 4
        request = 1; #1; check(1'b1); @(posedge clk); #1;  // tokens -> 3
        request = 1; #1; check(1'b1); @(posedge clk); #1;  // tokens -> 2
        request = 1; #1; check(1'b1); @(posedge clk); #1;  // tokens -> 1
        request = 1; #1; check(1'b1); @(posedge clk); #1;  // tokens -> 0

        // Test 10: no tokens left, request should be denied
        request = 1; #1;
        check(1'b0);
        @(posedge clk); #1;

        // Test 11: still denied
        request = 1; #1;
        check(1'b0);

        // Wait for refill: we need to wait until cycle_cnt reaches REFILL_CYCLES-1
        // We've used about 11 cycles so far. Wait remaining cycles for first refill.
        request = 0;
        for (i = 0; i < REFILL_CYCLES; i = i + 1) begin
            @(posedge clk); #1;
        end

        // Test 12: after refill, should have at least 1 token
        request = 1; #1;
        check(1'b1);
        @(posedge clk); #1;

        // Test 13: consumed the refilled token, should be denied again
        request = 1; #1;
        check(1'b0);

        // Summary
        $display("-----------------------------------");
        $display("Total: %0d  Pass: %0d  Fail: %0d", test_num, pass_count, fail_count);
        if (fail_count == 0)
            $display("ALL TESTS PASSED");
        else
            $display("SOME TESTS FAILED");
        $display("-----------------------------------");
        $finish;
    end

endmodule

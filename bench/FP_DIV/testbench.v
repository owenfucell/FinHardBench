`timescale 1ns/1ps

module tb_fp_div;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg                      clk, rst_n;
    reg  signed [WIDTH-1:0]  dividend, divisor;
    reg                      valid_in;
    wire signed [WIDTH-1:0]  quotient;
    wire                     valid_out;
    wire                     div_by_zero;

    fp_div #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .clk(clk), .rst_n(rst_n),
        .dividend(dividend), .divisor(divisor),
        .valid_in(valid_in),
        .quotient(quotient), .valid_out(valid_out),
        .div_by_zero(div_by_zero)
    );

    // Clock: 10ns period
    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    // Captured results
    reg signed [WIDTH-1:0] cap_quotient;
    reg                    cap_dbz;

    // Helper: drive one division and wait for result
    task do_div;
        input signed [WIDTH-1:0] a;
        input signed [WIDTH-1:0] b;
        begin
            @(posedge clk);
            dividend <= a;
            divisor  <= b;
            valid_in <= 1'b1;
            @(posedge clk);
            valid_in <= 1'b0;
            // Wait for valid_out — check after NBA settle
            @(posedge clk);
            while (!valid_out) begin
                @(posedge clk);
            end
            // Capture results right now (valid_out is high this cycle)
            cap_quotient = quotient;
            cap_dbz      = div_by_zero;
        end
    endtask

    task check_result;
        input signed [WIDTH-1:0] exp_q;
        input                    exp_dbz;
        input signed [WIDTH-1:0] tolerance;
        begin
            test_num = test_num + 1;
            if (exp_dbz) begin
                if (cap_dbz !== 1'b1) begin
                    $display("FAIL test %0d: expected div_by_zero=1, got %b", test_num, cap_dbz);
                    fail_count = fail_count + 1;
                end else begin
                    pass_count = pass_count + 1;
                end
            end else begin
                if (cap_dbz !== 1'b0) begin
                    $display("FAIL test %0d: unexpected div_by_zero=1", test_num);
                    fail_count = fail_count + 1;
                end else begin
                    reg signed [WIDTH-1:0] diff;
                    diff = cap_quotient - exp_q;
                    if (diff < 0) diff = -diff;
                    if (diff > tolerance) begin
                        $display("FAIL test %0d: q=%h (exp %h, diff=%0d, tol=%0d)",
                                 test_num, cap_quotient, exp_q, diff, tolerance);
                        fail_count = fail_count + 1;
                    end else begin
                        pass_count = pass_count + 1;
                    end
                end
            end
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; valid_in = 0;
        dividend = 0; divisor = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Test 1: 6.0 / 2.0 = 3.0
        do_div(24'sh000600, 24'sh000200);
        check_result(24'sh000300, 1'b0, 24'sh000001);

        // Test 2: -6.0 / 2.0 = -3.0
        do_div(24'shFFFA00, 24'sh000200);
        check_result(24'shFFFD00, 1'b0, 24'sh000001);

        // Test 3: 1.0 / 3.0 ~= 0.33203125 (0x55 = 85/256 = 0.332...)
        do_div(24'sh000100, 24'sh000300);
        check_result(24'sh000055, 1'b0, 24'sh000002);

        // Test 4: 0 / 5.0 = 0
        do_div(24'sh000000, 24'sh000500);
        check_result(24'sh000000, 1'b0, 24'sh000000);

        // Test 5: Divide by zero
        do_div(24'sh000100, 24'sh000000);
        check_result(24'sh000000, 1'b1, 24'sh000000);

        // Test 6: 10.5 / 0.5 = 21.0
        do_div(24'sh000A80, 24'sh000080);
        check_result(24'sh001500, 1'b0, 24'sh000001);

        // Test 7: -6.0 / -2.0 = 3.0
        do_div(24'shFFFA00, 24'shFFFE00);
        check_result(24'sh000300, 1'b0, 24'sh000001);

        // Test 8: 6.0 / -2.0 = -3.0
        do_div(24'sh000600, 24'shFFFE00);
        check_result(24'shFFFD00, 1'b0, 24'sh000001);

        // Test 9: 1.0 / 1.0 = 1.0
        do_div(24'sh000100, 24'sh000100);
        check_result(24'sh000100, 1'b0, 24'sh000000);

        // Test 10: 100.0 / 4.0 = 25.0
        do_div(24'sh006400, 24'sh000400);
        check_result(24'sh001900, 1'b0, 24'sh000001);

        // Test 11: 7.0 / 2.0 = 3.5
        do_div(24'sh000700, 24'sh000200);
        check_result(24'sh000380, 1'b0, 24'sh000001);

        // Test 12: -1.0 / 3.0 ~= -0.332
        do_div(24'shFFFF00, 24'sh000300);
        check_result(24'shFFFFAB, 1'b0, 24'sh000002);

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

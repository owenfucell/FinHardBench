`timescale 1ns/1ps

module tb_fp_add;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg  signed [WIDTH-1:0] a, b;
    wire signed [WIDTH-1:0] sum;
    wire                    overflow;

    fp_add #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .a(a), .b(b), .sum(sum), .overflow(overflow)
    );

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    localparam signed [WIDTH-1:0] MAX_POS = {1'b0, {(WIDTH-1){1'b1}}};
    localparam signed [WIDTH-1:0] MIN_NEG = {1'b1, {(WIDTH-1){1'b0}}};

    task check;
        input signed [WIDTH-1:0] exp_sum;
        input                    exp_ovf;
        begin
            test_num = test_num + 1;
            if (sum !== exp_sum || overflow !== exp_ovf) begin
                $display("FAIL test %0d: a=%h b=%h -> sum=%h(exp %h) ovf=%b(exp %b)",
                         test_num, a, b, sum, exp_sum, overflow, exp_ovf);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    initial begin
        // Test 1: Simple positive addition
        a = 24'sh007F80; b = 24'sh007F80; #10;
        check(24'sh00FF00, 1'b0);

        // Test 2: Zero + zero
        a = 24'sh000000; b = 24'sh000000; #10;
        check(24'sh000000, 1'b0);

        // Test 3: Positive + negative (no overflow)
        a = 24'sh010000; b = 24'shFF0000; #10;  // 256.0 + (-256.0) = 0
        check(24'sh000000, 1'b0);

        // Test 4: Small negative + small negative
        a = 24'shFFFF00; b = 24'shFFFF00; #10;  // -1.0 + -1.0 = -2.0
        check(24'shFFFE00, 1'b0);

        // Test 5: Positive overflow → saturate to MAX
        a = 24'sh7FFF00; b = 24'sh000100; #10;
        check(MAX_POS, 1'b1);

        // Test 6: Large positive overflow
        a = 24'sh7FFFFF; b = 24'sh7FFFFF; #10;
        check(MAX_POS, 1'b1);

        // Test 7: Negative overflow → saturate to MIN
        a = 24'sh800000; b = 24'shFFFF00; #10;
        check(MIN_NEG, 1'b1);

        // Test 8: Large negative overflow
        a = 24'sh800000; b = 24'sh800000; #10;
        check(MIN_NEG, 1'b1);

        // Test 9: Max positive + zero
        a = MAX_POS; b = 24'sh000000; #10;
        check(MAX_POS, 1'b0);

        // Test 10: Min negative + zero
        a = MIN_NEG; b = 24'sh000000; #10;
        check(MIN_NEG, 1'b0);

        // Test 11: Opposite extremes cancel
        a = 24'sh400000; b = 24'shC00000; #10;  // large pos + large neg = 0
        check(24'sh000000, 1'b0);

        // Test 12: Small fractional values
        a = 24'sh000001; b = 24'sh000001; #10;  // smallest positive + smallest positive
        check(24'sh000002, 1'b0);

        // Test 13: -1 + 1 = 0
        a = 24'shFFFF00; b = 24'sh000100; #10;
        check(24'sh000000, 1'b0);

        // Test 14: Just below positive overflow
        a = 24'sh7FFE00; b = 24'sh000100; #10;
        check(24'sh7FFF00, 1'b0);

        // Test 15: Just above negative overflow threshold
        a = 24'sh800100; b = 24'shFFFF00; #10;
        check(24'sh800000, 1'b0);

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

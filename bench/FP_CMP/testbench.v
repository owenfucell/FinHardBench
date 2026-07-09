`timescale 1ns/1ps

module tb_fp_cmp;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg  signed [WIDTH-1:0] a, b, epsilon;
    wire                    gt, lt, eq;

    fp_cmp #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .a(a), .b(b), .epsilon(epsilon),
        .gt(gt), .lt(lt), .eq(eq)
    );

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input exp_gt, exp_lt, exp_eq;
        begin
            test_num = test_num + 1;
            if (gt !== exp_gt || lt !== exp_lt || eq !== exp_eq) begin
                $display("FAIL test %0d: a=%h b=%h eps=%h -> gt=%b(exp %b) lt=%b(exp %b) eq=%b(exp %b)",
                         test_num, a, b, epsilon, gt, exp_gt, lt, exp_lt, eq, exp_eq);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    initial begin
        // Test 1: Equal values, zero epsilon -> eq
        a = 24'sh000300; b = 24'sh000300; epsilon = 24'sh000000; #10;
        check(1'b0, 1'b0, 1'b1);

        // Test 2: a > b, zero epsilon -> gt
        a = 24'sh000400; b = 24'sh000300; epsilon = 24'sh000000; #10;
        check(1'b1, 1'b0, 1'b0);

        // Test 3: a < b, zero epsilon -> lt
        a = 24'sh000300; b = 24'sh000400; epsilon = 24'sh000000; #10;
        check(1'b0, 1'b1, 1'b0);

        // Test 4: a slightly > b, within epsilon -> eq
        // a=3.5, b=3.0, epsilon=1.0 -> |0.5| <= 1.0 -> eq
        a = 24'sh000380; b = 24'sh000300; epsilon = 24'sh000100; #10;
        check(1'b0, 1'b0, 1'b1);

        // Test 5: a slightly < b, within epsilon -> eq
        // a=3.0, b=3.5, epsilon=1.0 -> |−0.5| <= 1.0 -> eq
        a = 24'sh000300; b = 24'sh000380; epsilon = 24'sh000100; #10;
        check(1'b0, 1'b0, 1'b1);

        // Test 6: a clearly > b + epsilon -> gt
        // a=5.0, b=3.0, epsilon=0.5 -> diff=2.0 > 0.5 -> gt
        a = 24'sh000500; b = 24'sh000300; epsilon = 24'sh000080; #10;
        check(1'b1, 1'b0, 1'b0);

        // Test 7: a clearly < b - epsilon -> lt
        // a=1.0, b=5.0, epsilon=0.5 -> diff=-4.0 < -0.5 -> lt
        a = 24'sh000100; b = 24'sh000500; epsilon = 24'sh000080; #10;
        check(1'b0, 1'b1, 1'b0);

        // Test 8: Negative values, equal
        // a=-3.0, b=-3.0, epsilon=0 -> eq
        a = 24'shFFFD00; b = 24'shFFFD00; epsilon = 24'sh000000; #10;
        check(1'b0, 1'b0, 1'b1);

        // Test 9: Negative values, a > b
        // a=-1.0, b=-3.0, epsilon=0 -> diff=2.0 > 0 -> gt
        a = 24'shFFFF00; b = 24'shFFFD00; epsilon = 24'sh000000; #10;
        check(1'b1, 1'b0, 1'b0);

        // Test 10: Negative values, a < b
        // a=-5.0, b=-2.0, epsilon=0 -> diff=-3.0 < 0 -> lt
        a = 24'shFFFB00; b = 24'shFFFE00; epsilon = 24'sh000000; #10;
        check(1'b0, 1'b1, 1'b0);

        // Test 11: Exact boundary, diff == epsilon -> eq
        // a=4.0, b=3.0, epsilon=1.0 -> |1.0| <= 1.0 -> eq
        a = 24'sh000400; b = 24'sh000300; epsilon = 24'sh000100; #10;
        check(1'b0, 1'b0, 1'b1);

        // Test 12: Exact boundary negative, diff == -epsilon -> eq
        // a=3.0, b=4.0, epsilon=1.0 -> |-1.0| <= 1.0 -> eq
        a = 24'sh000300; b = 24'sh000400; epsilon = 24'sh000100; #10;
        check(1'b0, 1'b0, 1'b1);

        // Test 13: Just beyond epsilon -> gt
        // a=4.00390625 (0x401), b=3.0, epsilon=1.0 -> diff=1.00390625 > 1.0 -> gt
        a = 24'sh000401; b = 24'sh000300; epsilon = 24'sh000100; #10;
        check(1'b1, 1'b0, 1'b0);

        // Test 14: Just beyond epsilon negative -> lt
        // a=2.99609375 (0x2FF), b=4.0, epsilon=1.0 -> diff=-1.00390625 < -1.0 -> lt
        a = 24'sh0002FF; b = 24'sh000400; epsilon = 24'sh000100; #10;
        check(1'b0, 1'b1, 1'b0);

        // Test 15: Zero vs zero
        a = 24'sh000000; b = 24'sh000000; epsilon = 24'sh000000; #10;
        check(1'b0, 1'b0, 1'b1);

        // Test 16: Mixed sign within epsilon
        // a=0.25, b=-0.25, epsilon=1.0 -> |0.5| <= 1.0 -> eq
        a = 24'sh000040; b = 24'shFFFFC0; epsilon = 24'sh000100; #10;
        check(1'b0, 1'b0, 1'b1);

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

`timescale 1ns/1ps

module tb_fp_mul;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg  signed [WIDTH-1:0] a, b;
    wire signed [WIDTH-1:0] product;
    wire                    overflow;

    fp_mul #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .a(a), .b(b), .product(product), .overflow(overflow)
    );

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    localparam signed [WIDTH-1:0] MAX_POS = {1'b0, {(WIDTH-1){1'b1}}};
    localparam signed [WIDTH-1:0] MIN_NEG = {1'b1, {(WIDTH-1){1'b0}}};

    task check;
        input signed [WIDTH-1:0] exp_prod;
        input                    exp_ovf;
        begin
            test_num = test_num + 1;
            if (product !== exp_prod || overflow !== exp_ovf) begin
                $display("FAIL test %0d: a=%h b=%h -> prod=%h(exp %h) ovf=%b(exp %b)",
                         test_num, a, b, product, exp_prod, overflow, exp_ovf);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    initial begin
        // Test 1: 1.0 * 1.0 = 1.0
        a = 24'sh000100; b = 24'sh000100; #10;
        check(24'sh000100, 1'b0);

        // Test 2: 2.0 * 3.0 = 6.0
        a = 24'sh000200; b = 24'sh000300; #10;
        check(24'sh000600, 1'b0);

        // Test 3: -1.0 * 1.0 = -1.0
        a = 24'shFFFF00; b = 24'sh000100; #10;
        check(24'shFFFF00, 1'b0);

        // Test 4: -1.0 * -1.0 = 1.0
        a = 24'shFFFF00; b = 24'shFFFF00; #10;
        check(24'sh000100, 1'b0);

        // Test 5: 0 * anything = 0
        a = 24'sh000000; b = 24'sh7FFFFF; #10;
        check(24'sh000000, 1'b0);

        // Test 6: 1.5 * 2.0 = 3.0
        a = 24'sh000180; b = 24'sh000200; #10;
        check(24'sh000300, 1'b0);

        // Test 7: 0.5 * 0.5 = 0.25
        a = 24'sh000080; b = 24'sh000080; #10;
        check(24'sh000040, 1'b0);

        // Test 8: Large positive * positive → overflow
        a = 24'sh400000; b = 24'sh000400; #10;  // 16384.0 * 4.0 = 65536.0 (overflows)
        check(MAX_POS, 1'b1);

        // Test 9: Large positive * large negative → negative overflow
        a = 24'sh400000; b = 24'shFFFC00; #10;  // 16384.0 * -4.0
        check(MIN_NEG, 1'b1);

        // Test 10: 10.5 * 3.0 = 31.5
        a = 24'sh000A80; b = 24'sh000300; #10;
        check(24'sh001F80, 1'b0);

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

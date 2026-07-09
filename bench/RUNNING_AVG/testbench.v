`timescale 1ns/1ps

module tb_running_avg;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg                      clk, rst_n;
    reg  signed [WIDTH-1:0]  value_in;
    reg                      valid_in;
    wire signed [WIDTH-1:0]  avg_out;
    wire [15:0]              sample_count;
    wire                     valid_out;

    running_avg #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .clk(clk), .rst_n(rst_n),
        .value_in(value_in), .valid_in(valid_in),
        .avg_out(avg_out), .sample_count(sample_count),
        .valid_out(valid_out)
    );

    // Clock: 10ns period
    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    // Captured results
    reg signed [WIDTH-1:0] cap_avg;
    reg [15:0]             cap_sc;

    // Helper: drive one value and wait for valid_out
    task do_avg;
        input signed [WIDTH-1:0] v;
        begin
            @(posedge clk);
            value_in = v;
            valid_in = 1'b1;
            @(posedge clk);
            valid_in = 1'b0;
            // Wait for valid_out
            @(posedge clk);
            while (!valid_out) begin
                @(posedge clk);
            end
            cap_avg = avg_out;
            cap_sc  = sample_count;
        end
    endtask

    task check_result;
        input signed [WIDTH-1:0] exp_avg;
        input [15:0]             exp_sc;
        input signed [WIDTH-1:0] tolerance;
        begin
            test_num = test_num + 1;
            if (cap_sc !== exp_sc) begin
                $display("FAIL test %0d: sample_count=%0d (exp %0d)", test_num, cap_sc, exp_sc);
                fail_count = fail_count + 1;
            end else begin
                reg signed [WIDTH-1:0] diff;
                diff = cap_avg - exp_avg;
                if (diff < 0) diff = -diff;
                if (diff > tolerance) begin
                    $display("FAIL test %0d: avg=%h (exp %h, diff=%0d, tol=%0d) sc=%0d",
                             test_num, cap_avg, exp_avg, diff, tolerance, cap_sc);
                    fail_count = fail_count + 1;
                end else begin
                    pass_count = pass_count + 1;
                end
            end
        end
    endtask

    // Q15.8 encoding: value * 256
    // 100.0  = 25600 = 24'sh006400
    // 102.0  = 26112 = 24'sh006600
    // 99.0   = 25344 = 24'sh006300
    // 50.0   = 12800 = 24'sh003200
    // -10.0  = -2560 = 24'shFFF600
    // 101.0  = 25856 = 24'sh006500
    // Averages:
    // (100+102)/2 = 101.0 = 25856
    // (100+102+99)/3 = 100.333... = 25685.33 ~ 25685 (truncated)
    // 50/1 = 50
    // (50 + (-10))/2 = 20.0 = 5120 = 24'sh001400
    // (100+100+100+100)/4 = 100.0

    initial begin
        clk = 0; rst_n = 0; valid_in = 0;
        value_in = 0;

        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Test 1: Single value -> avg = that value
        // value = 100.0, avg = 100.0, count = 1
        do_avg(24'sh006400);
        check_result(24'sh006400, 16'd1, 24'sh000001);

        // Test 2: Two values -> avg = (100+102)/2 = 101.0
        // value = 102.0, sum = 202.0, avg = 101.0 = 25856
        do_avg(24'sh006600);
        check_result(24'sh006500, 16'd2, 24'sh000001);

        // Test 3: Three values -> avg = (100+102+99)/3 = 100.333...
        // sum = 301.0, avg = 100.333... = 25685.33 -> 25685 (truncated) = 0x6445
        do_avg(24'sh006300);
        check_result(24'sh006455, 16'd3, 24'sh000002);

        // Test 4: Four values -> avg = (100+102+99+99)/4 = 100.0
        // sum = 400.0, avg = 100.0
        do_avg(24'sh006300);
        check_result(24'sh006400, 16'd4, 24'sh000001);

        // Test 5: Reset test
        @(posedge clk);
        rst_n = 0;
        @(posedge clk);
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Test 6: After reset, feed single value 50.0
        do_avg(24'sh003200);
        check_result(24'sh003200, 16'd1, 24'sh000001);

        // Test 7: Negative values -- feed -10.0
        // sum = 50 + (-10) = 40.0, avg = 20.0 = 5120
        do_avg(24'shFFF600);
        check_result(24'sh001400, 16'd2, 24'sh000001);

        // Test 8: All same values after reset
        @(posedge clk);
        rst_n = 0;
        @(posedge clk);
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        do_avg(24'sh006400);  // 100.0
        check_result(24'sh006400, 16'd1, 24'sh000001);

        do_avg(24'sh006400);  // 100.0 again
        check_result(24'sh006400, 16'd2, 24'sh000001);

        do_avg(24'sh006400);  // 100.0 again
        check_result(24'sh006400, 16'd3, 24'sh000001);

        do_avg(24'sh006400);  // 100.0 again
        check_result(24'sh006400, 16'd4, 24'sh000001);

        // Test 9: All negative values after reset
        @(posedge clk);
        rst_n = 0;
        @(posedge clk);
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // -5.0 = -1280 = 24'shFFFB00
        do_avg(24'shFFFB00);
        check_result(24'shFFFB00, 16'd1, 24'sh000001);

        // -3.0 = -768 = 24'shFFFD00
        // sum = -8.0, avg = -4.0 = -1024 = 24'shFFFC00
        do_avg(24'shFFFD00);
        check_result(24'shFFFC00, 16'd2, 24'sh000001);

        // -1.0 = -256 = 24'shFFFF00
        // sum = -9.0, avg = -3.0 = -768 = 24'shFFFD00
        do_avg(24'shFFFF00);
        check_result(24'shFFFD00, 16'd3, 24'sh000001);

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

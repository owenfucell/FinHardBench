`timescale 1ns/1ps

module tb_macd;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg                     clk, rst_n;
    reg  signed [WIDTH-1:0] price_in;
    reg                     valid_in;
    wire signed [WIDTH-1:0] macd_line, signal_line, histogram;
    wire                    valid_out;

    macd #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .clk(clk), .rst_n(rst_n),
        .price_in(price_in), .valid_in(valid_in),
        .macd_line(macd_line), .signal_line(signal_line),
        .histogram(histogram), .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task feed;
        input signed [WIDTH-1:0] p;
        begin
            @(negedge clk);
            price_in = p;
            valid_in = 1;
            @(negedge clk);
            valid_in = 0;
            @(negedge clk);
        end
    endtask

    task check_valid;
        input exp_valid;
        begin
            test_num = test_num + 1;
            if (valid_out !== exp_valid) begin
                $display("FAIL test %0d: valid_out=%b(exp %b)", test_num, valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Check that histogram = macd_line - signal_line (structural consistency)
    task check_histogram_consistency;
        begin
            test_num = test_num + 1;
            if (valid_out && (histogram !== macd_line - signal_line)) begin
                $display("FAIL test %0d: histogram=%h != macd-signal=%h",
                         test_num, histogram, macd_line - signal_line);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Check sign of MACD line
    task check_macd_sign;
        input expected_positive;
        begin
            test_num = test_num + 1;
            if (!valid_out) begin
                $display("FAIL test %0d: valid_out=0, cannot check sign", test_num);
                fail_count = fail_count + 1;
            end else if (expected_positive && macd_line[WIDTH-1]) begin
                $display("FAIL test %0d: macd_line=%h expected positive", test_num, macd_line);
                fail_count = fail_count + 1;
            end else if (!expected_positive && !macd_line[WIDTH-1] && macd_line != 0) begin
                $display("FAIL test %0d: macd_line=%h expected negative or zero", test_num, macd_line);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    integer i;

    initial begin
        clk = 0; rst_n = 0; valid_in = 0; price_in = 0;
        @(negedge clk); @(negedge clk);
        rst_n = 1;
        @(negedge clk);

        // ======== Test 1: valid_out should be 0 initially ========
        check_valid(1'b0);

        // ======== Feed rising prices to get MACD positive ========
        // Feed 35 rising prices (enough for slow EMA + signal EMA to initialize)
        // Prices: 100, 102, 104, ..., 168
        for (i = 0; i < 35; i = i + 1) begin
            feed($signed((100 + i * 2) << FRAC));
        end

        // After 35 samples, valid_out should be 1
        // (both EMAs init on sample 1, signal EMA needs 1+ more sample via registered macd)
        // Check valid_out
        test_num = test_num + 1;
        if (valid_out !== 1'b1) begin
            $display("FAIL test %0d: valid_out should be 1 after 35 samples, got %b", test_num, valid_out);
            fail_count = fail_count + 1;
        end else begin
            $display("  test %0d: valid_out=1 after 35 samples OK", test_num);
            pass_count = pass_count + 1;
        end

        // For rising prices, fast EMA reacts quicker → MACD line should be positive
        check_macd_sign(1'b1);  // expect positive

        // Check histogram consistency
        check_histogram_consistency();

        // Print actual values for reference
        $display("  After rising: macd=%h signal=%h hist=%h",
                 macd_line, signal_line, histogram);

        // ======== Feed falling prices to flip MACD negative ========
        // Drop prices sharply
        for (i = 0; i < 30; i = i + 1) begin
            feed($signed((168 - i * 4) << FRAC));
        end

        // For falling prices, fast EMA drops faster → MACD line should be negative
        check_macd_sign(1'b0);  // expect negative

        check_histogram_consistency();

        $display("  After falling: macd=%h signal=%h hist=%h",
                 macd_line, signal_line, histogram);

        // ======== Test: flat prices → MACD converges to 0 ========
        // Feed many flat prices
        for (i = 0; i < 50; i = i + 1) begin
            feed($signed(150 << FRAC));
        end

        // MACD should be near zero (fast and slow converge)
        test_num = test_num + 1;
        // Check absolute value of macd_line is small (< 2.0 in Q15.8 = 512)
        if (valid_out && (macd_line > 24'sh000200 || macd_line < -24'sh000200)) begin
            $display("FAIL test %0d: macd_line=%h should be near zero for flat prices", test_num, macd_line);
            fail_count = fail_count + 1;
        end else begin
            $display("  test %0d: flat price MACD=%.2f near zero OK", test_num,
                     $signed(macd_line) / 256.0);
            pass_count = pass_count + 1;
        end

        check_histogram_consistency();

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

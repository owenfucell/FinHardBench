`timescale 1ns/1ps

module tb_rsi;

    parameter WIDTH  = 24;
    parameter FRAC   = 8;
    parameter PERIOD = 14;

    reg                     clk, rst_n;
    reg  signed [WIDTH-1:0] price_in;
    reg                     valid_in;
    wire [WIDTH-1:0]        rsi_out;
    wire                    valid_out;

    rsi #(.WIDTH(WIDTH), .FRAC(FRAC), .PERIOD(PERIOD)) dut (
        .clk(clk), .rst_n(rst_n),
        .price_in(price_in), .valid_in(valid_in),
        .rsi_out(rsi_out), .valid_out(valid_out)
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

    // Q15.8 value of 100.0
    localparam [WIDTH-1:0] HUNDRED_FP = 100 << FRAC;  // 25600
    // Q15.8 value of 70.0
    localparam [WIDTH-1:0] SEVENTY_FP = 70 << FRAC;   // 17920
    // Q15.8 value of 30.0
    localparam [WIDTH-1:0] THIRTY_FP  = 30 << FRAC;   // 7680
    // Q15.8 value of 40.0
    localparam [WIDTH-1:0] FORTY_FP   = 40 << FRAC;
    // Q15.8 value of 60.0
    localparam [WIDTH-1:0] SIXTY_FP   = 60 << FRAC;

    // RSI output in real: rsi_out / 256
    // Check if RSI is in range [lo, hi] (both in Q15.8)
    task check_range;
        input [WIDTH-1:0] lo;
        input [WIDTH-1:0] hi;
        input             exp_valid;
        begin
            test_num = test_num + 1;
            if (valid_out !== exp_valid) begin
                $display("FAIL test %0d: valid_out=%b(exp %b)", test_num, valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else if (exp_valid && (rsi_out < lo || rsi_out > hi)) begin
                $display("FAIL test %0d: rsi_out=%0d (%.1f) not in [%0d..%0d] ([%.1f..%.1f])",
                         test_num, rsi_out, rsi_out / 256.0, lo, hi, lo / 256.0, hi / 256.0);
                fail_count = fail_count + 1;
            end else begin
                if (exp_valid)
                    $display("  test %0d: RSI=%.2f  OK (range [%.1f..%.1f])",
                             test_num, rsi_out / 256.0, lo / 256.0, hi / 256.0);
                pass_count = pass_count + 1;
            end
        end
    endtask

    integer i;

    // Helper: convert integer to Q15.8
    // value_fp = value * 256

    initial begin
        clk = 0; rst_n = 0; valid_in = 0; price_in = 0;
        @(negedge clk); @(negedge clk);
        rst_n = 1;
        @(negedge clk);

        // ======== Test 1: Steadily rising prices → RSI > 70 ========
        // Start at 100, increase by 10 each step
        // 15 samples needed (1 init + 14 deltas)
        for (i = 0; i < 15; i = i + 1) begin
            feed((100 + i * 10) << FRAC);
        end

        // All gains, no losses → RSI should be 100 (or very close)
        check_range(SEVENTY_FP, HUNDRED_FP, 1'b1);

        // Feed a few more rising prices to confirm stability
        for (i = 0; i < 5; i = i + 1) begin
            feed((250 + i * 10) << FRAC);
        end
        check_range(SEVENTY_FP, HUNDRED_FP, 1'b1);

        // ======== Test 2: Steadily falling prices → RSI < 30 ========
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        // Start at 500, decrease by 10 each step
        for (i = 0; i < 15; i = i + 1) begin
            feed((500 - i * 10) << FRAC);
        end

        // All losses, no gains → RSI should be 0 (or very close)
        check_range(0, THIRTY_FP, 1'b1);

        // ======== Test 3: Mixed prices → RSI around 40-60 ========
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        // Alternating up/down pattern with similar magnitude
        // 200, 210, 200, 210, 200, 210, 200, 210, 200, 210, 200, 210, 200, 210, 200
        for (i = 0; i < 15; i = i + 1) begin
            if (i % 2 == 0)
                feed(200 << FRAC);
            else
                feed(210 << FRAC);
        end

        // Roughly equal gains and losses → RSI near 50
        check_range(FORTY_FP, SIXTY_FP, 1'b1);

        // ======== Test 4: valid_out should be 0 before enough samples ========
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        // Feed only 10 samples (need PERIOD+1 = 15)
        for (i = 0; i < 10; i = i + 1) begin
            feed((100 + i * 5) << FRAC);
        end
        check_range(0, HUNDRED_FP, 1'b0);  // not valid yet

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

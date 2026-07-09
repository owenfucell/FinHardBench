`timescale 1ns/1ps

module tb_ema;

    parameter WIDTH      = 24;
    parameter FRAC       = 8;
    parameter ALPHA_FRAC = 8;

    reg                       clk, rst_n;
    reg  signed [WIDTH-1:0]   price_in;
    reg  [ALPHA_FRAC-1:0]     alpha;
    reg                       valid_in;
    wire signed [WIDTH-1:0]   ema_out;
    wire                      valid_out;

    ema #(.WIDTH(WIDTH), .FRAC(FRAC), .ALPHA_FRAC(ALPHA_FRAC)) dut (
        .clk(clk), .rst_n(rst_n),
        .price_in(price_in), .alpha(alpha),
        .valid_in(valid_in),
        .ema_out(ema_out), .valid_out(valid_out)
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

    task check;
        input signed [WIDTH-1:0] exp_ema;
        input                    exp_valid;
        input integer            tolerance;
        begin
            test_num = test_num + 1;
            if (valid_out !== exp_valid) begin
                $display("FAIL test %0d: valid_out=%b(exp %b)", test_num, valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else if (exp_valid && (ema_out > exp_ema + tolerance || ema_out < exp_ema - tolerance)) begin
                $display("FAIL test %0d: ema_out=%h(exp %h, tol=%0d)", test_num, ema_out, exp_ema, tolerance);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Alpha = 0.25 -> 64 in Q0.8
    // (1-alpha) = 0.75 -> 192 in Q0.8
    //
    // Manual calc with Q15.8 (values * 256):
    // Price sequence: 100, 200, 150, 300, 250
    //   FP: 25600, 51200, 38400, 76800, 64000
    //
    // EMA[0] = 100.0                    -> 25600
    // EMA[1] = 0.25*200 + 0.75*100 = 125.0  -> 32000
    // EMA[2] = 0.25*150 + 0.75*125 = 131.25 -> 33600
    // EMA[3] = 0.25*300 + 0.75*131.25 = 173.4375 -> 44400
    // EMA[4] = 0.25*250 + 0.75*173.4375 = 192.578125 -> 49300 (approx)

    initial begin
        clk = 0; rst_n = 0; valid_in = 0; price_in = 0;
        alpha = 8'd64;  // 0.25 in Q0.8
        @(negedge clk); @(negedge clk);
        rst_n = 1;
        @(negedge clk);

        // Before any sample, valid_out should be 0
        check(0, 1'b0, 0);

        // Sample 1: 100.0 (initializes EMA)
        feed(24'sh006400);   // 100 * 256 = 25600
        check(24'sh006400, 1'b1, 0);  // EMA = 100.0 exactly

        // Sample 2: 200.0
        // EMA = 0.25*200 + 0.75*100 = 125.0 -> 32000 = 0x7D00
        feed(24'sh00C800);   // 200 * 256
        check(24'sh007D00, 1'b1, 2);

        // Sample 3: 150.0
        // EMA = 0.25*150 + 0.75*125 = 131.25 -> 33600 = 0x8340
        feed(24'sh009600);   // 150 * 256
        check(24'sh008340, 1'b1, 2);

        // Sample 4: 300.0
        // EMA = 0.25*300 + 0.75*131.25 = 173.4375 -> 44400 = 0xAD70 (approx)
        feed(24'sh012C00);   // 300 * 256
        // 173.4375 * 256 = 44400
        check(24'sh00AD70, 1'b1, 4);

        // Sample 5: 250.0
        // EMA = 0.25*250 + 0.75*173.4375 ≈ 192.578
        // 192.578 * 256 ≈ 49300 = 0xC094 (approx)
        feed(24'sh00FA00);   // 250 * 256
        check(24'sh00C094, 1'b1, 8);

        // Test with alpha=0.5 (128 in Q0.8) — should converge faster
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);
        alpha = 8'd128;  // 0.5

        feed(24'sh006400);  // 100
        check(24'sh006400, 1'b1, 0);  // initialized to 100

        feed(24'sh012C00);  // 300
        // EMA = 0.5*300 + 0.5*100 = 200 -> 51200 = 0xC800
        check(24'sh00C800, 1'b1, 2);

        feed(24'sh012C00);  // 300
        // EMA = 0.5*300 + 0.5*200 = 250 -> 64000 = 0xFA00
        check(24'sh00FA00, 1'b1, 2);

        // Test: negative prices
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);
        alpha = 8'd64;  // 0.25

        feed(-24'sh006400);  // -100
        check(-24'sh006400, 1'b1, 0);  // initialized to -100

        feed(24'sh012C00);  // 300
        // EMA = 0.25*300 + 0.75*(-100) = 75 - 75 = 0.0 -> 0
        check(24'sh000000, 1'b1, 2);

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

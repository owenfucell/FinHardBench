`timescale 1ns/1ps

module tb_sma;

    parameter WIDTH  = 24;
    parameter FRAC   = 8;
    parameter WINDOW = 8;

    reg              clk, rst_n;
    reg  [WIDTH-1:0] price_in;
    reg              valid_in;
    wire [WIDTH-1:0] avg_out;
    wire             valid_out;

    sma #(.WIDTH(WIDTH), .FRAC(FRAC), .WINDOW(WINDOW)) dut (
        .clk(clk), .rst_n(rst_n),
        .price_in(price_in), .valid_in(valid_in),
        .avg_out(avg_out), .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    // Feed a price: drive valid_in for one cycle, then wait for output to settle
    task feed;
        input [WIDTH-1:0] p;
        begin
            @(negedge clk);
            price_in = p;
            valid_in = 1;
            @(negedge clk);
            valid_in = 0;
            @(negedge clk);  // one more cycle for output to settle
        end
    endtask

    task check;
        input [WIDTH-1:0] exp_avg;
        input             exp_valid;
        begin
            test_num = test_num + 1;
            if (exp_valid && (avg_out !== exp_avg || valid_out !== exp_valid)) begin
                $display("FAIL test %0d: avg_out=%h(exp %h) valid_out=%b(exp %b)",
                         test_num, avg_out, exp_avg, valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else if (!exp_valid && valid_out !== exp_valid) begin
                $display("FAIL test %0d: valid_out=%b(exp %b)",
                         test_num, valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; valid_in = 0; price_in = 0;
        @(negedge clk); @(negedge clk);
        rst_n = 1;
        @(negedge clk);

        // Feed sequence: 100, 200, 150, 300, 250, 175, 225, 350
        // In Q15.8: value * 256
        // 100 -> 0x006400, 200 -> 0x00C800, 150 -> 0x009600, 300 -> 0x012C00
        // 250 -> 0x00FA00, 175 -> 0x00AF00, 225 -> 0x00E100, 350 -> 0x015E00

        // After 1 sample, valid_out should be 0
        feed(24'h006400);  // 100
        check(24'h000000, 1'b0);

        // Feed samples 2-7
        feed(24'h00C800);  // 200
        check(24'h000000, 1'b0);

        feed(24'h009600);  // 150
        feed(24'h012C00);  // 300
        feed(24'h00FA00);  // 250
        feed(24'h00AF00);  // 175
        feed(24'h00E100);  // 225

        // After 7 samples, valid_out should still be 0
        check(24'h000000, 1'b0);

        // 8th sample: 350
        feed(24'h015E00);

        // Sum = (100+200+150+300+250+175+225+350) = 1750
        // Average = 1750/8 = 218.75
        // 218.75 * 256 = 56000 = 0x00DAC0
        check(24'h00DAC0, 1'b1);

        // 9th sample: 400 (replaces oldest = 100)
        // New sum = 1750 - 100 + 400 = 2050, avg = 256.25
        // 256.25 * 256 = 65600 = 0x010040
        feed(24'h019000);  // 400 * 256 = 102400 = 0x19000
        check(24'h010040, 1'b1);

        // 10th sample: 50 (replaces 200)
        // New sum = 2050 - 200 + 50 = 1900, avg = 237.5
        // 237.5 * 256 = 60800 = 0x00ED80
        feed(24'h003200);  // 50 * 256 = 12800 = 0x3200
        check(24'h00ED80, 1'b1);

        // Reset and test with all same values (500)
        // 500 * 256 = 128000 = 0x01F400
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        feed(24'h01F400); feed(24'h01F400); feed(24'h01F400); feed(24'h01F400);
        feed(24'h01F400); feed(24'h01F400); feed(24'h01F400); feed(24'h01F400);
        check(24'h01F400, 1'b1);  // avg = 500.0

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

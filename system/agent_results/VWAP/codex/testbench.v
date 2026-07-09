`timescale 1ns/1ps

module tb_vwap;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg              clk, rst_n;
    reg  [WIDTH-1:0] price_in, volume_in;
    reg              valid_in;
    wire [WIDTH-1:0] vwap_out;
    wire             valid_out;

    vwap #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .clk(clk), .rst_n(rst_n),
        .price_in(price_in), .volume_in(volume_in),
        .valid_in(valid_in),
        .vwap_out(vwap_out), .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task feed;
        input [WIDTH-1:0] p;
        input [WIDTH-1:0] v;
        begin
            @(negedge clk);
            price_in  = p;
            volume_in = v;
            valid_in  = 1;
            @(negedge clk);
            valid_in = 0;
            @(negedge clk);
        end
    endtask

    task check;
        input [WIDTH-1:0] exp_vwap;
        input             exp_valid;
        input integer     tolerance;
        begin
            test_num = test_num + 1;
            if (valid_out !== exp_valid) begin
                $display("FAIL test %0d: valid_out=%b(exp %b)", test_num, valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else if (exp_valid && (vwap_out > exp_vwap + tolerance || vwap_out < exp_vwap - tolerance)) begin
                $display("FAIL test %0d: vwap_out=%h(exp %h, tol=%0d)", test_num, vwap_out, exp_vwap, tolerance);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Q15.8: value * 256
    // Price 100 -> 0x6400, Volume 1000 -> 0x0F_A000 (wait, 1000*256=256000=0x3E800)
    // Let's use smaller volumes to stay in 24 bits
    // Price 100 -> 25600 (0x6400)
    // Volume 10 -> 2560 (0xA00)
    // Volume 20 -> 5120 (0x1400)
    // Volume 30 -> 7680 (0x1E00)

    initial begin
        clk = 0; rst_n = 0; valid_in = 0; price_in = 0; volume_in = 0;
        @(negedge clk); @(negedge clk);
        rst_n = 1;
        @(negedge clk);

        // Before any data
        check(0, 1'b0, 0);

        // Trade 1: price=100, volume=10
        // VWAP = (100*10)/(10) = 100.0 -> 0x6400
        feed(24'h006400, 24'h000A00);
        check(24'h006400, 1'b1, 2);

        // Trade 2: price=200, volume=20
        // cum_pv = 100*10 + 200*20 = 1000+4000 = 5000
        // cum_vol = 10+20 = 30
        // VWAP = 5000/30 = 166.667 -> 166.667*256 = 42667 = 0xA6AB
        feed(24'h00C800, 24'h001400);
        check(24'h00A6AB, 1'b1, 4);

        // Trade 3: price=150, volume=30
        // cum_pv = 5000 + 150*30 = 5000+4500 = 9500
        // cum_vol = 30+30 = 60
        // VWAP = 9500/60 = 158.333 -> 158.333*256 = 40533 = 0x9E55
        feed(24'h009600, 24'h001E00);
        check(24'h009E55, 1'b1, 4);

        // Trade 4: price=300, volume=10
        // cum_pv = 9500 + 300*10 = 12500
        // cum_vol = 60+10 = 70
        // VWAP = 12500/70 = 178.571 -> 178.571*256 = 45714 = 0xB292
        feed(24'h012C00, 24'h000A00);
        check(24'h00B292, 1'b1, 4);

        // Test: single trade (after reset) — VWAP should equal price
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        feed(24'h00FA00, 24'h001400);  // price=250, volume=20
        check(24'h00FA00, 1'b1, 2);    // VWAP = 250

        // Test: equal prices, varying volumes — VWAP should be that price
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        feed(24'h00C800, 24'h000A00);  // 200, vol=10
        feed(24'h00C800, 24'h001400);  // 200, vol=20
        feed(24'h00C800, 24'h001E00);  // 200, vol=30
        check(24'h00C800, 1'b1, 2);    // VWAP = 200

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

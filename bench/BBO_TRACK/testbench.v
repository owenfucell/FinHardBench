`timescale 1ns/1ps

module tb_bbo_track;

    parameter PRICE_W = 24;

    reg                clk, rst_n;
    reg  [PRICE_W-1:0] bid_price, ask_price;
    reg                 bid_valid, ask_valid;
    reg                 bid_update, ask_update;
    wire [PRICE_W-1:0]  best_bid, best_ask, spread;
    wire                 bbo_valid;

    bbo_track #(.PRICE_W(PRICE_W)) dut (
        .clk(clk), .rst_n(rst_n),
        .bid_price(bid_price), .ask_price(ask_price),
        .bid_valid(bid_valid), .ask_valid(ask_valid),
        .bid_update(bid_update), .ask_update(ask_update),
        .best_bid(best_bid), .best_ask(best_ask),
        .spread(spread), .bbo_valid(bbo_valid)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input [PRICE_W-1:0] exp_bid;
        input [PRICE_W-1:0] exp_ask;
        input [PRICE_W-1:0] exp_spread;
        input                exp_valid;
        begin
            test_num = test_num + 1;
            if (best_bid !== exp_bid || best_ask !== exp_ask ||
                spread !== exp_spread || bbo_valid !== exp_valid) begin
                $display("FAIL test %0d: bid=%h(exp %h) ask=%h(exp %h) spread=%h(exp %h) valid=%b(exp %b)",
                         test_num, best_bid, exp_bid, best_ask, exp_ask,
                         spread, exp_spread, bbo_valid, exp_valid);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Prices: 100.00 = 0x006400, 100.50 = 0x006480, 101.00 = 0x006500
    //         99.50  = 0x006380, 99.00  = 0x006300
    //         102.00 = 0x006600

    initial begin
        clk = 0; rst_n = 0;
        bid_price = 0; ask_price = 0;
        bid_valid = 0; ask_valid = 0;
        bid_update = 0; ask_update = 0;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;

        // Test 1: initially invalid
        check(24'h000000, 24'h000000, 24'h000000, 1'b0);

        // Update bid only: 100.00
        bid_price = 24'h006400; bid_valid = 1; bid_update = 1;
        ask_update = 0;
        @(posedge clk); #1;
        bid_update = 0;

        // Test 2: bid set, but bbo_valid still 0
        check(24'h006400, 24'h000000, 24'hFF9C00, 1'b0);  // spread wraps but bbo not valid

        // Update ask: 101.00
        ask_price = 24'h006500; ask_valid = 1; ask_update = 1;
        @(posedge clk); #1;
        ask_update = 0;

        // Test 3: both set, spread = 101-100 = 1.0 = 0x000100
        check(24'h006400, 24'h006500, 24'h000100, 1'b1);

        // Update bid to 100.50
        bid_price = 24'h006480; bid_valid = 1; bid_update = 1;
        @(posedge clk); #1;
        bid_update = 0;

        // Test 4: spread = 101.00 - 100.50 = 0.50 = 0x000080
        check(24'h006480, 24'h006500, 24'h000080, 1'b1);

        // Update ask to 102.00
        ask_price = 24'h006600; ask_valid = 1; ask_update = 1;
        @(posedge clk); #1;
        ask_update = 0;

        // Test 5: spread = 102.00 - 100.50 = 1.50 = 0x000180
        check(24'h006480, 24'h006600, 24'h000180, 1'b1);

        // No update (update signals low)
        bid_price = 24'h007F00; bid_update = 0;
        ask_price = 24'h008F00; ask_update = 0;
        @(posedge clk); #1;

        // Test 6: should not change
        check(24'h006480, 24'h006600, 24'h000180, 1'b1);

        // Simultaneous update
        bid_price = 24'h006300; bid_valid = 1; bid_update = 1;  // 99.00
        ask_price = 24'h006400; ask_valid = 1; ask_update = 1;  // 100.00
        @(posedge clk); #1;
        bid_update = 0; ask_update = 0;

        // Test 7: spread = 100.00 - 99.00 = 1.00 = 0x000100
        check(24'h006300, 24'h006400, 24'h000100, 1'b1);

        // Update with bid_valid = 0 should not latch
        bid_price = 24'h007F00; bid_valid = 0; bid_update = 1;
        @(posedge clk); #1;
        bid_update = 0;

        // Test 8: bid should remain 99.00
        check(24'h006300, 24'h006400, 24'h000100, 1'b1);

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

`timescale 1ns/1ps

module tb_match_engine;

    parameter PRICE_W = 24;
    parameter QTY_W   = 16;

    reg                clk, rst_n;
    reg  [PRICE_W-1:0] order_price, best_opposite_price;
    reg  [QTY_W-1:0]   order_qty, opposite_qty;
    reg                 order_is_buy, order_valid;
    wire [QTY_W-1:0]   matched_qty, remaining_qty;
    wire [PRICE_W-1:0]  match_price;
    wire                 match_valid;

    match_engine #(.PRICE_W(PRICE_W), .QTY_W(QTY_W)) dut (
        .clk(clk), .rst_n(rst_n),
        .order_price(order_price),
        .best_opposite_price(best_opposite_price),
        .order_qty(order_qty), .opposite_qty(opposite_qty),
        .order_is_buy(order_is_buy), .order_valid(order_valid),
        .matched_qty(matched_qty), .remaining_qty(remaining_qty),
        .match_price(match_price), .match_valid(match_valid)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input [QTY_W-1:0]   exp_matched;
        input [QTY_W-1:0]   exp_remaining;
        input [PRICE_W-1:0] exp_price;
        input                exp_valid;
        begin
            test_num = test_num + 1;
            if (matched_qty !== exp_matched || remaining_qty !== exp_remaining ||
                match_price !== exp_price || match_valid !== exp_valid) begin
                $display("FAIL test %0d: matched=%0d(exp %0d) remain=%0d(exp %0d) price=%h(exp %h) valid=%b(exp %b)",
                         test_num, matched_qty, exp_matched, remaining_qty, exp_remaining,
                         match_price, exp_price, match_valid, exp_valid);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Prices: 100.0=0x006400, 101.0=0x006500, 99.0=0x006300, 102.0=0x006600

    initial begin
        clk = 0; rst_n = 0;
        order_price = 0; best_opposite_price = 0;
        order_qty = 0; opposite_qty = 0;
        order_is_buy = 0; order_valid = 0;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;

        // Test 1: Buy order at 101, ask at 100 -> match (buyer willing to pay more)
        order_price = 24'h006500; best_opposite_price = 24'h006400;
        order_qty = 16'd10; opposite_qty = 16'd10;
        order_is_buy = 1; order_valid = 1;
        @(posedge clk); #1;
        // Exact fill: matched=10, remaining=0, price=100
        check(16'd10, 16'd0, 24'h006400, 1'b1);

        // Test 2: Buy order at 99, ask at 100 -> no match (buyer not willing to pay ask)
        order_price = 24'h006300; best_opposite_price = 24'h006400;
        order_qty = 16'd10; opposite_qty = 16'd10;
        order_is_buy = 1; order_valid = 1;
        @(posedge clk); #1;
        check(16'd0, 16'd10, 24'h000000, 1'b0);

        // Test 3: Sell order at 99, bid at 100 -> match (seller willing at lower)
        order_price = 24'h006300; best_opposite_price = 24'h006400;
        order_qty = 16'd15; opposite_qty = 16'd10;
        order_is_buy = 0; order_valid = 1;
        @(posedge clk); #1;
        // Partial fill: matched=10, remaining=5, price=100
        check(16'd10, 16'd5, 24'h006400, 1'b1);

        // Test 4: Sell order at 102, bid at 100 -> no match (seller wants more)
        order_price = 24'h006600; best_opposite_price = 24'h006400;
        order_qty = 16'd5; opposite_qty = 16'd10;
        order_is_buy = 0; order_valid = 1;
        @(posedge clk); #1;
        check(16'd0, 16'd5, 24'h000000, 1'b0);

        // Test 5: Buy at exact ask price -> match
        order_price = 24'h006400; best_opposite_price = 24'h006400;
        order_qty = 16'd20; opposite_qty = 16'd8;
        order_is_buy = 1; order_valid = 1;
        @(posedge clk); #1;
        // Partial fill: matched=8, remaining=12, price=100
        check(16'd8, 16'd12, 24'h006400, 1'b1);

        // Test 6: Sell at exact bid price -> match
        order_price = 24'h006400; best_opposite_price = 24'h006400;
        order_qty = 16'd3; opposite_qty = 16'd3;
        order_is_buy = 0; order_valid = 1;
        @(posedge clk); #1;
        check(16'd3, 16'd0, 24'h006400, 1'b1);

        // Test 7: order_valid = 0 -> no output
        order_valid = 0;
        @(posedge clk); #1;
        check(16'd0, 16'd0, 24'h000000, 1'b0);

        // Test 8: Buy with order_qty < opposite_qty (order fully filled)
        order_price = 24'h006500; best_opposite_price = 24'h006400;
        order_qty = 16'd5; opposite_qty = 16'd100;
        order_is_buy = 1; order_valid = 1;
        @(posedge clk); #1;
        check(16'd5, 16'd0, 24'h006400, 1'b1);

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

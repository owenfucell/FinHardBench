`timescale 1ns/1ps

module tb_order_book_side;

    parameter PRICE_W = 24;
    parameter QTY_W   = 16;
    parameter DEPTH   = 8;

    reg                clk, rst_n;
    reg  [PRICE_W-1:0] price;
    reg  [QTY_W-1:0]   qty;
    reg  [2:0]          order_id;
    reg                 add_en, cancel_en;
    wire [PRICE_W-1:0]  best_price;
    wire [QTY_W-1:0]    best_qty;
    wire                valid;

    order_book_side #(.PRICE_W(PRICE_W), .QTY_W(QTY_W), .DEPTH(DEPTH)) dut (
        .clk(clk), .rst_n(rst_n),
        .price(price), .qty(qty), .order_id(order_id),
        .add(add_en), .cancel(cancel_en),
        .best_price(best_price), .best_qty(best_qty), .valid(valid)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input [PRICE_W-1:0] exp_price;
        input [QTY_W-1:0]   exp_qty;
        input                exp_valid;
        begin
            test_num = test_num + 1;
            if (best_price !== exp_price || best_qty !== exp_qty || valid !== exp_valid) begin
                $display("FAIL test %0d: best_price=%h(exp %h) best_qty=%h(exp %h) valid=%b(exp %b)",
                         test_num, best_price, exp_price, best_qty, exp_qty, valid, exp_valid);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    task add_order;
        input [2:0]          id;
        input [PRICE_W-1:0]  p;
        input [QTY_W-1:0]    q;
        begin
            order_id = id; price = p; qty = q;
            add_en = 1; cancel_en = 0;
            @(posedge clk); #1;
            add_en = 0;
        end
    endtask

    task cancel_order;
        input [2:0] id;
        begin
            order_id = id;
            add_en = 0; cancel_en = 1;
            @(posedge clk); #1;
            cancel_en = 0;
        end
    endtask

    // Price helper: value * 256
    // 100.0 = 0x006400, 105.0 = 0x006900, 110.0 = 0x006E00
    // 95.0  = 0x005F00, 102.0 = 0x006600

    initial begin
        clk = 0; rst_n = 0;
        add_en = 0; cancel_en = 0;
        price = 0; qty = 0; order_id = 0;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;

        // Test 1: empty book
        check(24'h000000, 16'h0000, 1'b0);

        // Add order 0: price=105, qty=10
        add_order(3'd0, 24'h006900, 16'd10);
        // Test 2: best = 105, qty=10
        check(24'h006900, 16'd10, 1'b1);

        // Add order 1: price=100, qty=5 (lower price, should become best)
        add_order(3'd1, 24'h006400, 16'd5);
        // Test 3: best = 100, qty=5
        check(24'h006400, 16'd5, 1'b1);

        // Add order 2: price=110, qty=20 (higher price)
        add_order(3'd2, 24'h006E00, 16'd20);
        // Test 4: best still 100
        check(24'h006400, 16'd5, 1'b1);

        // Add order 3: price=100, qty=8 (same price level, merge)
        add_order(3'd3, 24'h006400, 16'd8);
        // Test 5: best still 100, qty = 5+8 = 13
        check(24'h006400, 16'd13, 1'b1);

        // Cancel order 1 (price=100, qty=5): level goes from 13 to 8
        cancel_order(3'd1);
        // Test 6: best still 100, qty = 13-5 = 8
        check(24'h006400, 16'd8, 1'b1);

        // Cancel order 3 (price=100, qty=8): level removed entirely
        cancel_order(3'd3);
        // Test 7: best becomes 105, qty=10
        check(24'h006900, 16'd10, 1'b1);

        // Cancel order 0 (price=105, qty=10): level removed
        cancel_order(3'd0);
        // Test 8: best becomes 110, qty=20
        check(24'h006E00, 16'd20, 1'b1);

        // Cancel order 2 (price=110, qty=20): book empty
        cancel_order(3'd2);
        // Test 9: empty
        check(24'h000000, 16'h0000, 1'b0);

        // Add order at price=95, then at 102
        add_order(3'd4, 24'h005F00, 16'd15);
        // Test 10: best = 95
        check(24'h005F00, 16'd15, 1'b1);

        add_order(3'd5, 24'h006600, 16'd7);
        // Test 11: best still 95
        check(24'h005F00, 16'd15, 1'b1);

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

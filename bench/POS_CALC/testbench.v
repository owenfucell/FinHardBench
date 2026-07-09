`timescale 1ns/1ps

module tb_pos_calc;

    parameter WIDTH = 32;

    reg                     clk, rst_n;
    reg  [WIDTH-1:0]        qty;
    reg                     is_buy, trade_valid;
    wire signed [WIDTH-1:0] net_position;
    wire [WIDTH-1:0]        total_bought, total_sold;

    pos_calc #(.WIDTH(WIDTH)) dut (
        .clk(clk), .rst_n(rst_n),
        .qty(qty), .is_buy(is_buy), .trade_valid(trade_valid),
        .net_position(net_position),
        .total_bought(total_bought), .total_sold(total_sold)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input signed [WIDTH-1:0] exp_net;
        input [WIDTH-1:0]        exp_bought;
        input [WIDTH-1:0]        exp_sold;
        begin
            test_num = test_num + 1;
            if (net_position !== exp_net || total_bought !== exp_bought || total_sold !== exp_sold) begin
                $display("FAIL test %0d: net=%0d(exp %0d) bought=%0d(exp %0d) sold=%0d(exp %0d)",
                         test_num, net_position, exp_net,
                         total_bought, exp_bought, total_sold, exp_sold);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    task do_trade;
        input [WIDTH-1:0] q;
        input              buy;
        begin
            qty = q; is_buy = buy; trade_valid = 1;
            @(posedge clk); #1;
            trade_valid = 0;
        end
    endtask

    initial begin
        clk = 0; rst_n = 0;
        qty = 0; is_buy = 0; trade_valid = 0;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;

        // Test 1: initially zero
        check(32'sd0, 32'd0, 32'd0);

        // Test 2: buy 100
        do_trade(32'd100, 1'b1);
        check(32'sd100, 32'd100, 32'd0);

        // Test 3: buy 50 more
        do_trade(32'd50, 1'b1);
        check(32'sd150, 32'd150, 32'd0);

        // Test 4: sell 80
        do_trade(32'd80, 1'b0);
        check(32'sd70, 32'd150, 32'd80);

        // Test 5: sell 100 (go net short)
        do_trade(32'd100, 1'b0);
        check(-32'sd30, 32'd150, 32'd180);

        // Test 6: buy 30 (back to flat)
        do_trade(32'd30, 1'b1);
        check(32'sd0, 32'd180, 32'd180);

        // Test 7: sell 10 (short)
        do_trade(32'd10, 1'b0);
        check(-32'sd10, 32'd180, 32'd190);

        // Test 8: trade_valid low, no change
        qty = 32'd999; is_buy = 1; trade_valid = 0;
        @(posedge clk); #1;
        check(-32'sd10, 32'd180, 32'd190);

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

`timescale 1ns/1ps

module tb_pnl_calc;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg                     clk, rst_n;
    reg  signed [WIDTH-1:0] position, avg_entry_price, market_price;
    reg                     valid_in;
    wire signed [WIDTH-1:0] unrealized_pnl;
    wire                    valid_out;

    pnl_calc #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .clk(clk), .rst_n(rst_n),
        .position(position),
        .avg_entry_price(avg_entry_price),
        .market_price(market_price),
        .valid_in(valid_in),
        .unrealized_pnl(unrealized_pnl),
        .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input signed [WIDTH-1:0] exp_pnl;
        input                    exp_valid;
        begin
            test_num = test_num + 1;
            if (unrealized_pnl !== exp_pnl || valid_out !== exp_valid) begin
                $display("FAIL test %0d: pnl=%h(exp %h) valid=%b(exp %b)",
                         test_num, unrealized_pnl, exp_pnl, valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Q15.8 encoding: value * 256
    // 10.0  = 0x000A00  (10 contracts)
    // 100.0 = 0x006400  (entry price $100)
    // 105.0 = 0x006900  (market price $105)
    // 95.0  = 0x005F00  (market price $95)
    // -5.0  = 0xFFFB00  (short 5 contracts) -- 24-bit signed: 0xFFFB00
    // 0.0   = 0x000000

    // pnl = position * (market - entry)
    // Test 1: Long position profit: 10 * (105 - 100) = 10 * 5 = 50.0 = 0x003200
    // Test 2: Long position loss: 10 * (95 - 100) = 10 * (-5) = -50.0
    // Test 3: Short position profit: -5 * (95 - 100) = -5 * (-5) = 25.0
    // Test 4: Zero position: 0 * (105 - 100) = 0

    initial begin
        clk = 0; rst_n = 0;
        position = 0; avg_entry_price = 0; market_price = 0; valid_in = 0;
        @(posedge clk); #1;
        rst_n = 1;

        // Test 1: Long position profit
        // position = 10.0 (as fixed-point, representing 10 contracts)
        // entry = 100.0, market = 105.0
        // pnl = 10 * (105-100) = 10 * 5 = 50.0 in fixed-point
        // In Q15.8: 10*256=2560, 5*256=1280, product=2560*1280=3276800
        // Shift right by 8: 3276800 >> 8 = 12800 = 0x003200 = 50.0 in Q15.8
        position = 24'sh000A00;
        avg_entry_price = 24'sh006400;
        market_price = 24'sh006900;
        valid_in = 1;
        @(posedge clk); #1;
        check(24'sh003200, 1'b1);  // 50.0

        // Test 2: Long position loss
        // position = 10.0, entry = 100.0, market = 95.0
        // pnl = 10 * (95-100) = 10 * (-5) = -50.0
        // -50.0 in Q15.8 = 0xFFCE00
        position = 24'sh000A00;
        avg_entry_price = 24'sh006400;
        market_price = 24'sh005F00;
        valid_in = 1;
        @(posedge clk); #1;
        check(24'shFFCE00, 1'b1);  // -50.0

        // Test 3: Short position profit
        // position = -5.0, entry = 100.0, market = 95.0
        // pnl = -5 * (95-100) = -5 * (-5) = 25.0
        // -5 in Q15.8 = 24'shFFFB00
        // 25.0 in Q15.8 = 25*256 = 6400 = 0x001900
        position = 24'shFFFB00;
        avg_entry_price = 24'sh006400;
        market_price = 24'sh005F00;
        valid_in = 1;
        @(posedge clk); #1;
        check(24'sh001900, 1'b1);  // 25.0

        // Test 4: Zero position
        position = 24'sh000000;
        avg_entry_price = 24'sh006400;
        market_price = 24'sh006900;
        valid_in = 1;
        @(posedge clk); #1;
        check(24'sh000000, 1'b1);  // 0.0

        // Test 5: valid_in low -> valid_out low
        position = 24'sh000A00;
        avg_entry_price = 24'sh006400;
        market_price = 24'sh006900;
        valid_in = 0;
        @(posedge clk); #1;
        // pnl still computed but valid_out = 0
        test_num = test_num + 1;
        if (valid_out !== 1'b0) begin
            $display("FAIL test %0d: valid_out=%b(exp 0)", test_num, valid_out);
            fail_count = fail_count + 1;
        end else begin
            pass_count = pass_count + 1;
        end

        // Test 6: Short position loss
        // position = -5.0, entry = 100.0, market = 105.0
        // pnl = -5 * (105-100) = -5 * 5 = -25.0 = 0xFFE700
        position = 24'shFFFB00;
        avg_entry_price = 24'sh006400;
        market_price = 24'sh006900;
        valid_in = 1;
        @(posedge clk); #1;
        check(24'shFFE700, 1'b1);  // -25.0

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

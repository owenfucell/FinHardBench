`timescale 1ns/1ps

module tb_multi_leg_pnl;

    parameter WIDTH    = 24;
    parameter FRAC     = 8;
    parameter MAX_LEGS = 4;
    parameter BUS      = MAX_LEGS * WIDTH;

    reg                     clk, rst_n;
    reg  [WIDTH-1:0]        market_price;
    reg  [BUS-1:0]          entry_prices;
    reg  [BUS-1:0]          quantities;
    reg                     valid_in;
    wire signed [WIDTH-1:0] total_pnl;
    wire signed [WIDTH-1:0] max_leg_pnl;
    wire signed [WIDTH-1:0] min_leg_pnl;
    wire                    valid_out;

    multi_leg_pnl #(
        .WIDTH(WIDTH), .FRAC(FRAC), .MAX_LEGS(MAX_LEGS)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .market_price(market_price),
        .entry_prices(entry_prices),
        .quantities(quantities),
        .valid_in(valid_in),
        .total_pnl(total_pnl),
        .max_leg_pnl(max_leg_pnl),
        .min_leg_pnl(min_leg_pnl),
        .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input signed [WIDTH-1:0] exp_total;
        input signed [WIDTH-1:0] exp_max;
        input signed [WIDTH-1:0] exp_min;
        input                    exp_valid;
        begin
            test_num = test_num + 1;
            if (total_pnl !== exp_total || max_leg_pnl !== exp_max ||
                min_leg_pnl !== exp_min || valid_out !== exp_valid) begin
                $display("FAIL test %0d:", test_num);
                $display("  total_pnl=%h (exp %h)", total_pnl, exp_total);
                $display("  max_leg_pnl=%h (exp %h)", max_leg_pnl, exp_max);
                $display("  min_leg_pnl=%h (exp %h)", min_leg_pnl, exp_min);
                $display("  valid_out=%b (exp %b)", valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Q15.8 encoding: value * 256
    // 1.0   = 24'sh000100     -1.0  = 24'shFFFF00
    // 2.0   = 24'sh000200     -2.0  = 24'shFFFE00
    // 95.0  = 24'sh005F00     100.0 = 24'sh006400
    // 102.0 = 24'sh006600     103.0 = 24'sh006700
    // 105.0 = 24'sh006900     110.0 = 24'sh006E00

    initial begin
        clk = 0; rst_n = 0;
        market_price = 0; entry_prices = 0; quantities = 0; valid_in = 0;
        @(posedge clk); #1;
        rst_n = 1;

        // ---------------------------------------------------------------
        // Test 1: 2-leg spread, legs 2-3 unused (qty=0)
        //   leg0: qty=+1, entry=100, market=103  -> pnl = 1*(103-100)  = +3.0
        //   leg1: qty=-1, entry=105, market=103  -> pnl = -1*(103-105) = +2.0
        //   leg2: qty=0                          -> pnl = 0
        //   leg3: qty=0                          -> pnl = 0
        //   total = 5.0, max = 3.0, min = 0.0
        // ---------------------------------------------------------------
        market_price = 24'sh006700;  // 103.0
        // entry_prices: {leg3=0, leg2=0, leg1=105, leg0=100}
        entry_prices = {24'sh000000, 24'sh000000, 24'sh006900, 24'sh006400};
        // quantities: {leg3=0, leg2=0, leg1=-1, leg0=+1}
        quantities   = {24'sh000000, 24'sh000000, 24'shFFFF00, 24'sh000100};
        valid_in = 1;
        @(posedge clk); #1;
        check(24'sh000500, 24'sh000300, 24'sh000000, 1'b1);

        // ---------------------------------------------------------------
        // Test 2: 4-leg iron condor style
        //   leg0: qty=+2, entry=95,  market=102 -> pnl = 2*(102-95)   = +14.0
        //   leg1: qty=-1, entry=100, market=102 -> pnl = -1*(102-100) = -2.0
        //   leg2: qty=+1, entry=110, market=102 -> pnl = 1*(102-110)  = -8.0
        //   leg3: qty=-2, entry=105, market=102 -> pnl = -2*(102-105) = +6.0
        //   total = 10.0, max = 14.0, min = -8.0
        // ---------------------------------------------------------------
        market_price = 24'sh006600;  // 102.0
        entry_prices = {24'sh006900, 24'sh006E00, 24'sh006400, 24'sh005F00};
        quantities   = {24'shFFFE00, 24'sh000100, 24'shFFFF00, 24'sh000200};
        valid_in = 1;
        @(posedge clk); #1;
        check(24'sh000A00, 24'sh000E00, 24'shFFF800, 1'b1);

        // ---------------------------------------------------------------
        // Test 3: All flat (zero qty) -> pnl=0 across the board
        // ---------------------------------------------------------------
        market_price = 24'sh006400;  // 100.0
        entry_prices = {24'sh006900, 24'sh006400, 24'sh005F00, 24'sh006E00};
        quantities   = {24'sh000000, 24'sh000000, 24'sh000000, 24'sh000000};
        valid_in = 1;
        @(posedge clk); #1;
        check(24'sh000000, 24'sh000000, 24'sh000000, 1'b1);

        // ---------------------------------------------------------------
        // Test 4: valid_in=0 -> valid_out=0
        // ---------------------------------------------------------------
        market_price = 24'sh006700;
        entry_prices = {24'sh000000, 24'sh000000, 24'sh006900, 24'sh006400};
        quantities   = {24'sh000000, 24'sh000000, 24'shFFFF00, 24'sh000100};
        valid_in = 0;
        @(posedge clk); #1;
        test_num = test_num + 1;
        if (valid_out !== 1'b0) begin
            $display("FAIL test %0d: valid_out=%b (exp 0)", test_num, valid_out);
            fail_count = fail_count + 1;
        end else begin
            pass_count = pass_count + 1;
        end

        // ---------------------------------------------------------------
        // Test 5: Single leg active (leg0 only), large values
        //   leg0: qty=+3, entry=50, market=80 -> pnl = 3*(80-50) = 90.0
        //   legs 1-3: qty=0 -> pnl=0
        //   total=90, max=90, min=0
        // 3.0  = 24'sh000300
        // 50.0 = 24'sh003200
        // 80.0 = 24'sh005000
        // 90.0 = 24'sh005A00
        // ---------------------------------------------------------------
        market_price = 24'sh005000;  // 80.0
        entry_prices = {24'sh000000, 24'sh000000, 24'sh000000, 24'sh003200};
        quantities   = {24'sh000000, 24'sh000000, 24'sh000000, 24'sh000300};
        valid_in = 1;
        @(posedge clk); #1;
        check(24'sh005A00, 24'sh005A00, 24'sh000000, 1'b1);

        // ---------------------------------------------------------------
        // Test 6: All legs negative pnl
        //   market=98
        //   leg0: qty=+1, entry=100  -> pnl = 1*(98-100) = -2.0
        //   leg1: qty=+1, entry=102  -> pnl = 1*(98-102) = -4.0
        //   leg2: qty=+1, entry=105  -> pnl = 1*(98-105) = -7.0
        //   leg3: qty=+1, entry=99   -> pnl = 1*(98-99)  = -1.0
        //   total = -14.0, max = -1.0, min = -7.0
        // 98.0  = 24'sh006200
        // 99.0  = 24'sh006300
        // -2.0  = 24'shFFFE00  -4.0  = 24'shFFFC00
        // -7.0  = 24'shFFF900  -1.0  = 24'shFFFF00
        // -14.0 = 24'shFFF200
        // ---------------------------------------------------------------
        market_price = 24'sh006200;  // 98.0
        entry_prices = {24'sh006300, 24'sh006900, 24'sh006600, 24'sh006400};
        quantities   = {24'sh000100, 24'sh000100, 24'sh000100, 24'sh000100};
        valid_in = 1;
        @(posedge clk); #1;
        check(24'shFFF200, 24'shFFFF00, 24'shFFF900, 1'b1);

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

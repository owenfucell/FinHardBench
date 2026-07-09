`timescale 1ns/1ps

module tb_combo_payoff;

    parameter WIDTH    = 24;
    parameter FRAC     = 8;
    parameter MAX_LEGS = 4;
    parameter BUS      = MAX_LEGS * WIDTH;

    reg                     clk, rst_n;
    reg  [WIDTH-1:0]        spot_price;
    reg  [BUS-1:0]          strike_prices;
    reg  [BUS-1:0]          premiums;
    reg  [MAX_LEGS-1:0]     is_call;
    reg  [MAX_LEGS-1:0]     is_long;
    reg                     valid_in;
    wire signed [WIDTH-1:0] total_payoff;
    wire signed [WIDTH-1:0] net_premium;
    wire signed [WIDTH-1:0] total_profit;
    wire                    valid_out;

    combo_payoff #(
        .WIDTH(WIDTH), .FRAC(FRAC), .MAX_LEGS(MAX_LEGS)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .spot_price(spot_price),
        .strike_prices(strike_prices),
        .premiums(premiums),
        .is_call(is_call),
        .is_long(is_long),
        .valid_in(valid_in),
        .total_payoff(total_payoff),
        .net_premium(net_premium),
        .total_profit(total_profit),
        .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input signed [WIDTH-1:0] exp_payoff;
        input signed [WIDTH-1:0] exp_prem;
        input signed [WIDTH-1:0] exp_profit;
        input                    exp_valid;
        begin
            test_num = test_num + 1;
            if (total_payoff !== exp_payoff || net_premium !== exp_prem ||
                total_profit !== exp_profit || valid_out !== exp_valid) begin
                $display("FAIL test %0d:", test_num);
                $display("  total_payoff=%h (exp %h)", total_payoff, exp_payoff);
                $display("  net_premium=%h (exp %h)", net_premium, exp_prem);
                $display("  total_profit=%h (exp %h)", total_profit, exp_profit);
                $display("  valid_out=%b (exp %b)", valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Q15.8 encoding: value * 256
    // 90.0  = 24'sh005A00    95.0  = 24'sh005F00
    // 97.0  = 24'sh006100   100.0  = 24'sh006400
    // 102.0 = 24'sh006600   103.0  = 24'sh006700
    // 105.0 = 24'sh006900   110.0  = 24'sh006E00
    //  1.0  = 24'sh000100     2.0  = 24'sh000200
    //  3.0  = 24'sh000300     5.0  = 24'sh000500
    // 10.0  = 24'sh000A00
    // -1.0  = 24'shFFFF00    -2.0  = 24'shFFFE00
    // -3.0  = 24'shFFFD00    -4.0  = 24'shFFFC00
    // -5.0  = 24'shFFFB00    -8.0  = 24'shFFF800
    // -9.0  = 24'shFFF700

    initial begin
        clk = 0; rst_n = 0;
        spot_price = 0; strike_prices = 0; premiums = 0;
        is_call = 0; is_long = 0; valid_in = 0;
        @(posedge clk); #1;
        rst_n = 1;

        // ---------------------------------------------------------------
        // Test 1: Bull call spread, spot=105
        //   leg0: long call  K=100, prem=-3  -> intrinsic=max(0,105-100)=5, payoff=+5
        //   leg1: short call K=110, prem=+1  -> intrinsic=max(0,105-110)=0, payoff=-0=0
        //   leg2: unused (put, short, K=0, prem=0) -> intrinsic=max(0,0-105)=0, payoff=0
        //   leg3: unused -> same
        //   total_payoff = 5, net_premium = -3+1+0+0 = -2, total_profit = 5-2 = 3
        // ---------------------------------------------------------------
        spot_price    = 24'sh006900;  // 105.0
        strike_prices = {24'sh000000, 24'sh000000, 24'sh006E00, 24'sh006400};
        premiums      = {24'sh000000, 24'sh000000, 24'sh000100, 24'shFFFD00};
        is_call       = 4'b0011;  // leg0=call, leg1=call, leg2=put, leg3=put
        is_long       = 4'b0001;  // leg0=long, leg1=short, leg2=short, leg3=short
        valid_in      = 1;
        @(posedge clk); #1;
        check(24'sh000500, 24'shFFFE00, 24'sh000300, 1'b1);

        // ---------------------------------------------------------------
        // Test 2: Straddle, spot=90
        //   leg0: long call K=100, prem=-5  -> intrinsic=max(0,90-100)=0, payoff=+0
        //   leg1: long put  K=100, prem=-4  -> intrinsic=max(0,100-90)=10, payoff=+10
        //   leg2: unused (put, short, K=0) -> intrinsic=max(0,0-90)=0
        //   leg3: unused -> same
        //   total_payoff = 0+10+0+0 = 10, net_premium = -5-4 = -9, profit = 10-9 = 1
        // ---------------------------------------------------------------
        spot_price    = 24'sh005A00;  // 90.0
        strike_prices = {24'sh000000, 24'sh000000, 24'sh006400, 24'sh006400};
        premiums      = {24'sh000000, 24'sh000000, 24'shFFFC00, 24'shFFFB00};
        is_call       = 4'b0001;  // leg0=call, leg1=put, leg2=put, leg3=put
        is_long       = 4'b0011;  // leg0=long, leg1=long, leg2=short, leg3=short
        valid_in      = 1;
        @(posedge clk); #1;
        check(24'sh000A00, 24'shFFF700, 24'sh000100, 1'b1);

        // ---------------------------------------------------------------
        // Test 3: Iron condor, spot=97
        //   leg0: short put  K=95,  prem=+2  -> intrinsic=max(0,95-97)=0,  payoff=0
        //   leg1: long put   K=100, prem=-4  -> intrinsic=max(0,100-97)=3, payoff=+3
        //   leg2: long call  K=105, prem=-3  -> intrinsic=max(0,97-105)=0, payoff=0
        //   leg3: short call K=110, prem=+1  -> intrinsic=max(0,97-110)=0, payoff=0
        //   total_payoff = 3, net_premium = 2-4-3+1 = -4, profit = 3-4 = -1
        // ---------------------------------------------------------------
        spot_price    = 24'sh006100;  // 97.0
        strike_prices = {24'sh006E00, 24'sh006900, 24'sh006400, 24'sh005F00};
        premiums      = {24'sh000100, 24'shFFFD00, 24'shFFFC00, 24'sh000200};
        is_call       = 4'b1100;  // leg0=put, leg1=put, leg2=call, leg3=call
        is_long       = 4'b0110;  // leg0=short, leg1=long, leg2=long, leg3=short
        valid_in      = 1;
        @(posedge clk); #1;
        check(24'sh000300, 24'shFFFC00, 24'shFFFF00, 1'b1);

        // ---------------------------------------------------------------
        // Test 4: OTM scenario, spot=103 - all legs expire worthless
        //   leg0: long call  K=110, prem=-5  -> intrinsic=max(0,103-110)=0, payoff=0
        //   leg1: long put   K=95,  prem=-3  -> intrinsic=max(0,95-103)=0, payoff=0
        //   leg2: unused (put, short, K=0) -> 0
        //   leg3: unused -> 0
        //   total_payoff = 0, net_premium = -5-3 = -8, profit = 0-8 = -8
        // ---------------------------------------------------------------
        spot_price    = 24'sh006700;  // 103.0
        strike_prices = {24'sh000000, 24'sh000000, 24'sh005F00, 24'sh006E00};
        premiums      = {24'sh000000, 24'sh000000, 24'shFFFD00, 24'shFFFB00};
        is_call       = 4'b0001;  // leg0=call, leg1=put, leg2=put, leg3=put
        is_long       = 4'b0011;  // leg0=long, leg1=long, leg2=short, leg3=short
        valid_in      = 1;
        @(posedge clk); #1;
        check(24'sh000000, 24'shFFF800, 24'shFFF800, 1'b1);

        // ---------------------------------------------------------------
        // Test 5: valid_in=0 -> valid_out=0
        // ---------------------------------------------------------------
        spot_price    = 24'sh006900;
        strike_prices = {24'sh000000, 24'sh000000, 24'sh006E00, 24'sh006400};
        premiums      = {24'sh000000, 24'sh000000, 24'sh000100, 24'shFFFD00};
        is_call       = 4'b0011;
        is_long       = 4'b0001;
        valid_in      = 0;
        @(posedge clk); #1;
        test_num = test_num + 1;
        if (valid_out !== 1'b0) begin
            $display("FAIL test %0d: valid_out=%b (exp 0)", test_num, valid_out);
            fail_count = fail_count + 1;
        end else begin
            pass_count = pass_count + 1;
        end

        // ---------------------------------------------------------------
        // Test 6: Deep ITM straddle, spot=120
        //   leg0: long call K=100, prem=-8  -> intrinsic=max(0,120-100)=20, payoff=+20
        //   leg1: long put  K=130, prem=-6  -> intrinsic=max(0,130-120)=10, payoff=+10
        //   leg2: unused -> 0
        //   leg3: unused -> 0
        //   total_payoff = 30, net_premium = -8-6 = -14, profit = 30-14 = 16
        // 120.0 = 24'sh007800
        // 130.0 = 24'sh008200
        // 20.0  = 24'sh001400
        // 30.0  = 24'sh001E00
        // -6.0  = 24'shFFFA00
        // -8.0  = 24'shFFF800
        // -14.0 = 24'shFFF200
        // 16.0  = 24'sh001000
        // ---------------------------------------------------------------
        spot_price    = 24'sh007800;  // 120.0
        strike_prices = {24'sh000000, 24'sh000000, 24'sh008200, 24'sh006400};
        premiums      = {24'sh000000, 24'sh000000, 24'shFFFA00, 24'shFFF800};
        is_call       = 4'b0001;  // leg0=call, leg1=put
        is_long       = 4'b0011;  // leg0=long, leg1=long
        valid_in      = 1;
        @(posedge clk); #1;
        check(24'sh001E00, 24'shFFF200, 24'sh001000, 1'b1);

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

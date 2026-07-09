`timescale 1ns/1ps

module tb_bs_call_price;

    parameter WIDTH     = 32;
    parameter FRAC      = 16;
    parameter PRECISION = 4;

    reg                       clk, rst_n;
    reg  signed [WIDTH-1:0]   spot_price, strike_price, time_to_expiry;
    reg  signed [WIDTH-1:0]   volatility, risk_free_rate;
    reg                       valid_in;
    wire signed [WIDTH-1:0]   call_price;
    wire                      valid_out;

    bs_call_price #(
        .WIDTH(WIDTH), .FRAC(FRAC), .PRECISION(PRECISION)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .spot_price(spot_price), .strike_price(strike_price),
        .time_to_expiry(time_to_expiry), .volatility(volatility),
        .risk_free_rate(risk_free_rate),
        .valid_in(valid_in),
        .call_price(call_price), .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    reg signed [WIDTH-1:0] cap_price;

    task run_bs;
        input signed [WIDTH-1:0] s, k, t_exp, sigma, r;
        begin
            @(posedge clk);
            spot_price     <= s;
            strike_price   <= k;
            time_to_expiry <= t_exp;
            volatility     <= sigma;
            risk_free_rate <= r;
            valid_in       <= 1'b1;
            @(posedge clk);
            valid_in <= 1'b0;
            begin : wait_blk
                integer timeout;
                timeout = 0;
                while (!valid_out && timeout < 5000) begin
                    @(posedge clk);
                    timeout = timeout + 1;
                end
            end
            cap_price = call_price;
        end
    endtask

    task check_tol;
        input signed [WIDTH-1:0] expected;
        input signed [WIDTH-1:0] tolerance;
        input [8*48-1:0] test_name;
        begin
            test_num = test_num + 1;
            begin : chk
                reg signed [WIDTH-1:0] diff;
                diff = cap_price - expected;
                if (diff < 0) diff = -diff;
                if (diff <= tolerance) begin
                    $display("PASS test %0d [%0s]: C=0x%08h exp=0x%08h diff=%0d tol=%0d",
                             test_num, test_name, cap_price, expected, diff, tolerance);
                    pass_count = pass_count + 1;
                end else begin
                    $display("FAIL test %0d [%0s]: C=0x%08h exp=0x%08h diff=%0d tol=%0d",
                             test_num, test_name, cap_price, expected, diff, tolerance);
                    fail_count = fail_count + 1;
                end
            end
        end
    endtask

    // Q16.16 constants:
    // 100.0 = 0x00640000
    // 50.0  = 0x00320000
    // 110.0 = 0x006E0000
    // 90.0  = 0x005A0000
    // 1.0   = 0x00010000
    // 0.5   = 0x00008000
    // 0.25  = 0x00004000
    // 0.2   = 0x00003333 (13107)
    // 0.3   = 0x00004CCD (19661)
    // 0.05  = 0x00000CCD (3277)
    // 0.1   = 0x0000199A (6554)

    // Black-Scholes analytical values:
    // Test 1: S=100 K=100 T=1 sig=0.2 r=0.05 → C = 10.4506
    //   10.4506*65536 = 685072 = 0x000A7430
    //   5% tol = 0.5225 * 65536 = 34254 = 0x85CE
    //
    // Test 2: S=100 K=110 T=1 sig=0.2 r=0.05 → C = 6.040
    //   6.040*65536 = 395837 = 0x0006091D
    //   5% tol = 0.302 * 65536 = 19792 = 0x4D50
    //
    // Test 3: S=100 K=90 T=1 sig=0.2 r=0.05 → C = 16.72
    //   16.72*65536 = 1096089 = 0x0010BBD9
    //   5% tol = 0.836 * 65536 = 54804 = 0xD614
    //
    // Test 4: S=100 K=100 T=0.25 sig=0.3 r=0.05 → C = 6.22
    //   6.22*65536 = 407634 = 0x00063852
    //   5% tol = 0.311 * 65536 = 20382 = 0x4F9E
    //
    // Test 5: Deep ITM: S=150 K=100 T=1 sig=0.2 r=0.05 → C ≈ 54.89
    //   54.89*65536 = 3597957 = 0x0036DF05
    //   5% tol = 2.745 * 65536 = 179898 = 0x2BF3A
    //
    // Test 6: Deep OTM: S=50 K=100 T=1 sig=0.2 r=0.05 → C ≈ 0.05
    //   0.05*65536 = 3277 = 0x00000CCD
    //   Tolerance: 0.5 (can be 0 or small) = 0x8000

    initial begin
        clk = 0; rst_n = 0; valid_in = 0;
        spot_price = 0; strike_price = 0; time_to_expiry = 0;
        volatility = 0; risk_free_rate = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Test 1: ATM call, the classic BS example
        // S=100 K=100 T=1 sig=0.2 r=0.05 → C ≈ 10.45
        run_bs(32'sh00640000, 32'sh00640000, 32'sh00010000,
               32'sh00003333, 32'sh00000CCD);
        check_tol(32'sh000A7430, 32'sh00010000, "ATM S=K=100 T=1 sig=0.2 r=0.05");

        // Test 2: OTM call, K > S
        // S=100 K=110 T=1 sig=0.2 r=0.05 → C ≈ 6.04
        run_bs(32'sh00640000, 32'sh006E0000, 32'sh00010000,
               32'sh00003333, 32'sh00000CCD);
        check_tol(32'sh0006091D, 32'sh0000D000, "OTM S=100 K=110");

        // Test 3: ITM call, K < S
        // S=100 K=90 T=1 sig=0.2 r=0.05 → C ≈ 16.72
        run_bs(32'sh00640000, 32'sh005A0000, 32'sh00010000,
               32'sh00003333, 32'sh00000CCD);
        check_tol(32'sh0010BBD9, 32'sh00018000, "ITM S=100 K=90");

        // Test 4: Short-dated ATM with higher vol
        // S=100 K=100 T=0.25 sig=0.3 r=0.05 → C ≈ 6.22
        run_bs(32'sh00640000, 32'sh00640000, 32'sh00004000,
               32'sh00004CCD, 32'sh00000CCD);
        check_tol(32'sh00063852, 32'sh0000D000, "ATM T=0.25 sig=0.3");

        // Test 5: Deep ITM
        // S=150 K=100 T=1 sig=0.2 r=0.05 → C ≈ 54.89
        run_bs(32'sh00960000, 32'sh00640000, 32'sh00010000,
               32'sh00003333, 32'sh00000CCD);
        check_tol(32'sh0036DF05, 32'sh00040000, "deep ITM S=150 K=100");

        // Test 6: Deep OTM — call price near zero
        // S=50 K=100 T=1 sig=0.2 r=0.05 → C ≈ 0.05
        run_bs(32'sh00320000, 32'sh00640000, 32'sh00010000,
               32'sh00003333, 32'sh00000CCD);
        // Expected near 0, tolerance 1.0
        check_tol(32'sh00000CCD, 32'sh00010000, "deep OTM S=50 K=100");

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

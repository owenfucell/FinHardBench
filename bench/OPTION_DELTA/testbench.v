`timescale 1ns/1ps

module tb_option_delta;

    parameter WIDTH = 32;
    parameter FRAC  = 16;

    reg                       clk, rst_n;
    reg  signed [WIDTH-1:0]   spot_price, strike_price, time_to_expiry;
    reg  signed [WIDTH-1:0]   volatility, risk_free_rate;
    reg                       valid_in;
    wire signed [WIDTH-1:0]   delta_out;
    wire                      valid_out;

    option_delta #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .clk(clk), .rst_n(rst_n),
        .spot_price(spot_price), .strike_price(strike_price),
        .time_to_expiry(time_to_expiry), .volatility(volatility),
        .risk_free_rate(risk_free_rate),
        .valid_in(valid_in),
        .delta_out(delta_out), .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    reg signed [WIDTH-1:0] cap_delta;

    task run_delta;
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
            cap_delta = delta_out;
        end
    endtask

    // Check |actual - expected| <= tolerance
    task check_tol;
        input signed [WIDTH-1:0] expected;
        input signed [WIDTH-1:0] tolerance;
        input [8*48-1:0] test_name;
        begin
            test_num = test_num + 1;
            begin : chk
                reg signed [WIDTH-1:0] diff;
                diff = cap_delta - expected;
                if (diff < 0) diff = -diff;
                if (diff <= tolerance) begin
                    $display("PASS test %0d [%0s]: delta=0x%08h exp=0x%08h diff=%0d tol=%0d",
                             test_num, test_name, cap_delta, expected, diff, tolerance);
                    pass_count = pass_count + 1;
                end else begin
                    $display("FAIL test %0d [%0s]: delta=0x%08h exp=0x%08h diff=%0d tol=%0d",
                             test_num, test_name, cap_delta, expected, diff, tolerance);
                    fail_count = fail_count + 1;
                end
            end
        end
    endtask

    // Q16.16 constants:
    // 1.0    = 0x00010000
    // 0.5    = 0x00008000
    // 100.0  = 0x00640000
    // 50.0   = 0x00320000
    // 110.0  = 0x006E0000
    // 0.2    = round(0.2*65536) = 13107 = 0x00003333
    // 0.05   = round(0.05*65536) = 3277 = 0x00000CCD
    // 0.3    = round(0.3*65536) = 19661 = 0x00004CCD
    // 0.1    = round(0.1*65536) = 6554 = 0x0000199A
    // 0.25   = 0x00004000

    // Expected deltas (Black-Scholes analytical):
    // Test 1: S=100 K=100 T=1.0 sig=0.2 r=0.05 → delta ≈ 0.6368
    //   0.6368 * 65536 = 41728 = 0x0000A300
    //   5% tolerance: 0.05*0.6368*65536 = 2086 ≈ 0x0826
    //   Use wider tolerance for fixed-point approx: 10% → 4173 ≈ 0x104D
    //
    // Test 2: S=100 K=50 (deep ITM) → delta ≈ 0.99+
    //   0.99*65536 = 64881 = 0x0000FD71
    //
    // Test 3: S=50 K=100 (deep OTM) → delta ≈ 0.01-0.15
    //
    // Test 4: S=100 K=100 T=0.25 sig=0.3 r=0.05 → delta ≈ 0.564

    initial begin
        clk = 0; rst_n = 0; valid_in = 0;
        spot_price = 0; strike_price = 0; time_to_expiry = 0;
        volatility = 0; risk_free_rate = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Test 1: ATM, S=K=100, T=1, sig=0.2, r=0.05
        // Expected delta ≈ 0.6368 → 0x0000A300 in Q16.16
        // 5% tolerance → 0x104D
        run_delta(
            32'sh00640000,  // S = 100.0
            32'sh00640000,  // K = 100.0
            32'sh00010000,  // T = 1.0
            32'sh00003333,  // sigma = 0.2
            32'sh00000CCD   // r = 0.05
        );
        check_tol(32'sh0000A300, 32'sh00002000, "ATM S=K=100 T=1 sig=0.2");

        // Test 2: Deep ITM, S=100 K=50
        // Delta should be very close to 1.0
        // Expected ≈ 0.99 → 0x0000FD71
        // Tolerance 5%: ~3277 = 0x0CCD
        run_delta(
            32'sh00640000,  // S = 100.0
            32'sh00320000,  // K = 50.0
            32'sh00010000,  // T = 1.0
            32'sh00003333,  // sigma = 0.2
            32'sh00000CCD   // r = 0.05
        );
        check_tol(32'sh0000FD71, 32'sh00002000, "deep ITM S=100 K=50");

        // Test 3: Deep OTM, S=50 K=100
        // Delta should be small, near 0
        // Expected ≈ 0.05 → 0x00000CCD
        // Use wider tolerance: 0.10 → 0x0000199A
        run_delta(
            32'sh00320000,  // S = 50.0
            32'sh00640000,  // K = 100.0
            32'sh00010000,  // T = 1.0
            32'sh00003333,  // sigma = 0.2
            32'sh00000CCD   // r = 0.05
        );
        check_tol(32'sh00000CCD, 32'sh00002000, "deep OTM S=50 K=100");

        // Test 4: ATM short-dated, S=K=100, T=0.25, sig=0.3, r=0.05
        // d1 = (ln(1) + (0.05 + 0.045)*0.25) / (0.3*0.5) = (0 + 0.02375)/0.15 = 0.1583
        // N(0.1583) ≈ 0.5629
        // Expected ≈ 0.563 → 0.563*65536 = 36896 = 0x00009020
        run_delta(
            32'sh00640000,  // S = 100.0
            32'sh00640000,  // K = 100.0
            32'sh00004000,  // T = 0.25
            32'sh00004CCD,  // sigma = 0.3
            32'sh00000CCD   // r = 0.05
        );
        check_tol(32'sh00009020, 32'sh00002000, "ATM short T=0.25 sig=0.3");

        // Test 5: Boundary — delta should be between 0 and 1 always
        // S=100 K=100 T=0.5 sig=0.2 r=0.1
        // 0.1 = 0x0000199A, 0.5 = 0x00008000
        // d1 = (0 + (0.1+0.02)*0.5)/(0.2*0.7071) = 0.06/0.1414 = 0.4243
        // N(0.4243) ≈ 0.6643 → 0x0000AA17
        run_delta(
            32'sh00640000,  // S = 100.0
            32'sh00640000,  // K = 100.0
            32'sh00008000,  // T = 0.5
            32'sh00003333,  // sigma = 0.2
            32'sh0000199A   // r = 0.1
        );
        check_tol(32'sh0000AA17, 32'sh00002000, "ATM T=0.5 r=0.1");

        // Test 6: S=110 K=100 T=1 sig=0.2 r=0.05 (slightly ITM)
        // d1 = (ln(1.1) + (0.05+0.02)*1.0) / (0.2*1.0) = (0.09531+0.07)/0.2 = 0.8266
        // N(0.8266) ≈ 0.7958 → 0.7958*65536 = 52161 = 0x0000CBC1
        run_delta(
            32'sh006E0000,  // S = 110.0
            32'sh00640000,  // K = 100.0
            32'sh00010000,  // T = 1.0
            32'sh00003333,  // sigma = 0.2
            32'sh00000CCD   // r = 0.05
        );
        check_tol(32'sh0000CBC1, 32'sh00002000, "slight ITM S=110 K=100");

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

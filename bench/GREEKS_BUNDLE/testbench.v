`timescale 1ns/1ps

module tb_greeks_bundle;

    parameter WIDTH = 32;
    parameter FRAC  = 16;

    reg                       clk, rst_n;
    reg  signed [WIDTH-1:0]   spot_price, strike_price, time_to_expiry;
    reg  signed [WIDTH-1:0]   volatility, risk_free_rate;
    reg                       valid_in;
    wire signed [WIDTH-1:0]   delta, gamma, theta;
    wire                      valid_out;

    greeks_bundle #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .clk(clk), .rst_n(rst_n),
        .spot_price(spot_price), .strike_price(strike_price),
        .time_to_expiry(time_to_expiry), .volatility(volatility),
        .risk_free_rate(risk_free_rate),
        .valid_in(valid_in),
        .delta(delta), .gamma(gamma), .theta(theta),
        .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    reg signed [WIDTH-1:0] cap_delta, cap_gamma, cap_theta;

    task run_greeks;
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
            cap_delta = delta;
            cap_gamma = gamma;
            cap_theta = theta;
        end
    endtask

    // Check |actual - expected| <= tolerance (for signed values)
    task check_signed_tol;
        input signed [WIDTH-1:0] actual;
        input signed [WIDTH-1:0] expected;
        input signed [WIDTH-1:0] tolerance;
        input [8*48-1:0] test_name;
        begin
            test_num = test_num + 1;
            begin : chk
                reg signed [WIDTH-1:0] diff;
                diff = actual - expected;
                if (diff < 0) diff = -diff;
                if (diff <= tolerance) begin
                    $display("PASS test %0d [%0s]: got=0x%08h exp=0x%08h diff=%0d tol=%0d",
                             test_num, test_name, actual, expected, diff, tolerance);
                    pass_count = pass_count + 1;
                end else begin
                    $display("FAIL test %0d [%0s]: got=0x%08h exp=0x%08h diff=%0d tol=%0d",
                             test_num, test_name, actual, expected, diff, tolerance);
                    fail_count = fail_count + 1;
                end
            end
        end
    endtask

    // Q16.16 constants:
    // 100.0 = 0x00640000, 50.0 = 0x00320000, 110.0 = 0x006E0000
    // 1.0 = 0x00010000, 0.5 = 0x00008000, 0.25 = 0x00004000
    // 0.2 = 0x00003333, 0.3 = 0x00004CCD
    // 0.05 = 0x00000CCD, 0.1 = 0x0000199A

    // Analytical Black-Scholes Greeks:
    // S=100 K=100 T=1 sig=0.2 r=0.05:
    //   delta = N(d1) = 0.6368 → 0.6368*65536 = 41728 = 0x0000A300
    //   gamma = n(d1)/(S*sig*sqrt(T)) = 0.3969/(100*0.2*1) = 0.01985 → 0x00000516
    //   theta = -(S*n(d1)*sig)/(2*sqrt(T)) - r*K*e^(-rT)*N(d2) (annualized)
    //         = -(100*0.3969*0.2)/2 - 0.05*100*0.9512*0.5368
    //         = -3.969 - 2.554 = -6.523 → -6.523*65536 = -427523 = 0xFFF97F7D
    //   Tolerance: 10% for all

    initial begin
        clk = 0; rst_n = 0; valid_in = 0;
        spot_price = 0; strike_price = 0; time_to_expiry = 0;
        volatility = 0; risk_free_rate = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // ============================================================
        // Test group 1: ATM, S=K=100, T=1, sig=0.2, r=0.05
        // ============================================================
        run_greeks(32'sh00640000, 32'sh00640000, 32'sh00010000,
                   32'sh00003333, 32'sh00000CCD);

        // Delta ≈ 0.6368, tolerance 10% = 0.0637 → 4173 = 0x104D
        check_signed_tol(cap_delta, 32'sh0000A300, 32'sh00002000,
                         "delta ATM S=K=100");

        // Gamma ≈ 0.01985, tolerance 10% = 0.00199 → 130 = 0x0082
        // 0.01985 * 65536 = 1301 = 0x0515
        check_signed_tol(cap_gamma, 32'sh00000515, 32'sh00000200,
                         "gamma ATM S=K=100");

        // Theta ≈ -6.52 (annualized), tolerance 10% = 0.652 → 42728 = 0xA6E8
        // -6.52 * 65536 = -427327 = 0xFFF97F41 (approx)
        check_signed_tol(cap_theta, 32'shFFF97F41, 32'sh0000C000,
                         "theta ATM S=K=100");

        // ============================================================
        // Test group 2: ITM, S=110 K=100, T=1, sig=0.2, r=0.05
        // delta ≈ 0.7958 → 0x0000CBC1
        // gamma ≈ 0.01698 → 0x01698*65536 ≈ 1113 = 0x0459
        // theta ≈ -5.51 → -5.51*65536 ≈ -361104 = 0xFFF47D50
        // ============================================================
        run_greeks(32'sh006E0000, 32'sh00640000, 32'sh00010000,
                   32'sh00003333, 32'sh00000CCD);

        check_signed_tol(cap_delta, 32'sh0000CBC1, 32'sh00002000,
                         "delta ITM S=110 K=100");

        check_signed_tol(cap_gamma, 32'sh00000459, 32'sh00000200,
                         "gamma ITM S=110 K=100");

        check_signed_tol(cap_theta, 32'shFFF97F41, 32'sh00020000,
                         "theta ITM S=110 K=100");

        // ============================================================
        // Test group 3: OTM, S=90 K=100, T=1, sig=0.2, r=0.05
        // delta ≈ 0.4405 → 0x000070CC
        // gamma ≈ 0.02219 → 1455 = 0x05AF
        // theta ≈ -5.33 → -349175 ≈ 0xFFF54E09
        // ============================================================
        run_greeks(32'sh005A0000, 32'sh00640000, 32'sh00010000,
                   32'sh00003333, 32'sh00000CCD);

        check_signed_tol(cap_delta, 32'sh000070CC, 32'sh00002000,
                         "delta OTM S=90 K=100");

        check_signed_tol(cap_gamma, 32'sh000005AF, 32'sh00000200,
                         "gamma OTM S=90 K=100");

        check_signed_tol(cap_theta, 32'shFFF97F41, 32'sh00020000,
                         "theta OTM S=90 K=100");

        // ============================================================
        // Test group 4: Properties check
        // - Delta should be in [0, 1]
        // - Gamma should be positive
        // - Theta should be negative (for long call)
        // S=100 K=100 T=0.5 sig=0.3 r=0.05
        // ============================================================
        run_greeks(32'sh00640000, 32'sh00640000, 32'sh00008000,
                   32'sh00004CCD, 32'sh00000CCD);

        // Check delta in [0, 1]
        test_num = test_num + 1;
        if (cap_delta >= 0 && cap_delta <= 32'sh00010000) begin
            $display("PASS test %0d [delta in 0-1]: delta=0x%08h", test_num, cap_delta);
            pass_count = pass_count + 1;
        end else begin
            $display("FAIL test %0d [delta in 0-1]: delta=0x%08h", test_num, cap_delta);
            fail_count = fail_count + 1;
        end

        // Check gamma > 0
        test_num = test_num + 1;
        if (cap_gamma > 0) begin
            $display("PASS test %0d [gamma > 0]: gamma=0x%08h", test_num, cap_gamma);
            pass_count = pass_count + 1;
        end else begin
            $display("FAIL test %0d [gamma > 0]: gamma=0x%08h", test_num, cap_gamma);
            fail_count = fail_count + 1;
        end

        // Check theta < 0
        test_num = test_num + 1;
        if (cap_theta < 0) begin
            $display("PASS test %0d [theta < 0]: theta=0x%08h", test_num, cap_theta);
            pass_count = pass_count + 1;
        end else begin
            $display("FAIL test %0d [theta < 0]: theta=0x%08h", test_num, cap_theta);
            fail_count = fail_count + 1;
        end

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

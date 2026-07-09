`timescale 1ns/1ps

module tb_binom_pricer;

    parameter WIDTH   = 32;
    parameter FRAC    = 16;
    parameter N_STEPS = 8;

    reg                       clk, rst_n;
    reg  signed [WIDTH-1:0]   spot, strike, up_factor, down_factor, discount;
    reg                       is_call;
    reg                       valid_in;
    wire signed [WIDTH-1:0]   option_price;
    wire                      valid_out;

    binom_pricer #(
        .WIDTH(WIDTH), .FRAC(FRAC), .N_STEPS(N_STEPS)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .spot(spot), .strike(strike),
        .up_factor(up_factor), .down_factor(down_factor),
        .discount(discount), .is_call(is_call),
        .valid_in(valid_in),
        .option_price(option_price), .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    reg signed [WIDTH-1:0] cap_price;

    task run_pricer;
        input signed [WIDTH-1:0] s, k, u, d, disc;
        input call;
        begin
            @(posedge clk);
            spot        <= s;
            strike      <= k;
            up_factor   <= u;
            down_factor <= d;
            discount    <= disc;
            is_call     <= call;
            valid_in    <= 1'b1;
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
            cap_price = option_price;
        end
    endtask

    task check_tolerance;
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
                    $display("PASS test %0d [%0s]: got 0x%08h exp 0x%08h diff=%0d tol=%0d",
                             test_num, test_name, cap_price, expected, diff, tolerance);
                    pass_count = pass_count + 1;
                end else begin
                    $display("FAIL test %0d [%0s]: got 0x%08h exp 0x%08h diff=%0d tol=%0d",
                             test_num, test_name, cap_price, expected, diff, tolerance);
                    fail_count = fail_count + 1;
                end
            end
        end
    endtask

    task check_range;
        input signed [WIDTH-1:0] lo;
        input signed [WIDTH-1:0] hi;
        input [8*48-1:0] test_name;
        begin
            test_num = test_num + 1;
            if (cap_price >= lo && cap_price <= hi) begin
                $display("PASS test %0d [%0s]: got 0x%08h in [0x%08h, 0x%08h]",
                         test_num, test_name, cap_price, lo, hi);
                pass_count = pass_count + 1;
            end else begin
                $display("FAIL test %0d [%0s]: got 0x%08h NOT in [0x%08h, 0x%08h]",
                         test_num, test_name, cap_price, lo, hi);
                fail_count = fail_count + 1;
            end
        end
    endtask

    // Fixed-point multiply helper (for testbench calculations)
    function signed [WIDTH-1:0] fp_mul;
        input signed [WIDTH-1:0] a;
        input signed [WIDTH-1:0] b;
        reg signed [2*WIDTH-1:0] tmp;
        begin
            tmp = a * b;
            fp_mul = tmp[WIDTH-1+FRAC:FRAC];
        end
    endfunction

    reg signed [WIDTH-1:0] call_price_saved;
    reg signed [WIDTH-1:0] put_price_saved;

    initial begin
        clk = 0; rst_n = 0; valid_in = 0;
        spot = 0; strike = 0; up_factor = 0; down_factor = 0;
        discount = 0; is_call = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // ============================================================
        // Tests 1-2: ATM Call & Put, then verify put-call parity
        // S=100, K=100, u=1.1, d=0.9, disc=0.95
        // Put-call parity: C - P = S - K*disc^N
        // disc^8 = 0.95^8 ≈ 0.6634
        // S - K*disc^8 = 100 - 66.34 = 33.66
        // ============================================================
        run_pricer(32'sh00640000, 32'sh00640000, 32'sh0001199A,
                   32'sh0000E666, 32'sh0000F333, 1'b1);
        // Call price should be in [20, 50] range
        check_range(32'sh00140000, 32'sh00320000, "ATM call S=K=100");
        call_price_saved = cap_price;

        run_pricer(32'sh00640000, 32'sh00640000, 32'sh0001199A,
                   32'sh0000E666, 32'sh0000F333, 1'b0);
        // Put price should be in [0, 15] range
        check_range(32'sh00000000, 32'sh000F0000, "ATM put S=K=100");
        put_price_saved = cap_price;

        // Test 3: Put-call parity: C - P ≈ S - K*disc^N
        // disc^N computed in fixed-point:
        begin : parity_check
            reg signed [WIDTH-1:0] disc_n;
            reg signed [WIDTH-1:0] lhs;  // C - P
            reg signed [WIDTH-1:0] rhs;  // S - K*disc^N
            reg signed [WIDTH-1:0] parity_diff;
            integer i;
            // Compute disc^8 iteratively
            disc_n = 32'sh0000F333; // disc = 0.95
            for (i = 1; i < N_STEPS; i = i + 1)
                disc_n = fp_mul(disc_n, 32'sh0000F333);
            lhs = call_price_saved - put_price_saved;
            rhs = 32'sh00640000 - fp_mul(32'sh00640000, disc_n); // S - K*disc^N
            parity_diff = lhs - rhs;
            if (parity_diff < 0) parity_diff = -parity_diff;
            test_num = test_num + 1;
            // Allow 5% of S tolerance for fixed-point rounding across many steps
            // 5% * 100 * 65536 = 327680 = 0x50000
            if (parity_diff <= 32'sh00050000) begin
                $display("PASS test %0d [put-call parity]: C-P=0x%08h, S-K*d^N=0x%08h, diff=%0d",
                         test_num, lhs, rhs, parity_diff);
                pass_count = pass_count + 1;
            end else begin
                $display("FAIL test %0d [put-call parity]: C-P=0x%08h, S-K*d^N=0x%08h, diff=%0d",
                         test_num, lhs, rhs, parity_diff);
                fail_count = fail_count + 1;
            end
        end

        // ============================================================
        // Test 4: Deep ITM call, S=150, K=100
        // Option value >= intrinsic value = 50
        // ============================================================
        run_pricer(32'sh00960000, 32'sh00640000, 32'sh0001199A,
                   32'sh0000E666, 32'sh0000F333, 1'b1);
        check_range(32'sh00320000, 32'sh00960000, "deep ITM call S=150 K=100");

        // ============================================================
        // Test 5: Deep OTM put, S=200, K=50 → nearly worthless
        // ============================================================
        run_pricer(32'sh00C80000, 32'sh00320000, 32'sh0001199A,
                   32'sh0000E666, 32'sh0000F333, 1'b0);
        check_range(32'sh00000000, 32'sh00030000, "deep OTM put S=200 K=50");

        // ============================================================
        // Test 6: OTM call, S=80, K=100 — has time value only
        // 80.0 = 0x00500000
        // ============================================================
        run_pricer(32'sh00500000, 32'sh00640000, 32'sh0001199A,
                   32'sh0000E666, 32'sh0000F333, 1'b1);
        check_range(32'sh00010000, 32'sh00280000, "OTM call S=80 K=100");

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

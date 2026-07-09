`timescale 1ns/1ps

module tb_tick_accum;

    parameter WIDTH     = 24;
    parameter FRAC      = 8;
    parameter TICK_SIZE = 24'sh000010;  // 0.0625 in Q15.8

    reg                      clk, rst_n;
    reg  signed [WIDTH-1:0]  price_in;
    reg                      valid_in;
    reg  [WIDTH-1:0]         tick_size;
    wire signed [WIDTH-1:0]  accum_out;
    wire [15:0]              tick_count;
    wire                     valid_out;

    tick_accum #(
        .WIDTH(WIDTH), .FRAC(FRAC), .TICK_SIZE(TICK_SIZE)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .price_in(price_in), .valid_in(valid_in),
        .tick_size(tick_size),
        .accum_out(accum_out), .tick_count(tick_count),
        .valid_out(valid_out)
    );

    // Clock: 10ns period
    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    // Helper: feed a price pulse for one cycle, then wait for outputs to settle
    // After this task, outputs reflect the result of processing price_in.
    task feed_price;
        input signed [WIDTH-1:0] p;
        begin
            @(posedge clk);
            price_in = p;       // blocking — visible immediately
            valid_in = 1'b1;
            @(posedge clk);     // DUT samples valid_in=1 here, registers update
            valid_in = 1'b0;
            #1;                 // small delay to let NBA settle
        end
    endtask

    task check_tick;
        input signed [WIDTH-1:0] exp_accum;
        input [15:0]             exp_tc;
        begin
            test_num = test_num + 1;
            if (accum_out !== exp_accum || tick_count !== exp_tc || valid_out !== 1'b1) begin
                $display("FAIL test %0d: accum=%h(exp %h) tc=%0d(exp %0d) vout=%b(exp 1)",
                         test_num, accum_out, exp_accum, tick_count, exp_tc, valid_out);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    task check_no_tick;
        input signed [WIDTH-1:0] exp_accum;
        input [15:0]             exp_tc;
        begin
            test_num = test_num + 1;
            if (accum_out !== exp_accum || tick_count !== exp_tc || valid_out !== 1'b0) begin
                $display("FAIL test %0d: accum=%h(exp %h) tc=%0d(exp %0d) vout=%b(exp 0)",
                         test_num, accum_out, exp_accum, tick_count, exp_tc, valid_out);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // tick_size = 16 = 0.0625 in Q15.8
    // Prices in Q15.8: integer part << 8
    // 100.0    = 25600 = 24'sh006400
    // 100.125  = 25632 = 24'sh006420
    // 100.0625 = 25616 = 24'sh006410
    // 99.0     = 25344 = 24'sh006300

    initial begin
        clk = 0; rst_n = 0; valid_in = 0;
        price_in = 0;
        tick_size = TICK_SIZE;  // 16 = 0.0625

        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Test 1: First sample -- initializes last_price, no tick crossing
        // price = 100.0
        feed_price(24'sh006400);
        check_no_tick(24'sh000000, 16'd0);

        // Test 2: Price moves up by 0.125 (2 ticks) -- tick crossing
        // delta = +0.125 = +32, num_ticks = 2, aligned = 32
        // accum = 0 + 32 = 32, tick_count = 1
        feed_price(24'sh006420);
        check_tick(24'sh000020, 16'd1);

        // Test 3: Sub-tick movement -- no update
        // price = 100.15625 (25640), delta from snapped 100.125 (25632) = 8 < 16
        feed_price(24'sh006428);
        check_no_tick(24'sh000020, 16'd1);

        // Test 4: Another tick up -- price = 100.25 (25664)
        // delta from snapped 100.125 (25632) = 32, num_ticks = 2
        // accum = 32 + 32 = 64, tick_count = 2
        feed_price(24'sh006440);
        check_tick(24'sh000040, 16'd2);

        // Test 5: Price drops by one tick -- price = 100.1875 (25648)
        // delta from snapped 100.25 (25664) = -16, num_ticks = 1
        // accum = 64 + (-16) = 48, tick_count = 3
        feed_price(24'sh006430);
        check_tick(24'sh000030, 16'd3);

        // Test 6: Price drops by 3 ticks -- price = 100.0 (25600)
        // delta from snapped 100.1875 (25648) = -48, num_ticks = 3
        // aligned = -48, accum = 48 + (-48) = 0, tick_count = 4
        feed_price(24'sh006400);
        check_tick(24'sh000000, 16'd4);

        // Test 7: Sub-tick noise (just below threshold)
        // price = 100.0 + 15/256 (= 100.05859375), 25615
        // delta = 15 < 16, no crossing
        feed_price(24'sh00640F);
        check_no_tick(24'sh000000, 16'd4);

        // Test 8: Exactly one tick up from last_price (still 100.0)
        // price = 100.0625 = 25616
        // delta = 16 >= 16, num_ticks = 1, aligned = 16
        // accum = 0 + 16 = 16, tick_count = 5
        feed_price(24'sh006410);
        check_tick(24'sh000010, 16'd5);

        // Test 9: Large negative movement -- price = 99.0
        // 99.0 = 25344 = 24'sh006300
        // delta from snapped 100.0625 (25616) = 25344 - 25616 = -272
        // num_ticks = 272 / 16 = 17, aligned = 17*16 = 272
        // accum = 16 + (-272) = -256 = 24'shFFFF00, tick_count = 6
        feed_price(24'sh006300);
        check_tick(24'shFFFF00, 16'd6);

        // Test 10: Reset test
        @(posedge clk);
        rst_n = 0;
        @(posedge clk);
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);
        #1;

        // After reset, everything should be zero
        test_num = test_num + 1;
        if (accum_out !== 24'sh000000 || tick_count !== 16'd0 || valid_out !== 1'b0) begin
            $display("FAIL test %0d: reset state wrong", test_num);
            fail_count = fail_count + 1;
        end else begin
            pass_count = pass_count + 1;
        end

        // Test 11: First sample after reset
        feed_price(24'sh006400);
        check_no_tick(24'sh000000, 16'd0);

        // Test 12: Tick crossing after reset
        feed_price(24'sh006420);
        check_tick(24'sh000020, 16'd1);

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

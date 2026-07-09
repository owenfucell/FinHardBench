`timescale 1ns/1ps

module tb_price_guard;

    parameter WIDTH = 24;
    parameter FRAC  = 8;

    reg  [WIDTH-1:0] current_price, reference_price, threshold;
    wire             alert;

    price_guard #(.WIDTH(WIDTH), .FRAC(FRAC)) dut (
        .current_price(current_price),
        .reference_price(reference_price),
        .threshold(threshold),
        .alert(alert)
    );

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input exp_alert;
        begin
            test_num = test_num + 1;
            if (alert !== exp_alert) begin
                $display("FAIL test %0d: cur=%h ref=%h thresh=%h -> alert=%b(exp %b)",
                         test_num, current_price, reference_price, threshold, alert, exp_alert);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Prices in Q15.8: value * 256
    // 100.0 = 0x006400, 101.0 = 0x006500, 105.0 = 0x006900
    // 95.0  = 0x005F00, 90.0  = 0x005A00
    // 5.0   = 0x000500, 10.0  = 0x000A00

    initial begin
        // Test 1: Normal price, within threshold
        // current=101.0, ref=100.0, threshold=5.0 -> diff=1.0, no alert
        current_price = 24'h006500; reference_price = 24'h006400; threshold = 24'h000500;
        #10;
        check(1'b0);

        // Test 2: Price spike up, exceeds threshold
        // current=110.0=0x006E00, ref=100.0, threshold=5.0 -> diff=10.0 > 5.0, alert
        current_price = 24'h006E00; reference_price = 24'h006400; threshold = 24'h000500;
        #10;
        check(1'b1);

        // Test 3: Price crash down, exceeds threshold
        // current=90.0, ref=100.0, threshold=5.0 -> diff=10.0 > 5.0, alert
        current_price = 24'h005A00; reference_price = 24'h006400; threshold = 24'h000500;
        #10;
        check(1'b1);

        // Test 4: Exactly at threshold (no alert, need strictly greater)
        // current=105.0, ref=100.0, threshold=5.0 -> diff=5.0 == 5.0, no alert
        current_price = 24'h006900; reference_price = 24'h006400; threshold = 24'h000500;
        #10;
        check(1'b0);

        // Test 5: Just above threshold
        // current=105.5=0x006980, ref=100.0, threshold=5.0 -> diff=5.5 > 5.0, alert
        current_price = 24'h006980; reference_price = 24'h006400; threshold = 24'h000500;
        #10;
        check(1'b1);

        // Test 6: Same price, no alert
        current_price = 24'h006400; reference_price = 24'h006400; threshold = 24'h000500;
        #10;
        check(1'b0);

        // Test 7: Large threshold, no alert
        // current=90.0, ref=100.0, threshold=10.0 -> diff=10.0 == 10.0, no alert
        current_price = 24'h005A00; reference_price = 24'h006400; threshold = 24'h000A00;
        #10;
        check(1'b0);

        // Test 8: Zero threshold, any difference triggers alert
        current_price = 24'h006500; reference_price = 24'h006400; threshold = 24'h000000;
        #10;
        check(1'b1);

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

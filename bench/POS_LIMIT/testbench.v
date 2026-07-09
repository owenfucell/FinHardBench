`timescale 1ns/1ps

module tb_pos_limit;

    parameter WIDTH = 32;

    reg  signed [WIDTH-1:0] current_pos;
    reg  [WIDTH-1:0]        order_qty;
    reg                     is_buy;
    reg  [WIDTH-1:0]        limit;
    wire                    allow, reject;

    pos_limit #(.WIDTH(WIDTH)) dut (
        .current_pos(current_pos),
        .order_qty(order_qty),
        .is_buy(is_buy),
        .limit(limit),
        .allow(allow), .reject(reject)
    );

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check;
        input exp_allow;
        input exp_reject;
        begin
            test_num = test_num + 1;
            if (allow !== exp_allow || reject !== exp_reject) begin
                $display("FAIL test %0d: pos=%0d qty=%0d buy=%b limit=%0d -> allow=%b(exp %b) reject=%b(exp %b)",
                         test_num, current_pos, order_qty, is_buy, limit,
                         allow, exp_allow, reject, exp_reject);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    initial begin
        // Test 1: Zero position, buy 50, limit 100 -> allow (new_pos = 50)
        current_pos = 32'sd0; order_qty = 32'd50; is_buy = 1; limit = 32'd100;
        #10;
        check(1'b1, 1'b0);

        // Test 2: Position 90, buy 20, limit 100 -> reject (new_pos = 110)
        current_pos = 32'sd90; order_qty = 32'd20; is_buy = 1; limit = 32'd100;
        #10;
        check(1'b0, 1'b1);

        // Test 3: Position 90, buy 10, limit 100 -> allow (new_pos = 100, |100| <= 100)
        current_pos = 32'sd90; order_qty = 32'd10; is_buy = 1; limit = 32'd100;
        #10;
        check(1'b1, 1'b0);

        // Test 4: Position -50, sell 60, limit 100 -> reject (new_pos = -110)
        current_pos = -32'sd50; order_qty = 32'd60; is_buy = 0; limit = 32'd100;
        #10;
        check(1'b0, 1'b1);

        // Test 5: Position -50, sell 40, limit 100 -> allow (new_pos = -90)
        current_pos = -32'sd50; order_qty = 32'd40; is_buy = 0; limit = 32'd100;
        #10;
        check(1'b1, 1'b0);

        // Test 6: Position 100, sell 50, limit 100 -> allow (new_pos = 50)
        current_pos = 32'sd100; order_qty = 32'd50; is_buy = 0; limit = 32'd100;
        #10;
        check(1'b1, 1'b0);

        // Test 7: Position 0, buy 101, limit 100 -> reject (new_pos = 101)
        current_pos = 32'sd0; order_qty = 32'd101; is_buy = 1; limit = 32'd100;
        #10;
        check(1'b0, 1'b1);

        // Test 8: Position -100, buy 50, limit 100 -> allow (new_pos = -50)
        current_pos = -32'sd100; order_qty = 32'd50; is_buy = 1; limit = 32'd100;
        #10;
        check(1'b1, 1'b0);

        // Test 9: Exactly at limit, sell 1 -> reject (new_pos = -101)
        current_pos = -32'sd100; order_qty = 32'd1; is_buy = 0; limit = 32'd100;
        #10;
        check(1'b0, 1'b1);

        // Test 10: Position 0, sell 100, limit 100 -> allow (new_pos = -100)
        current_pos = 32'sd0; order_qty = 32'd100; is_buy = 0; limit = 32'd100;
        #10;
        check(1'b1, 1'b0);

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

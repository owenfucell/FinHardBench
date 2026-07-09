`timescale 1ns/1ps

module tb_fast_msg_decoder;

    reg        clk, rst_n;
    reg  [7:0] byte_in;
    reg        byte_valid;
    wire [31:0] field0, field1, field2, field3;
    wire        msg_valid;
    wire [2:0]  field_count;

    fast_msg_decoder dut (
        .clk(clk), .rst_n(rst_n),
        .byte_in(byte_in), .byte_valid(byte_valid),
        .field0(field0), .field1(field1),
        .field2(field2), .field3(field3),
        .msg_valid(msg_valid), .field_count(field_count)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;
    integer timeout_cnt;

    task send_byte;
        input [7:0] b;
        begin
            @(posedge clk);
            #1;
            byte_in    = b;
            byte_valid = 1'b1;
            @(posedge clk);
            #1;
            byte_valid = 1'b0;
        end
    endtask

    task wait_msg_valid;
        begin
            timeout_cnt = 0;
            while (!msg_valid && timeout_cnt < 50) begin
                @(posedge clk);
                timeout_cnt = timeout_cnt + 1;
            end
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; byte_in = 0; byte_valid = 0;
        #20; rst_n = 1;
        @(posedge clk); #1;

        // =====================================================
        // Test 1: Single field message
        // field0 = 5 (byte 0x85: stop=1, data=5), delimiter 0x00
        // =====================================================
        send_byte(8'h85);  // field0 = 5
        send_byte(8'h00);  // delimiter
        wait_msg_valid;

        test_num = test_num + 1;
        if (msg_valid && field_count == 3'd1 && field0 == 32'd5) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: single field msg", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: single field — valid=%b cnt=%0d f0=%0d",
                     test_num, msg_valid, field_count, field0);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 2: Two field message
        // field0 = 5 (0x85), field1 = 130 (0x01, 0x82: (1<<7)|2=130)
        // =====================================================
        send_byte(8'h85);  // field0 = 5
        send_byte(8'h01);  // field1 continuation: data=1
        send_byte(8'h82);  // field1 stop: data=2, total=(1<<7)|2=130
        send_byte(8'h00);  // delimiter
        wait_msg_valid;

        test_num = test_num + 1;
        if (msg_valid && field_count == 3'd2 &&
            field0 == 32'd5 && field1 == 32'd130) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: two field msg", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: two field — valid=%b cnt=%0d f0=%0d f1=%0d",
                     test_num, msg_valid, field_count, field0, field1);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 3: Three field message
        // field0 = 0 (0x80), field1 = 127 (0xFF), field2 = 255 (0x01, 0xFF)
        // field2: (1<<7)|127 = 128+127 = 255
        // =====================================================
        send_byte(8'h80);  // field0 = 0
        send_byte(8'hFF);  // field1 = 127
        send_byte(8'h01);  // field2 cont: data=1
        send_byte(8'hFF);  // field2 stop: data=127, total=(1<<7)|127=255
        send_byte(8'h00);  // delimiter
        wait_msg_valid;

        test_num = test_num + 1;
        if (msg_valid && field_count == 3'd3 &&
            field0 == 32'd0 && field1 == 32'd127 && field2 == 32'd255) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: three field msg", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: three field — valid=%b cnt=%0d f0=%0d f1=%0d f2=%0d",
                     test_num, msg_valid, field_count, field0, field1, field2);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 4: Four field message
        // field0 = 10 (0x8A)
        // field1 = 20 (0x94)
        // field2 = 30 (0x9E)
        // field3 = 16384 (0x01, 0x00, 0x80: (1<<14)|(0<<7)|0 = 16384)
        // =====================================================
        send_byte(8'h8A);  // field0 = 10
        send_byte(8'h94);  // field1 = 20
        send_byte(8'h9E);  // field2 = 30
        send_byte(8'h01);  // field3 cont: data=1
        send_byte(8'h00);  // field3 cont: data=0
        send_byte(8'h80);  // field3 stop: data=0, total=(1<<14)=16384
        send_byte(8'h00);  // delimiter
        wait_msg_valid;

        test_num = test_num + 1;
        if (msg_valid && field_count == 3'd4 &&
            field0 == 32'd10 && field1 == 32'd20 &&
            field2 == 32'd30 && field3 == 32'd16384) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: four field msg", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: four field — valid=%b cnt=%0d f0=%0d f1=%0d f2=%0d f3=%0d",
                     test_num, msg_valid, field_count, field0, field1, field2, field3);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 5: Back-to-back messages
        // Message A: field0=42 (0xAA: data=0x2A=42)
        // Message B: field0=1, field1=2
        // =====================================================
        send_byte(8'hAA);  // field0 = 42
        send_byte(8'h00);  // delimiter
        wait_msg_valid;

        test_num = test_num + 1;
        if (msg_valid && field_count == 3'd1 && field0 == 32'd42) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: back-to-back msg A", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: b2b msg A — valid=%b cnt=%0d f0=%0d",
                     test_num, msg_valid, field_count, field0);
        end

        @(posedge clk); @(posedge clk); #1;

        send_byte(8'h81);  // field0 = 1
        send_byte(8'h82);  // field1 = 2
        send_byte(8'h00);  // delimiter
        wait_msg_valid;

        test_num = test_num + 1;
        if (msg_valid && field_count == 3'd2 &&
            field0 == 32'd1 && field1 == 32'd2) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: back-to-back msg B", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: b2b msg B — valid=%b cnt=%0d f0=%0d f1=%0d",
                     test_num, msg_valid, field_count, field0, field1);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 7: Multi-byte field value check
        // field0 = 7365 (0x39, 0xC5: (0x39<<7)|0x45 = 7365)
        // field1 = 2097152 (0x01, 0x00, 0x00, 0x80)
        // =====================================================
        send_byte(8'h39);  // field0 cont
        send_byte(8'hC5);  // field0 stop: (0x39<<7)|0x45 = 7365
        send_byte(8'h01);  // field1 cont
        send_byte(8'h00);  // field1 cont
        send_byte(8'h00);  // field1 cont
        send_byte(8'h80);  // field1 stop: (1<<21) = 2097152
        send_byte(8'h00);  // delimiter
        wait_msg_valid;

        test_num = test_num + 1;
        if (msg_valid && field_count == 3'd2 &&
            field0 == 32'd7365 && field1 == 32'd2097152) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: multi-byte fields", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: multi-byte — valid=%b cnt=%0d f0=%0d(exp 7365) f1=%0d(exp 2097152)",
                     test_num, msg_valid, field_count, field0, field1);
        end

        // Summary
        #20;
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

`timescale 1ns/1ps

module tb_fast_field_decoder;

    reg        clk, rst_n;
    reg  [7:0] byte_in;
    reg        byte_valid;
    wire [31:0] field_value;
    wire        field_valid;
    wire [2:0]  field_len;

    fast_field_decoder dut (
        .clk(clk), .rst_n(rst_n),
        .byte_in(byte_in), .byte_valid(byte_valid),
        .field_value(field_value), .field_valid(field_valid),
        .field_len(field_len)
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

    task wait_field_valid;
        begin
            timeout_cnt = 0;
            while (!field_valid && timeout_cnt < 20) begin
                @(posedge clk);
                timeout_cnt = timeout_cnt + 1;
            end
        end
    endtask

    task check_field;
        input [31:0] exp_val;
        input [2:0]  exp_len;
        begin
            test_num = test_num + 1;
            if (!field_valid) begin
                $display("FAIL test %0d: field_valid timeout", test_num);
                fail_count = fail_count + 1;
            end else if (field_value !== exp_val || field_len !== exp_len) begin
                $display("FAIL test %0d: value=%h(exp %h) len=%0d(exp %0d)",
                         test_num, field_value, exp_val, field_len, exp_len);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
            @(posedge clk); // move past field_valid
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; byte_in = 0; byte_valid = 0;
        #20; rst_n = 1;
        @(posedge clk); #1;

        // Test 1: Single byte — 0x85 → value = 5, len = 1
        send_byte(8'h85);
        wait_field_valid;
        check_field(32'd5, 3'd1);

        // Test 2: Single byte — 0x80 → value = 0, len = 1
        send_byte(8'h80);
        wait_field_valid;
        check_field(32'd0, 3'd1);

        // Test 3: Single byte — 0xFF → value = 127, len = 1
        send_byte(8'hFF);
        wait_field_valid;
        check_field(32'd127, 3'd1);

        // Test 4: Two bytes — 0x01, 0x80 → (1<<7)|0 = 128, len = 2
        send_byte(8'h01);
        send_byte(8'h80);
        wait_field_valid;
        check_field(32'd128, 3'd2);

        // Test 5: Two bytes — 0x39, 0xC5 → (0x39<<7)|0x45 = 7365, len = 2
        send_byte(8'h39);
        send_byte(8'hC5);
        wait_field_valid;
        check_field(32'h1CC5, 3'd2);

        // Test 6: Three bytes — 0x01, 0x00, 0x80 → 16384, len = 3
        send_byte(8'h01);
        send_byte(8'h00);
        send_byte(8'h80);
        wait_field_valid;
        check_field(32'd16384, 3'd3);

        // Test 7: Four bytes — 0x01, 0x00, 0x00, 0x80 → 2097152, len = 4
        send_byte(8'h01);
        send_byte(8'h00);
        send_byte(8'h00);
        send_byte(8'h80);
        wait_field_valid;
        check_field(32'd2097152, 3'd4);

        // Test 8: Back-to-back single byte fields
        send_byte(8'h83);  // value = 3
        wait_field_valid;
        check_field(32'd3, 3'd1);

        send_byte(8'h8A);  // value = 10
        wait_field_valid;
        check_field(32'd10, 3'd1);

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

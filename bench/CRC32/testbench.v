`timescale 1ns/1ps

module tb_crc32;

    parameter BUS_WIDTH = 8;

    reg                  clk, rst_n;
    reg  [BUS_WIDTH-1:0] data_in;
    reg                  data_valid;
    reg                  data_last;
    wire [31:0]          crc_out;
    wire                 crc_valid;

    crc32_calc #(.BUS_WIDTH(BUS_WIDTH)) dut (
        .clk(clk), .rst_n(rst_n),
        .data_in(data_in), .data_valid(data_valid),
        .data_last(data_last),
        .crc_out(crc_out), .crc_valid(crc_valid)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    // Send one byte (not last). Drives on negedge, holds for one cycle.
    task send_byte;
        input [7:0] b;
        begin
            @(negedge clk);
            data_in    = b;
            data_valid = 1;
            data_last  = 0;
            @(negedge clk);
            data_valid = 0;
        end
    endtask

    // Send last byte, then immediately check result at the negedge
    // when crc_valid is expected to be high.
    // Timeline:
    //   negedge[N]:   drive data_in, data_valid=1, data_last=1
    //   posedge[N]:   DUT samples, registers crc_valid<=1, crc_out<=result, crc_state<=init
    //   negedge[N+1]: crc_valid=1 and crc_out=result are visible; deassert inputs
    task send_last_and_check;
        input [7:0]      b;
        input [31:0]     expected;
        input [8*32-1:0] test_name;
        begin
            @(negedge clk);
            data_in    = b;
            data_valid = 1;
            data_last  = 1;
            @(negedge clk);
            // Now crc_valid and crc_out should be registered from posedge
            test_num = test_num + 1;
            if (!crc_valid) begin
                $display("FAIL test %0d (%0s): crc_valid not asserted", test_num, test_name);
                fail_count = fail_count + 1;
            end else if (crc_out !== expected) begin
                $display("FAIL test %0d (%0s): crc_out=0x%08X (expected 0x%08X)", test_num, test_name, crc_out, expected);
                fail_count = fail_count + 1;
            end else begin
                $display("PASS test %0d (%0s): crc_out=0x%08X", test_num, test_name, crc_out);
                pass_count = pass_count + 1;
            end
            data_valid = 0;
            data_last  = 0;
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; data_valid = 0; data_last = 0; data_in = 0;
        @(negedge clk); @(negedge clk);
        rst_n = 1;
        @(negedge clk);

        // -------------------------------------------------------
        // Test 1: CRC32("123456789") = 0xCBF43926
        // -------------------------------------------------------
        send_byte(8'h31);  // '1'
        send_byte(8'h32);  // '2'
        send_byte(8'h33);  // '3'
        send_byte(8'h34);  // '4'
        send_byte(8'h35);  // '5'
        send_byte(8'h36);  // '6'
        send_byte(8'h37);  // '7'
        send_byte(8'h38);  // '8'
        send_last_and_check(8'h39, 32'hCBF43926, "CRC32(123456789)");

        // -------------------------------------------------------
        // Test 2: CRC32("A") = 0xD3D99E8B
        // -------------------------------------------------------
        send_last_and_check(8'h41, 32'hD3D99E8B, "CRC32(A)");

        // -------------------------------------------------------
        // Test 3: CRC32("a") = 0xE8B7BE43
        // -------------------------------------------------------
        send_last_and_check(8'h61, 32'hE8B7BE43, "CRC32(a)");

        // -------------------------------------------------------
        // Test 4: CRC32("AAPL") = 0xB665575C
        // -------------------------------------------------------
        send_byte(8'h41);  // 'A'
        send_byte(8'h41);  // 'A'
        send_byte(8'h50);  // 'P'
        send_last_and_check(8'h4C, 32'hB665575C, "CRC32(AAPL)");

        // -------------------------------------------------------
        // Test 5: CRC32("test") = 0xD87F7E0C
        // -------------------------------------------------------
        send_byte(8'h74);  // 't'
        send_byte(8'h65);  // 'e'
        send_byte(8'h73);  // 's'
        send_last_and_check(8'h74, 32'hD87F7E0C, "CRC32(test)");

        // -------------------------------------------------------
        // Test 6: Reset and re-verify CRC32("123456789")
        // -------------------------------------------------------
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        send_byte(8'h31);
        send_byte(8'h32);
        send_byte(8'h33);
        send_byte(8'h34);
        send_byte(8'h35);
        send_byte(8'h36);
        send_byte(8'h37);
        send_byte(8'h38);
        send_last_and_check(8'h39, 32'hCBF43926, "CRC32(123456789) after reset");

        // -------------------------------------------------------
        // Test 7-8: Back-to-back frames without reset
        // CRC32("AB") = 0x30694C07, CRC32("CD") = 0xEB3C8BB0
        // -------------------------------------------------------
        send_byte(8'h41);      // 'A'
        send_last_and_check(8'h42, 32'h30694C07, "CRC32(AB)");

        send_byte(8'h43);      // 'C'
        send_last_and_check(8'h44, 32'hEB3C8BB0, "CRC32(CD)");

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

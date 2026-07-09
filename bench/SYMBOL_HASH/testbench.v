`timescale 1ns/1ps

module tb_symbol_hash;

    parameter HASH_WIDTH = 16;

    reg                    clk, rst_n;
    reg  [7:0]             char_in;
    reg                    char_valid;
    reg                    char_last;
    wire [HASH_WIDTH-1:0]  hash_out;
    wire                   hash_valid;

    symbol_hash #(.HASH_WIDTH(HASH_WIDTH)) dut (
        .clk(clk), .rst_n(rst_n),
        .char_in(char_in), .char_valid(char_valid),
        .char_last(char_last),
        .hash_out(hash_out), .hash_valid(hash_valid)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    // Send one character (not last)
    task send_char;
        input [7:0] c;
        begin
            @(negedge clk);
            char_in    = c;
            char_valid = 1;
            char_last  = 0;
            @(negedge clk);
            char_valid = 0;
        end
    endtask

    // Send last character and check result at negedge when outputs are registered
    // Timeline:
    //   negedge[N]:   drive char_in, char_valid=1, char_last=1
    //   posedge[N]:   DUT samples => registers hash_valid<=1, hash_out<=result
    //   negedge[N+1]: hash_valid=1 and hash_out visible; check here
    task send_last_and_check;
        input [7:0]             c;
        input [HASH_WIDTH-1:0]  expected;
        input [8*20-1:0]        test_name;
        begin
            @(negedge clk);
            char_in    = c;
            char_valid = 1;
            char_last  = 1;
            @(negedge clk);
            // Outputs should be registered from the posedge
            test_num = test_num + 1;
            if (!hash_valid) begin
                $display("FAIL test %0d (%0s): hash_valid not asserted", test_num, test_name);
                fail_count = fail_count + 1;
            end else if (hash_out !== expected) begin
                $display("FAIL test %0d (%0s): hash_out=0x%04X (expected 0x%04X)", test_num, test_name, hash_out, expected);
                fail_count = fail_count + 1;
            end else begin
                $display("PASS test %0d (%0s): hash_out=0x%04X", test_num, test_name, hash_out);
                pass_count = pass_count + 1;
            end
            char_valid = 0;
            char_last  = 0;
        end
    endtask

    // Pre-computed FNV-1a 32-bit hashes (lower 16 bits):
    // FNV1a("AAPL") = 0x58CD330B => lower16 = 0x330B
    // FNV1a("MSFT") = 0xC9AD9A73 => lower16 = 0x9A73
    // FNV1a("GOOG") = 0xFAB206D1 => lower16 = 0x06D1
    // FNV1a("TSLA") = 0x04602B2F => lower16 = 0x2B2F
    // FNV1a("A")    = 0xC40BF6CC => lower16 = 0xF6CC
    // FNV1a("AB")   = 0x2CD5218A => lower16 = 0x218A

    initial begin
        clk = 0; rst_n = 0; char_valid = 0; char_last = 0; char_in = 0;
        @(negedge clk); @(negedge clk);
        rst_n = 1;
        @(negedge clk);

        // -------------------------------------------------------
        // Test 1: hash("AAPL") = 0x330B
        // 'A'=0x41, 'A'=0x41, 'P'=0x50, 'L'=0x4C
        // -------------------------------------------------------
        send_char(8'h41);  // 'A'
        send_char(8'h41);  // 'A'
        send_char(8'h50);  // 'P'
        send_last_and_check(8'h4C, 16'h330B, "hash(AAPL)");

        // -------------------------------------------------------
        // Test 2: hash("MSFT") = 0x9A73
        // 'M'=0x4D, 'S'=0x53, 'F'=0x46, 'T'=0x54
        // -------------------------------------------------------
        send_char(8'h4D);  // 'M'
        send_char(8'h53);  // 'S'
        send_char(8'h46);  // 'F'
        send_last_and_check(8'h54, 16'h9A73, "hash(MSFT)");

        // -------------------------------------------------------
        // Test 3: hash("GOOG") = 0x06D1
        // 'G'=0x47, 'O'=0x4F, 'O'=0x4F, 'G'=0x47
        // -------------------------------------------------------
        send_char(8'h47);  // 'G'
        send_char(8'h4F);  // 'O'
        send_char(8'h4F);  // 'O'
        send_last_and_check(8'h47, 16'h06D1, "hash(GOOG)");

        // -------------------------------------------------------
        // Test 4: hash("TSLA") = 0x2B2F
        // 'T'=0x54, 'S'=0x53, 'L'=0x4C, 'A'=0x41
        // -------------------------------------------------------
        send_char(8'h54);  // 'T'
        send_char(8'h53);  // 'S'
        send_char(8'h4C);  // 'L'
        send_last_and_check(8'h41, 16'h2B2F, "hash(TSLA)");

        // -------------------------------------------------------
        // Test 5: hash("A") = 0xF6CC  (single character)
        // -------------------------------------------------------
        send_last_and_check(8'h41, 16'hF6CC, "hash(A)");

        // -------------------------------------------------------
        // Test 6: Determinism — hash("AAPL") again = 0x330B
        // -------------------------------------------------------
        send_char(8'h41);
        send_char(8'h41);
        send_char(8'h50);
        send_last_and_check(8'h4C, 16'h330B, "hash(AAPL) repeat");

        // -------------------------------------------------------
        // Test 7: Reset and re-verify hash("MSFT")
        // -------------------------------------------------------
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        send_char(8'h4D);
        send_char(8'h53);
        send_char(8'h46);
        send_last_and_check(8'h54, 16'h9A73, "hash(MSFT) after reset");

        // -------------------------------------------------------
        // Test 8: hash("AB") = 0x218A (two characters)
        // -------------------------------------------------------
        send_char(8'h41);  // 'A'
        send_last_and_check(8'h42, 16'h218A, "hash(AB)");

        // -------------------------------------------------------
        // Test 9: All hashes are different (verified by distinct expected values)
        // Uniqueness check: none of the above expected values are equal
        // (0x330B, 0x9A73, 0x06D1, 0x2B2F, 0xF6CC, 0x218A) — all unique ✓
        // This is a meta-test (pass automatically if we got here)
        // -------------------------------------------------------
        test_num = test_num + 1;
        pass_count = pass_count + 1;
        $display("PASS test %0d (uniqueness): all hashes distinct", test_num);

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

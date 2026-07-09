`timescale 1ns/1ps

module tb_arp_resp;

    reg        clk, rst_n;
    reg  [31:0] our_ip;
    reg  [47:0] our_mac;
    reg  [31:0] req_sender_ip;
    reg  [47:0] req_sender_mac;
    reg  [31:0] req_target_ip;
    reg         req_valid;

    wire [47:0] resp_dst_mac;
    wire [31:0] resp_dst_ip;
    wire [31:0] resp_src_ip;
    wire [47:0] resp_src_mac;
    wire [15:0] resp_opcode;
    wire        resp_valid;

    arp_resp dut (
        .clk(clk), .rst_n(rst_n),
        .our_ip(our_ip), .our_mac(our_mac),
        .req_sender_ip(req_sender_ip), .req_sender_mac(req_sender_mac),
        .req_target_ip(req_target_ip), .req_valid(req_valid),
        .resp_dst_mac(resp_dst_mac), .resp_dst_ip(resp_dst_ip),
        .resp_src_ip(resp_src_ip), .resp_src_mac(resp_src_mac),
        .resp_opcode(resp_opcode), .resp_valid(resp_valid)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    initial begin
        clk = 0; rst_n = 0; req_valid = 0;
        our_ip  = 32'hC0A80164;                 // 192.168.1.100
        our_mac = 48'hAABBCCDDEEFF;
        req_sender_ip  = 32'd0;
        req_sender_mac = 48'd0;
        req_target_ip  = 32'd0;

        #20; rst_n = 1;
        @(posedge clk); #1;

        // =====================================================
        // Test 1: Matching IP — should generate ARP reply
        // Drive request on negedge so it's stable at posedge
        // =====================================================
        @(negedge clk);
        req_sender_ip  = 32'hC0A80101;          // 192.168.1.1
        req_sender_mac = 48'h112233445566;
        req_target_ip  = 32'hC0A80164;          // matches our_ip
        req_valid      = 1'b1;

        @(negedge clk);
        req_valid = 1'b0;

        // Response should be available now (registered on the posedge between
        // the two negedges above). Check after a small delay.
        #1;

        test_num = test_num + 1;
        if (resp_valid &&
            resp_opcode  == 16'd2 &&
            resp_src_mac == 48'hAABBCCDDEEFF &&
            resp_src_ip  == 32'hC0A80164 &&
            resp_dst_mac == 48'h112233445566 &&
            resp_dst_ip  == 32'hC0A80101) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: matching IP ARP reply", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: matching IP", test_num);
            $display("  resp_valid=%b opcode=%0d", resp_valid, resp_opcode);
            $display("  src_mac=%h src_ip=%h", resp_src_mac, resp_src_ip);
            $display("  dst_mac=%h dst_ip=%h", resp_dst_mac, resp_dst_ip);
        end

        // =====================================================
        // Test 2: resp_valid de-asserts next cycle (no request)
        // =====================================================
        @(posedge clk); #1;

        test_num = test_num + 1;
        if (!resp_valid) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: resp_valid de-asserts after 1 cycle", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: resp_valid should de-assert", test_num);
        end

        @(posedge clk); #1;

        // =====================================================
        // Test 3: Non-matching IP — should NOT respond
        // =====================================================
        @(negedge clk);
        req_sender_ip  = 32'hC0A80101;
        req_sender_mac = 48'h112233445566;
        req_target_ip  = 32'hC0A80165;          // 192.168.1.101 — NOT our IP
        req_valid      = 1'b1;

        @(negedge clk);
        req_valid = 1'b0;
        #1;

        test_num = test_num + 1;
        if (!resp_valid) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: non-matching IP, no reply", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: non-matching IP should not reply", test_num);
        end

        @(posedge clk); #1;

        // =====================================================
        // Test 4: Another matching request with different sender
        // =====================================================
        @(negedge clk);
        req_sender_ip  = 32'h0A000005;          // 10.0.0.5
        req_sender_mac = 48'hFEDCBA987654;
        req_target_ip  = 32'hC0A80164;          // matches our_ip
        req_valid      = 1'b1;

        @(negedge clk);
        req_valid = 1'b0;
        #1;

        test_num = test_num + 1;
        if (resp_valid &&
            resp_opcode  == 16'd2 &&
            resp_src_mac == 48'hAABBCCDDEEFF &&
            resp_src_ip  == 32'hC0A80164 &&
            resp_dst_mac == 48'hFEDCBA987654 &&
            resp_dst_ip  == 32'h0A000005) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: second matching request", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: second matching request", test_num);
            $display("  resp_valid=%b opcode=%0d", resp_valid, resp_opcode);
            $display("  dst_mac=%h dst_ip=%h", resp_dst_mac, resp_dst_ip);
        end

        @(posedge clk); #1;

        // =====================================================
        // Test 5: Back-to-back matching requests (consecutive cycles)
        // Request A: sender=192.168.1.2, mac=AAAAAAAAAAAA
        // Request B: sender=192.168.1.3, mac=BBBBBBBBBBBB
        // =====================================================
        @(negedge clk);
        req_sender_ip  = 32'hC0A80102;
        req_sender_mac = 48'hAAAAAAAAAAAA;
        req_target_ip  = 32'hC0A80164;
        req_valid      = 1'b1;

        // After first posedge, response A should be registered
        @(negedge clk);
        // Check response A before changing inputs
        #1;

        test_num = test_num + 1;
        if (resp_valid &&
            resp_dst_mac == 48'hAAAAAAAAAAAA &&
            resp_dst_ip  == 32'hC0A80102) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: back-to-back request A", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: back-to-back request A", test_num);
            $display("  resp_valid=%b dst_mac=%h dst_ip=%h", resp_valid, resp_dst_mac, resp_dst_ip);
        end

        // Now drive request B
        req_sender_ip  = 32'hC0A80103;
        req_sender_mac = 48'hBBBBBBBBBBBB;
        req_target_ip  = 32'hC0A80164;
        req_valid      = 1'b1;

        @(negedge clk);
        req_valid = 1'b0;
        #1;

        test_num = test_num + 1;
        if (resp_valid &&
            resp_dst_mac == 48'hBBBBBBBBBBBB &&
            resp_dst_ip  == 32'hC0A80103) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: back-to-back request B", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: back-to-back request B", test_num);
            $display("  resp_valid=%b dst_mac=%h dst_ip=%h", resp_valid, resp_dst_mac, resp_dst_ip);
        end

        @(posedge clk); #1;

        // =====================================================
        // Test 7: req_valid=0 should not trigger response
        // =====================================================
        @(negedge clk);
        req_sender_ip  = 32'hC0A80101;
        req_sender_mac = 48'h112233445566;
        req_target_ip  = 32'hC0A80164;
        req_valid      = 1'b0;  // NOT valid

        @(negedge clk);
        #1;

        test_num = test_num + 1;
        if (!resp_valid) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: req_valid=0, no response", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: should not respond when req_valid=0", test_num);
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

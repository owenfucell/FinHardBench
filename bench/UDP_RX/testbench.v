`timescale 1ns/1ps

module tb_udp_rx;

    reg        clk, rst_n;
    reg  [7:0] data_in;
    reg        data_valid, data_last;
    wire [15:0] src_port, dst_port, udp_length;
    wire [7:0]  payload_data;
    wire        payload_valid, pkt_done, error;

    udp_rx dut (
        .clk(clk), .rst_n(rst_n),
        .data_in(data_in), .data_valid(data_valid), .data_last(data_last),
        .src_port(src_port), .dst_port(dst_port), .udp_length(udp_length),
        .payload_data(payload_data), .payload_valid(payload_valid),
        .pkt_done(pkt_done), .error(error)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    // Storage for captured payload
    reg [7:0] captured_payload [0:255];
    integer   payload_idx;
    reg       saw_pkt_done;
    reg       saw_error;

    // Send one byte to DUT — drive on negedge so signals are stable at posedge
    task send_byte_raw;
        input [7:0] b;
        input       last;
        begin
            @(negedge clk);
            data_in    = b;
            data_valid = 1'b1;
            data_last  = last;
        end
    endtask

    task deassert_valid;
        begin
            @(negedge clk);
            data_valid = 1'b0;
            data_last  = 1'b0;
        end
    endtask

    reg [7:0] pkt_bytes [0:255];

    // Send a complete packet of given length, then capture results
    // After this task: saw_pkt_done, saw_error, captured_payload[], payload_idx are set
    task send_packet;
        input integer len;
        integer i;
        begin
            payload_idx  = 0;
            saw_pkt_done = 0;
            saw_error    = 0;

            for (i = 0; i < len; i = i + 1) begin
                // Drive byte on negedge
                @(negedge clk);
                data_in    = pkt_bytes[i];
                data_valid = 1'b1;
                data_last  = (i == len - 1) ? 1'b1 : 1'b0;

                // Sample outputs on following posedge (these reflect previous cycle's inputs)
                @(posedge clk);
                #1;
                if (payload_valid) begin
                    captured_payload[payload_idx] = payload_data;
                    payload_idx = payload_idx + 1;
                end
                if (pkt_done) saw_pkt_done = 1;
                if (error)    saw_error = 1;
            end

            // De-assert valid
            @(negedge clk);
            data_valid = 1'b0;
            data_last  = 1'b0;

            // Sample one more posedge for the registered response to the last byte
            @(posedge clk);
            #1;
            if (payload_valid) begin
                captured_payload[payload_idx] = payload_data;
                payload_idx = payload_idx + 1;
            end
            if (pkt_done) saw_pkt_done = 1;
            if (error)    saw_error = 1;
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; data_in = 0; data_valid = 0; data_last = 0;
        #20; rst_n = 1;
        @(posedge clk); #1;

        // =====================================================
        // Test 1: Normal 10-byte packet (8 header + 2 payload)
        // src_port=0x0050, dst_port=0x1F90, length=0x000A
        // checksum=0x0000, payload=0xDE, 0xAD
        // =====================================================
        pkt_bytes[0] = 8'h00; pkt_bytes[1] = 8'h50;  // src_port
        pkt_bytes[2] = 8'h1F; pkt_bytes[3] = 8'h90;  // dst_port
        pkt_bytes[4] = 8'h00; pkt_bytes[5] = 8'h0A;  // length
        pkt_bytes[6] = 8'h00; pkt_bytes[7] = 8'h00;  // checksum
        pkt_bytes[8] = 8'hDE; pkt_bytes[9] = 8'hAD;  // payload

        send_packet(10);

        test_num = test_num + 1;
        if (saw_pkt_done && !saw_error &&
            src_port == 16'h0050 && dst_port == 16'h1F90 &&
            udp_length == 16'h000A &&
            payload_idx == 2 &&
            captured_payload[0] == 8'hDE && captured_payload[1] == 8'hAD) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: normal 10-byte pkt", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: normal 10-byte pkt", test_num);
            $display("  src_port=%h dst_port=%h udp_length=%h done=%b error=%b pidx=%0d",
                     src_port, dst_port, udp_length, saw_pkt_done, saw_error, payload_idx);
            if (payload_idx > 0) $display("  payload[0]=%h", captured_payload[0]);
            if (payload_idx > 1) $display("  payload[1]=%h", captured_payload[1]);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 2: Header-only packet (exactly 8 bytes, data_last on byte 7)
        // Since byte_cnt=7 < 8 when data_last arrives, parser flags error
        // =====================================================
        pkt_bytes[0] = 8'hAB; pkt_bytes[1] = 8'hCD;
        pkt_bytes[2] = 8'h12; pkt_bytes[3] = 8'h34;
        pkt_bytes[4] = 8'h00; pkt_bytes[5] = 8'h08;
        pkt_bytes[6] = 8'hFF; pkt_bytes[7] = 8'hFF;

        send_packet(8);

        test_num = test_num + 1;
        if (saw_error && !saw_pkt_done) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: header-only pkt (8 bytes) => error", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: header-only pkt expected error, got done=%b err=%b",
                     test_num, saw_pkt_done, saw_error);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 3: Too-short packet (3 bytes then data_last)
        // =====================================================
        pkt_bytes[0] = 8'h00; pkt_bytes[1] = 8'h50; pkt_bytes[2] = 8'h1F;

        send_packet(3);

        test_num = test_num + 1;
        if (saw_error && !saw_pkt_done) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: too-short pkt (3 bytes)", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: too-short pkt expected error", test_num);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 4: Packet with 4 payload bytes (12 total)
        // src_port=0x1234, dst_port=0x5678, length=12
        // =====================================================
        pkt_bytes[0]  = 8'h12; pkt_bytes[1]  = 8'h34;
        pkt_bytes[2]  = 8'h56; pkt_bytes[3]  = 8'h78;
        pkt_bytes[4]  = 8'h00; pkt_bytes[5]  = 8'h0C;
        pkt_bytes[6]  = 8'h00; pkt_bytes[7]  = 8'h00;
        pkt_bytes[8]  = 8'hCA; pkt_bytes[9]  = 8'hFE;
        pkt_bytes[10] = 8'hBA; pkt_bytes[11] = 8'hBE;

        send_packet(12);

        test_num = test_num + 1;
        if (saw_pkt_done && !saw_error &&
            src_port == 16'h1234 && dst_port == 16'h5678 &&
            udp_length == 16'h000C &&
            payload_idx == 4 &&
            captured_payload[0] == 8'hCA && captured_payload[1] == 8'hFE &&
            captured_payload[2] == 8'hBA && captured_payload[3] == 8'hBE) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: 12-byte pkt (4 payload bytes)", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: 12-byte pkt mismatch", test_num);
            $display("  src=%h dst=%h len=%h done=%b err=%b pidx=%0d",
                     src_port, dst_port, udp_length, saw_pkt_done, saw_error, payload_idx);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 5: Back-to-back packet A (1 payload byte = 0x42)
        // =====================================================
        pkt_bytes[0] = 8'hAA; pkt_bytes[1] = 8'hBB;
        pkt_bytes[2] = 8'hCC; pkt_bytes[3] = 8'hDD;
        pkt_bytes[4] = 8'h00; pkt_bytes[5] = 8'h09;
        pkt_bytes[6] = 8'h00; pkt_bytes[7] = 8'h00;
        pkt_bytes[8] = 8'h42;

        send_packet(9);

        test_num = test_num + 1;
        if (saw_pkt_done && !saw_error &&
            src_port == 16'hAABB && dst_port == 16'hCCDD &&
            payload_idx == 1 && captured_payload[0] == 8'h42) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: back-to-back pkt A", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: back-to-back pkt A", test_num);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 6: Back-to-back packet B (1 payload byte = 0x99)
        // =====================================================
        pkt_bytes[0] = 8'h11; pkt_bytes[1] = 8'h22;
        pkt_bytes[2] = 8'h33; pkt_bytes[3] = 8'h44;
        pkt_bytes[4] = 8'h00; pkt_bytes[5] = 8'h09;
        pkt_bytes[6] = 8'h00; pkt_bytes[7] = 8'h00;
        pkt_bytes[8] = 8'h99;

        send_packet(9);

        test_num = test_num + 1;
        if (saw_pkt_done && !saw_error &&
            src_port == 16'h1122 && dst_port == 16'h3344 &&
            payload_idx == 1 && captured_payload[0] == 8'h99) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: back-to-back pkt B", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: back-to-back pkt B", test_num);
        end

        @(posedge clk); @(posedge clk); #1;

        // =====================================================
        // Test 7: Single-byte packet (data_last on first byte)
        // =====================================================
        pkt_bytes[0] = 8'hFF;
        send_packet(1);

        test_num = test_num + 1;
        if (saw_error && !saw_pkt_done) begin
            pass_count = pass_count + 1;
            $display("PASS test %0d: single-byte pkt => error", test_num);
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL test %0d: single-byte pkt expected error", test_num);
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

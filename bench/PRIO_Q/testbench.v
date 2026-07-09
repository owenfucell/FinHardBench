`timescale 1ns/1ps

module tb_prio_q;

    parameter WIDTH = 24;
    parameter DEPTH = 8;

    reg                clk, rst_n;
    reg  [WIDTH-1:0]   data_in;
    reg                push, pop;
    wire [WIDTH-1:0]   min_out;
    wire               empty, full;

    prio_q #(.WIDTH(WIDTH), .DEPTH(DEPTH)) dut (
        .clk(clk), .rst_n(rst_n),
        .data_in(data_in), .push(push), .pop(pop),
        .min_out(min_out), .empty(empty), .full(full)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check_min;
        input [WIDTH-1:0] exp_min;
        input              exp_empty;
        begin
            test_num = test_num + 1;
            if (min_out !== exp_min || empty !== exp_empty) begin
                $display("FAIL test %0d: min_out=%h(exp %h) empty=%b(exp %b)",
                         test_num, min_out, exp_min, empty, exp_empty);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    task do_push;
        input [WIDTH-1:0] val;
        begin
            data_in = val;
            push = 1; pop = 0;
            @(posedge clk); #1;
            push = 0;
        end
    endtask

    task do_pop;
        begin
            push = 0; pop = 1;
            @(posedge clk); #1;
            pop = 0;
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; push = 0; pop = 0; data_in = 0;
        @(posedge clk); #1;
        rst_n = 1;
        @(posedge clk); #1;

        // Test 1: initially empty
        check_min(24'h000000, 1'b1);

        // Push 5 values in random order: 50, 10, 30, 20, 40 (as integers, shifted by FRAC=8)
        // 50 = 50*256 = 12800 = 0x003200
        // 10 = 10*256 =  2560 = 0x000A00
        // 30 = 30*256 =  7680 = 0x001E00
        // 20 = 20*256 =  5120 = 0x001400
        // 40 = 40*256 = 10240 = 0x002800

        do_push(24'h003200); // push 50
        // Test 2: min should be 50, not empty
        check_min(24'h003200, 1'b0);

        do_push(24'h000A00); // push 10
        // Test 3: min should be 10
        check_min(24'h000A00, 1'b0);

        do_push(24'h001E00); // push 30
        // Test 4: min should still be 10
        check_min(24'h000A00, 1'b0);

        do_push(24'h001400); // push 20
        // Test 5: min should still be 10
        check_min(24'h000A00, 1'b0);

        do_push(24'h002800); // push 40
        // Test 6: min should still be 10
        check_min(24'h000A00, 1'b0);

        // Pop all and verify sorted order: 10, 20, 30, 40, 50
        do_pop();
        // Test 7: after popping 10, min should be 20
        check_min(24'h001400, 1'b0);

        do_pop();
        // Test 8: after popping 20, min should be 30
        check_min(24'h001E00, 1'b0);

        do_pop();
        // Test 9: after popping 30, min should be 40
        check_min(24'h002800, 1'b0);

        do_pop();
        // Test 10: after popping 40, min should be 50
        check_min(24'h003200, 1'b0);

        do_pop();
        // Test 11: after popping 50, should be empty
        check_min(24'h000000, 1'b1);

        // Test 12: push 3, then push smaller, verify min updates
        do_push(24'h000500); // push 5
        do_push(24'h000300); // push 3
        check_min(24'h000300, 1'b0);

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

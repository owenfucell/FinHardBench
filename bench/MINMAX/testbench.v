`timescale 1ns/1ps

module tb_minmax;

    parameter WIDTH  = 24;
    parameter FRAC   = 8;
    parameter WINDOW = 8;

    reg              clk, rst_n;
    reg  [WIDTH-1:0] data_in;
    reg              valid_in;
    wire [WIDTH-1:0] min_out, max_out;
    wire             valid_out;

    minmax #(.WIDTH(WIDTH), .FRAC(FRAC), .WINDOW(WINDOW)) dut (
        .clk(clk), .rst_n(rst_n),
        .data_in(data_in), .valid_in(valid_in),
        .min_out(min_out), .max_out(max_out),
        .valid_out(valid_out)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task feed;
        input [WIDTH-1:0] d;
        begin
            @(negedge clk);
            data_in  = d;
            valid_in = 1;
            @(negedge clk);
            valid_in = 0;
            @(negedge clk);
        end
    endtask

    task check;
        input [WIDTH-1:0] exp_min;
        input [WIDTH-1:0] exp_max;
        input             exp_valid;
        begin
            test_num = test_num + 1;
            if (valid_out !== exp_valid) begin
                $display("FAIL test %0d: valid_out=%b(exp %b)", test_num, valid_out, exp_valid);
                fail_count = fail_count + 1;
            end else if (exp_valid && (min_out !== exp_min || max_out !== exp_max)) begin
                $display("FAIL test %0d: min=%h(exp %h) max=%h(exp %h)",
                         test_num, min_out, exp_min, max_out, exp_max);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    // Helper: value in Q15.8 = value * 256
    // 50  -> 0x003200
    // 100 -> 0x006400
    // 150 -> 0x009600
    // 200 -> 0x00C800
    // 250 -> 0x00FA00
    // 300 -> 0x012C00
    // 350 -> 0x015E00
    // 400 -> 0x019000
    //  25 -> 0x001900
    // 500 -> 0x01F400

    initial begin
        clk = 0; rst_n = 0; valid_in = 0; data_in = 0;
        @(negedge clk); @(negedge clk);
        rst_n = 1;
        @(negedge clk);

        // Feed 8 values: 100, 200, 150, 300, 250, 50, 350, 175
        feed(24'h006400);  // 100
        check(0, 0, 1'b0);  // not valid yet

        feed(24'h00C800);  // 200
        feed(24'h009600);  // 150
        feed(24'h012C00);  // 300
        feed(24'h00FA00);  // 250
        feed(24'h003200);  // 50
        feed(24'h015E00);  // 350

        check(0, 0, 1'b0);  // still only 7 samples

        feed(24'h00AF00);  // 175

        // Window: [100, 200, 150, 300, 250, 50, 350, 175]
        // min=50 (0x3200), max=350 (0x15E00)
        check(24'h003200, 24'h015E00, 1'b1);

        // Feed 400 -> replaces 100 (oldest)
        // Window: [400, 200, 150, 300, 250, 50, 350, 175]
        // min=50, max=400 (0x19000)
        feed(24'h019000);  // 400
        check(24'h003200, 24'h019000, 1'b1);

        // Feed 25 -> replaces 200
        // Window: [400, 25, 150, 300, 250, 50, 350, 175]
        // min=25 (0x1900), max=400
        feed(24'h001900);  // 25
        check(24'h001900, 24'h019000, 1'b1);

        // Feed 500 -> replaces 150
        // Window: [400, 25, 500, 300, 250, 50, 350, 175]
        // min=25, max=500 (0x1F400)
        feed(24'h01F400);  // 500
        check(24'h001900, 24'h01F400, 1'b1);

        // Test: all same values after reset
        @(negedge clk); rst_n = 0;
        @(negedge clk); @(negedge clk); rst_n = 1;
        @(negedge clk);

        feed(24'h00C800); feed(24'h00C800); feed(24'h00C800); feed(24'h00C800);
        feed(24'h00C800); feed(24'h00C800); feed(24'h00C800); feed(24'h00C800);
        // min=max=200 (0xC800)
        check(24'h00C800, 24'h00C800, 1'b1);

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

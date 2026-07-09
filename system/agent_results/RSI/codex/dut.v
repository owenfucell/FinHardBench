module rsi #(
    parameter WIDTH  = 24,
    parameter FRAC   = 8,
    parameter PERIOD = 14
) (
    input                     clk,
    input                     rst_n,
    input  signed [WIDTH-1:0] price_in,
    input                     valid_in,
    output reg [WIDTH-1:0]    rsi_out,
    output reg                valid_out
);

    localparam integer ACC_WIDTH  = WIDTH + 16;
    localparam integer CALC_WIDTH = ACC_WIDTH * 2;

    localparam [ACC_WIDTH-1:0] HUNDRED_FP = (100 << FRAC);

    reg signed [WIDTH-1:0] prev_price;
    reg                    have_prev;
    reg [31:0]             change_count;

    reg [ACC_WIDTH-1:0] sum_gain;
    reg [ACC_WIDTH-1:0] sum_loss;
    reg [ACC_WIDTH-1:0] avg_gain;
    reg [ACC_WIDTH-1:0] avg_loss;

    reg signed [WIDTH:0]   delta;
    reg [ACC_WIDTH-1:0]    cur_gain;
    reg [ACC_WIDTH-1:0]    cur_loss;
    reg [ACC_WIDTH-1:0]    next_sum_gain;
    reg [ACC_WIDTH-1:0]    next_sum_loss;
    reg [ACC_WIDTH-1:0]    next_avg_gain;
    reg [ACC_WIDTH-1:0]    next_avg_loss;

    function [WIDTH-1:0] calc_rsi;
        input [ACC_WIDTH-1:0] gain_avg;
        input [ACC_WIDTH-1:0] loss_avg;
        reg [ACC_WIDTH-1:0]  denom;
        reg [CALC_WIDTH-1:0] numer;
        begin
            if (loss_avg == 0) begin
                calc_rsi = HUNDRED_FP[WIDTH-1:0];
            end else if (gain_avg == 0) begin
                calc_rsi = {WIDTH{1'b0}};
            end else begin
                denom = gain_avg + loss_avg;
                numer = {{(CALC_WIDTH-ACC_WIDTH){1'b0}}, gain_avg} *
                        {{(CALC_WIDTH-ACC_WIDTH){1'b0}}, HUNDRED_FP};
                calc_rsi = numer / denom;
            end
        end
    endfunction

    always @(posedge clk) begin
        if (!rst_n) begin
            prev_price   <= {WIDTH{1'b0}};
            have_prev    <= 1'b0;
            change_count <= 32'd0;
            sum_gain     <= {ACC_WIDTH{1'b0}};
            sum_loss     <= {ACC_WIDTH{1'b0}};
            avg_gain     <= {ACC_WIDTH{1'b0}};
            avg_loss     <= {ACC_WIDTH{1'b0}};
            rsi_out      <= {WIDTH{1'b0}};
            valid_out    <= 1'b0;
        end else if (valid_in) begin
            if (!have_prev) begin
                prev_price <= price_in;
                have_prev  <= 1'b1;
                valid_out  <= 1'b0;
            end else begin
                delta = $signed({price_in[WIDTH-1], price_in}) -
                        $signed({prev_price[WIDTH-1], prev_price});

                if (delta > 0) begin
                    cur_gain = delta;
                    cur_loss = {ACC_WIDTH{1'b0}};
                end else if (delta < 0) begin
                    cur_gain = {ACC_WIDTH{1'b0}};
                    cur_loss = -delta;
                end else begin
                    cur_gain = {ACC_WIDTH{1'b0}};
                    cur_loss = {ACC_WIDTH{1'b0}};
                end

                prev_price <= price_in;

                if (change_count < PERIOD) begin
                    next_sum_gain = sum_gain + cur_gain;
                    next_sum_loss = sum_loss + cur_loss;

                    sum_gain <= next_sum_gain;
                    sum_loss <= next_sum_loss;

                    if (change_count == (PERIOD - 1)) begin
                        next_avg_gain = next_sum_gain / PERIOD;
                        next_avg_loss = next_sum_loss / PERIOD;

                        avg_gain  <= next_avg_gain;
                        avg_loss  <= next_avg_loss;
                        rsi_out   <= calc_rsi(next_avg_gain, next_avg_loss);
                        valid_out <= 1'b1;
                    end else begin
                        valid_out <= 1'b0;
                    end

                    change_count <= change_count + 1'b1;
                end else begin
                    next_avg_gain = ((avg_gain * (PERIOD - 1)) + cur_gain) / PERIOD;
                    next_avg_loss = ((avg_loss * (PERIOD - 1)) + cur_loss) / PERIOD;

                    avg_gain  <= next_avg_gain;
                    avg_loss  <= next_avg_loss;
                    rsi_out   <= calc_rsi(next_avg_gain, next_avg_loss);
                    valid_out <= 1'b1;
                end
            end
        end
    end

endmodule

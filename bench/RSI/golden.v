module rsi #(
    parameter WIDTH  = 24,
    parameter FRAC   = 8,
    parameter PERIOD = 14
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire signed [WIDTH-1:0]  price_in,
    input  wire                     valid_in,
    output wire [WIDTH-1:0]         rsi_out,
    output wire                     valid_out
);

    reg signed [WIDTH-1:0]  prev_price;
    reg [WIDTH+8-1:0]       sum_gain, sum_loss;       // for initial PERIOD accumulation
    reg [WIDTH-1:0]         avg_gain, avg_loss;       // Wilder-smoothed, Q15.8
    reg [5:0]               sample_count;
    reg                     initialized;
    reg                     first_sample;

    // Delta and gain/loss extraction
    wire signed [WIDTH-1:0] delta = price_in - prev_price;
    wire [WIDTH-1:0] cur_gain = (delta > 0) ? delta[WIDTH-1:0] : {WIDTH{1'b0}};
    wire [WIDTH-1:0] cur_loss = (delta < 0) ? (-delta) : {WIDTH{1'b0}};

    // Wilder's smoothing: new_avg = (prev_avg * (PERIOD-1) + current) / PERIOD
    // Use wider intermediate to avoid overflow
    wire [WIDTH+8-1:0] gain_smooth_num = avg_gain * (PERIOD - 1) + cur_gain;
    wire [WIDTH+8-1:0] loss_smooth_num = avg_loss * (PERIOD - 1) + cur_loss;
    wire [WIDTH-1:0] new_avg_gain = gain_smooth_num / PERIOD;
    wire [WIDTH-1:0] new_avg_loss = loss_smooth_num / PERIOD;

    // RSI = 100 * avg_gain / (avg_gain + avg_loss)
    // All in Q15.8
    localparam [WIDTH-1:0] HUNDRED = 100 << FRAC;  // 100.0 in Q15.8

    wire [WIDTH-1:0] ag = initialized ? avg_gain : {WIDTH{1'b0}};
    wire [WIDTH-1:0] al = initialized ? avg_loss : {WIDTH{1'b0}};
    wire [WIDTH+8-1:0] total = ag + al;

    // Multiply avg_gain by (100 << FRAC) to get result in Q15.8 after division
    wire [2*WIDTH-1:0] rsi_numer = ag * HUNDRED;
    wire [WIDTH-1:0]   rsi_raw   = (total != 0) ? (rsi_numer / total) : ((ag != 0) ? HUNDRED : {WIDTH{1'b0}});

    // Clamp to 0-100 range
    wire [WIDTH-1:0] rsi_clamped = (rsi_raw > HUNDRED) ? HUNDRED : rsi_raw;

    assign rsi_out   = rsi_clamped;
    assign valid_out = initialized;

    always @(posedge clk) begin
        if (!rst_n) begin
            prev_price   <= 0;
            sum_gain     <= 0;
            sum_loss     <= 0;
            avg_gain     <= 0;
            avg_loss     <= 0;
            sample_count <= 0;
            initialized  <= 0;
            first_sample <= 1;
        end else if (valid_in) begin
            prev_price <= price_in;

            if (first_sample) begin
                first_sample <= 0;
                sample_count <= 1;
            end else if (!initialized) begin
                sum_gain <= sum_gain + cur_gain;
                sum_loss <= sum_loss + cur_loss;
                sample_count <= sample_count + 1;

                if (sample_count == PERIOD) begin
                    // Initialize averages: sum/PERIOD
                    avg_gain    <= (sum_gain + cur_gain) / PERIOD;
                    avg_loss    <= (sum_loss + cur_loss) / PERIOD;
                    initialized <= 1;
                end
            end else begin
                avg_gain <= new_avg_gain;
                avg_loss <= new_avg_loss;
            end
        end
    end

endmodule

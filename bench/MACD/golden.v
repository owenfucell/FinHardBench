// EMA sub-module (same as bench/EMA/golden.v)
module ema #(
    parameter WIDTH      = 24,
    parameter FRAC       = 8,
    parameter ALPHA_FRAC = 8
)(
    input  wire                       clk,
    input  wire                       rst_n,
    input  wire signed [WIDTH-1:0]    price_in,
    input  wire [ALPHA_FRAC-1:0]      alpha,
    input  wire                       valid_in,
    output wire signed [WIDTH-1:0]    ema_out,
    output wire                       valid_out
);

    reg signed [WIDTH-1:0] ema_reg;
    reg                    initialized;

    assign ema_out   = ema_reg;
    assign valid_out = initialized;

    wire [ALPHA_FRAC-1:0] one_minus_alpha = (1 << ALPHA_FRAC) - alpha;

    wire signed [WIDTH+ALPHA_FRAC:0] term_price = $signed({1'b0, alpha}) * price_in;
    wire signed [WIDTH+ALPHA_FRAC:0] term_ema   = $signed({1'b0, one_minus_alpha}) * ema_reg;
    wire signed [WIDTH+ALPHA_FRAC+1:0] sum_terms = term_price + term_ema;

    wire signed [WIDTH+ALPHA_FRAC+1:0] rounded = sum_terms + (1 <<< (ALPHA_FRAC - 1));
    wire signed [WIDTH-1:0] new_ema = rounded[WIDTH+ALPHA_FRAC-1:ALPHA_FRAC];

    always @(posedge clk) begin
        if (!rst_n) begin
            ema_reg     <= 0;
            initialized <= 0;
        end else if (valid_in) begin
            if (!initialized) begin
                ema_reg     <= price_in;
                initialized <= 1;
            end else begin
                ema_reg <= new_ema;
            end
        end
    end

endmodule


module macd #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire signed [WIDTH-1:0]  price_in,
    input  wire                     valid_in,
    output wire signed [WIDTH-1:0]  macd_line,
    output wire signed [WIDTH-1:0]  signal_line,
    output wire signed [WIDTH-1:0]  histogram,
    output wire                     valid_out
);

    // Alpha values in Q0.8:
    // Fast EMA (period 12): alpha = 2/13 ≈ 0.1538 -> round(0.1538*256) = 39
    // Slow EMA (period 26): alpha = 2/27 ≈ 0.0741 -> round(0.0741*256) = 19
    // Signal EMA (period 9): alpha = 2/10 = 0.2 -> round(0.2*256) = 51
    localparam [7:0] ALPHA_FAST   = 8'd39;
    localparam [7:0] ALPHA_SLOW   = 8'd19;
    localparam [7:0] ALPHA_SIGNAL = 8'd51;

    wire signed [WIDTH-1:0] ema_fast_out, ema_slow_out;
    wire                    ema_fast_valid, ema_slow_valid;

    // Fast EMA (period 12)
    ema #(.WIDTH(WIDTH), .FRAC(FRAC), .ALPHA_FRAC(8)) u_ema_fast (
        .clk(clk), .rst_n(rst_n),
        .price_in(price_in),
        .alpha(ALPHA_FAST),
        .valid_in(valid_in),
        .ema_out(ema_fast_out),
        .valid_out(ema_fast_valid)
    );

    // Slow EMA (period 26)
    ema #(.WIDTH(WIDTH), .FRAC(FRAC), .ALPHA_FRAC(8)) u_ema_slow (
        .clk(clk), .rst_n(rst_n),
        .price_in(price_in),
        .alpha(ALPHA_SLOW),
        .valid_in(valid_in),
        .ema_out(ema_slow_out),
        .valid_out(ema_slow_valid)
    );

    // MACD line = fast EMA - slow EMA
    wire signed [WIDTH-1:0] macd_raw = ema_fast_out - ema_slow_out;
    wire both_valid = ema_fast_valid & ema_slow_valid;

    // Register MACD line to feed signal EMA
    reg signed [WIDTH-1:0] macd_reg;
    reg                    macd_valid_reg;

    always @(posedge clk) begin
        if (!rst_n) begin
            macd_reg       <= 0;
            macd_valid_reg <= 0;
        end else if (valid_in && both_valid) begin
            macd_reg       <= macd_raw;
            macd_valid_reg <= 1;
        end else begin
            macd_valid_reg <= 0;
        end
    end

    // Signal line EMA (period 9) of MACD line
    wire signed [WIDTH-1:0] signal_out;
    wire                    signal_valid;

    ema #(.WIDTH(WIDTH), .FRAC(FRAC), .ALPHA_FRAC(8)) u_ema_signal (
        .clk(clk), .rst_n(rst_n),
        .price_in(macd_reg),
        .alpha(ALPHA_SIGNAL),
        .valid_in(macd_valid_reg),
        .ema_out(signal_out),
        .valid_out(signal_valid)
    );

    assign macd_line   = macd_raw;
    assign signal_line = signal_out;
    assign histogram   = macd_raw - signal_out;
    assign valid_out   = both_valid & signal_valid;

endmodule

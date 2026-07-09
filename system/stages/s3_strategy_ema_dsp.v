// S3_STRATEGY — EMA with DSP-hinted multiplication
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

    // Wide arithmetic: alpha * price + (1-alpha) * ema_prev
    // alpha is Q0.ALPHA_FRAC, price/ema are Q(WIDTH-FRAC-1).FRAC signed
    // product is (WIDTH + ALPHA_FRAC) bits, result after shift is WIDTH bits

    wire [ALPHA_FRAC-1:0] one_minus_alpha = (1 << ALPHA_FRAC) - alpha;

    // Use signed arithmetic -- extend alpha terms to signed
    // DSP hint: tell synthesis to map multiplications to DSP blocks
    (* use_dsp = "yes" *) wire signed [WIDTH+ALPHA_FRAC:0] term_price = $signed({1'b0, alpha}) * price_in;
    (* use_dsp = "yes" *) wire signed [WIDTH+ALPHA_FRAC:0] term_ema   = $signed({1'b0, one_minus_alpha}) * ema_reg;
    wire signed [WIDTH+ALPHA_FRAC+1:0] sum_terms = term_price + term_ema;

    // Round and shift back by ALPHA_FRAC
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

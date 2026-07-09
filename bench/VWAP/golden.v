module vwap #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire [WIDTH-1:0]  price_in,
    input  wire [WIDTH-1:0]  volume_in,
    input  wire              valid_in,
    output wire [WIDTH-1:0]  vwap_out,
    output wire              valid_out
);

    localparam ACC_W = 48;

    // Accumulators
    reg [ACC_W-1:0] cum_pv;    // cumulative price*volume (has 2*FRAC frac bits)
    reg [ACC_W-1:0] cum_vol;   // cumulative volume (has FRAC frac bits)
    reg             has_data;

    assign valid_out = has_data;

    // price_in * volume_in: both Q15.8, product is Q30.16 (2*WIDTH bits, 2*FRAC frac bits)
    wire [2*WIDTH-1:0] pv_product = price_in * volume_in;

    // VWAP = cum_pv / cum_vol
    // cum_pv has 2*FRAC fractional bits, cum_vol has FRAC fractional bits
    // Result should have FRAC fractional bits: (2*FRAC) - FRAC = FRAC ✓
    // So we simply divide cum_pv by cum_vol to get Q.FRAC result
    wire [ACC_W-1:0] vwap_full = (cum_vol != 0) ? (cum_pv / cum_vol) : 0;

    assign vwap_out = vwap_full[WIDTH-1:0];

    always @(posedge clk) begin
        if (!rst_n) begin
            cum_pv   <= 0;
            cum_vol  <= 0;
            has_data <= 0;
        end else if (valid_in) begin
            cum_pv   <= cum_pv  + pv_product;
            cum_vol  <= cum_vol + volume_in;
            has_data <= 1;
        end
    end

endmodule

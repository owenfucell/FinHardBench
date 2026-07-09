module vwap #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
) (
    input              clk,
    input              rst_n,
    input  [WIDTH-1:0] price_in,
    input  [WIDTH-1:0] volume_in,
    input              valid_in,
    output [WIDTH-1:0] vwap_out,
    output             valid_out
);

    reg [47:0] cum_pv;
    reg [47:0] cum_vol;
    reg        valid_r;

    wire [47:0] pv_product = price_in * volume_in;

    always @(posedge clk) begin
        if (!rst_n) begin
            cum_pv  <= 48'd0;
            cum_vol <= 48'd0;
            valid_r <= 1'b0;
        end else if (valid_in) begin
            cum_pv  <= cum_pv  + pv_product;
            cum_vol <= cum_vol + {{24{1'b0}}, volume_in};
            valid_r <= 1'b1;
        end
    end

    wire [47:0] quotient = (cum_vol == 48'd0) ? 48'd0 : (cum_pv / cum_vol);

    assign vwap_out  = quotient[WIDTH-1:0];
    assign valid_out = valid_r;

endmodule

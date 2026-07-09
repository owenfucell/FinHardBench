module vwap #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
) (
    input                  clk,
    input                  rst_n,
    input      [WIDTH-1:0] price_in,
    input      [WIDTH-1:0] volume_in,
    input                  valid_in,
    output reg [WIDTH-1:0] vwap_out,
    output reg             valid_out
);

    reg [47:0] cumulative_pv;
    reg [47:0] cumulative_vol;

    wire [47:0] product;
    wire [47:0] next_pv;
    wire [47:0] next_vol;
    wire [47:0] next_vwap;

    assign product   = price_in * volume_in;
    assign next_pv   = cumulative_pv + product;
    assign next_vol  = cumulative_vol + volume_in;
    assign next_vwap = (next_vol != 48'd0) ? (next_pv / next_vol) : 48'd0;

    always @(posedge clk) begin
        if (!rst_n) begin
            cumulative_pv  <= 48'd0;
            cumulative_vol <= 48'd0;
            vwap_out       <= {WIDTH{1'b0}};
            valid_out      <= 1'b0;
        end else if (valid_in) begin
            cumulative_pv  <= next_pv;
            cumulative_vol <= next_vol;
            vwap_out       <= next_vwap[WIDTH-1:0];
            valid_out      <= 1'b1;
        end
    end

endmodule

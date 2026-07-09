module pnl_calc #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire signed [WIDTH-1:0]  position,
    input  wire signed [WIDTH-1:0]  avg_entry_price,
    input  wire signed [WIDTH-1:0]  market_price,
    input  wire                     valid_in,
    output reg  signed [WIDTH-1:0]  unrealized_pnl,
    output reg                      valid_out
);

    // Combinational: compute P&L
    wire signed [WIDTH-1:0]   price_diff = market_price - avg_entry_price;
    wire signed [2*WIDTH-1:0] full_prod  = position * price_diff;
    wire signed [WIDTH-1:0]   pnl_trunc  = full_prod[WIDTH-1+FRAC:FRAC];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            unrealized_pnl <= {WIDTH{1'b0}};
            valid_out       <= 1'b0;
        end else begin
            unrealized_pnl <= pnl_trunc;
            valid_out       <= valid_in;
        end
    end

endmodule

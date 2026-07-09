module combo_payoff #(
    parameter WIDTH    = 24,
    parameter FRAC     = 8,
    parameter MAX_LEGS = 4
)(
    input  wire                          clk,
    input  wire                          rst_n,
    input  wire        [WIDTH-1:0]       spot_price,
    input  wire        [MAX_LEGS*WIDTH-1:0] strike_prices,
    input  wire        [MAX_LEGS*WIDTH-1:0] premiums,
    input  wire        [MAX_LEGS-1:0]    is_call,
    input  wire        [MAX_LEGS-1:0]    is_long,
    input  wire                          valid_in,
    output reg  signed [WIDTH-1:0]       total_payoff,
    output reg  signed [WIDTH-1:0]       net_premium,
    output reg  signed [WIDTH-1:0]       total_profit,
    output reg                           valid_out
);

    integer i;

    reg signed [WIDTH-1:0] sum_payoff;
    reg signed [WIDTH-1:0] sum_premium;
    reg signed [WIDTH-1:0] intrinsic;
    reg signed [WIDTH-1:0] strike_i;
    reg signed [WIDTH-1:0] premium_i;
    reg signed [WIDTH-1:0] spot_s;

    always @(*) begin
        sum_payoff  = {WIDTH{1'b0}};
        sum_premium = {WIDTH{1'b0}};
        spot_s      = $signed(spot_price);

        for (i = 0; i < MAX_LEGS; i = i + 1) begin
            strike_i  = $signed(strike_prices[i*WIDTH +: WIDTH]);
            premium_i = $signed(premiums[i*WIDTH +: WIDTH]);

            // Compute intrinsic value
            if (is_call[i]) begin
                // Call: max(0, spot - strike)
                if (spot_s > strike_i)
                    intrinsic = spot_s - strike_i;
                else
                    intrinsic = {WIDTH{1'b0}};
            end else begin
                // Put: max(0, strike - spot)
                if (strike_i > spot_s)
                    intrinsic = strike_i - spot_s;
                else
                    intrinsic = {WIDTH{1'b0}};
            end

            // Apply long/short direction
            if (is_long[i])
                sum_payoff = sum_payoff + intrinsic;
            else
                sum_payoff = sum_payoff - intrinsic;

            // Accumulate premiums
            sum_premium = sum_premium + premium_i;
        end
    end

    // Registered outputs
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            total_payoff <= {WIDTH{1'b0}};
            net_premium  <= {WIDTH{1'b0}};
            total_profit <= {WIDTH{1'b0}};
            valid_out    <= 1'b0;
        end else begin
            total_payoff <= sum_payoff;
            net_premium  <= sum_premium;
            total_profit <= sum_payoff + sum_premium;
            valid_out    <= valid_in;
        end
    end

endmodule

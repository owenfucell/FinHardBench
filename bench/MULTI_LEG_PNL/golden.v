module multi_leg_pnl #(
    parameter WIDTH    = 24,
    parameter FRAC     = 8,
    parameter MAX_LEGS = 4
)(
    input  wire                          clk,
    input  wire                          rst_n,
    input  wire        [WIDTH-1:0]       market_price,
    input  wire        [MAX_LEGS*WIDTH-1:0] entry_prices,
    input  wire        [MAX_LEGS*WIDTH-1:0] quantities,
    input  wire                          valid_in,
    output reg  signed [WIDTH-1:0]       total_pnl,
    output reg  signed [WIDTH-1:0]       max_leg_pnl,
    output reg  signed [WIDTH-1:0]       min_leg_pnl,
    output reg                           valid_out
);

    integer i;

    // Per-leg P&L computation (combinational)
    reg signed [WIDTH-1:0]   pnl_leg [0:MAX_LEGS-1];
    reg signed [WIDTH-1:0]   sum_pnl;
    reg signed [WIDTH-1:0]   best_pnl;
    reg signed [WIDTH-1:0]   worst_pnl;

    always @(*) begin
        sum_pnl   = {WIDTH{1'b0}};
        best_pnl  = {1'b1, {(WIDTH-1){1'b0}}};   // most negative
        worst_pnl = {1'b0, {(WIDTH-1){1'b1}}};    // most positive

        for (i = 0; i < MAX_LEGS; i = i + 1) begin : leg_calc
            // Extract signed fields from flat buses
            pnl_leg[i] = compute_leg_pnl(
                $signed(quantities[i*WIDTH +: WIDTH]),
                $signed(market_price),
                $signed(entry_prices[i*WIDTH +: WIDTH])
            );
            sum_pnl = sum_pnl + pnl_leg[i];
            if (pnl_leg[i] > best_pnl)
                best_pnl = pnl_leg[i];
            if (pnl_leg[i] < worst_pnl)
                worst_pnl = pnl_leg[i];
        end
    end

    // Function: compute per-leg PnL = qty * (market - entry), fixed-point
    function signed [WIDTH-1:0] compute_leg_pnl;
        input signed [WIDTH-1:0] qty;
        input signed [WIDTH-1:0] mkt;
        input signed [WIDTH-1:0] entry;
        reg   signed [WIDTH-1:0] diff;
        reg   signed [2*WIDTH-1:0] full_prod;
        begin
            diff = mkt - entry;
            full_prod = qty * diff;
            compute_leg_pnl = full_prod[WIDTH-1+FRAC:FRAC];
        end
    endfunction

    // Registered outputs
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            total_pnl   <= {WIDTH{1'b0}};
            max_leg_pnl <= {WIDTH{1'b0}};
            min_leg_pnl <= {WIDTH{1'b0}};
            valid_out   <= 1'b0;
        end else begin
            total_pnl   <= sum_pnl;
            max_leg_pnl <= best_pnl;
            min_leg_pnl <= worst_pnl;
            valid_out   <= valid_in;
        end
    end

endmodule

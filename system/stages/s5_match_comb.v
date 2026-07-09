// S5_MATCH — Combinational output variant (REG_OUTPUT=0)
// Match decision available in the same cycle (no output register)
module match_engine #(
    parameter PRICE_W = 24,
    parameter QTY_W   = 16
)(
    input  wire                clk,
    input  wire                rst_n,
    input  wire [PRICE_W-1:0]  order_price,
    input  wire [PRICE_W-1:0]  best_opposite_price,
    input  wire [QTY_W-1:0]    order_qty,
    input  wire [QTY_W-1:0]    opposite_qty,
    input  wire                order_is_buy,
    input  wire                order_valid,
    output wire [QTY_W-1:0]    matched_qty,
    output wire [QTY_W-1:0]    remaining_qty,
    output wire [PRICE_W-1:0]  match_price,
    output wire                match_valid
);

    // Combinational match logic
    wire price_match = order_is_buy
                     ? (order_price >= best_opposite_price)
                     : (order_price <= best_opposite_price);

    wire do_match = order_valid & price_match;

    wire [QTY_W-1:0] min_qty = (order_qty <= opposite_qty) ? order_qty : opposite_qty;

    // Combinational outputs (no register)
    assign matched_qty   = do_match ? min_qty : {QTY_W{1'b0}};
    assign remaining_qty = do_match ? (order_qty - min_qty)
                                    : (order_valid ? order_qty : {QTY_W{1'b0}});
    assign match_price   = do_match ? best_opposite_price : {PRICE_W{1'b0}};
    assign match_valid   = do_match;

endmodule

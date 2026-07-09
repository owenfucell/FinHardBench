// S5_MATCH — Registered output variant (REG_OUTPUT=1)
// Match decision registered: +1 cycle latency, higher Fmax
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
    output reg  [QTY_W-1:0]    matched_qty,
    output reg  [QTY_W-1:0]    remaining_qty,
    output reg  [PRICE_W-1:0]  match_price,
    output reg                 match_valid
);

    // Combinational match logic
    wire price_match = order_is_buy
                     ? (order_price >= best_opposite_price)
                     : (order_price <= best_opposite_price);

    wire do_match = order_valid & price_match;

    wire [QTY_W-1:0] min_qty = (order_qty <= opposite_qty) ? order_qty : opposite_qty;

    // Registered outputs
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            matched_qty   <= {QTY_W{1'b0}};
            remaining_qty <= {QTY_W{1'b0}};
            match_price   <= {PRICE_W{1'b0}};
            match_valid   <= 1'b0;
        end else begin
            if (do_match) begin
                matched_qty   <= min_qty;
                remaining_qty <= order_qty - min_qty;
                match_price   <= best_opposite_price;
                match_valid   <= 1'b1;
            end else begin
                matched_qty   <= {QTY_W{1'b0}};
                remaining_qty <= order_valid ? order_qty : {QTY_W{1'b0}};
                match_price   <= {PRICE_W{1'b0}};
                match_valid   <= 1'b0;
            end
        end
    end

endmodule

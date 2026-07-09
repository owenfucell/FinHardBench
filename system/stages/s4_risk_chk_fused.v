// S4_RISK_CHK — Fused variant: position limit + price guard in one module
// Combines both checks; allow = pos_ok AND NOT price_alert
module pos_limit #(
    parameter WIDTH   = 32,
    parameter PRICE_W = 24
)(
    // Position limit ports (same as separate variant)
    input  wire signed [WIDTH-1:0]   current_pos,
    input  wire [WIDTH-1:0]          order_qty,
    input  wire                      is_buy,
    input  wire [WIDTH-1:0]          limit,
    // Price guard ports (additional)
    input  wire [PRICE_W-1:0]        current_price,
    input  wire [PRICE_W-1:0]        reference_price,
    input  wire [PRICE_W-1:0]        price_threshold,
    // Outputs
    output wire                      allow,
    output wire                      reject,
    output wire                      price_alert
);

    // --- Position limit check ---
    // Compute new position using wider signed arithmetic to avoid overflow
    wire signed [WIDTH:0] new_pos = is_buy
        ? ($signed({current_pos[WIDTH-1], current_pos}) + $signed({1'b0, order_qty}))
        : ($signed({current_pos[WIDTH-1], current_pos}) - $signed({1'b0, order_qty}));

    // Absolute value of new position
    wire signed [WIDTH:0] abs_new = (new_pos < 0) ? -new_pos : new_pos;

    // Compare against limit (unsigned)
    wire pos_exceeds = (abs_new > $signed({1'b0, limit}));

    // --- Price guard check ---
    wire [PRICE_W-1:0] abs_diff = (current_price >= reference_price)
                                ? (current_price - reference_price)
                                : (reference_price - current_price);

    assign price_alert = (abs_diff > price_threshold);

    // --- Combined decision ---
    assign reject = pos_exceeds | price_alert;
    assign allow  = ~pos_exceeds & ~price_alert;

endmodule

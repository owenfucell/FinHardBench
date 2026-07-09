// S4_RISK_CHK — Separate variant (pos_limit only; price_guard runs in parallel)
module pos_limit #(
    parameter WIDTH = 32
)(
    input  wire signed [WIDTH-1:0] current_pos,
    input  wire [WIDTH-1:0]        order_qty,
    input  wire                    is_buy,
    input  wire [WIDTH-1:0]        limit,
    output wire                    allow,
    output wire                    reject
);

    // Compute new position using wider signed arithmetic to avoid overflow
    wire signed [WIDTH:0] new_pos = is_buy
        ? ($signed({current_pos[WIDTH-1], current_pos}) + $signed({1'b0, order_qty}))
        : ($signed({current_pos[WIDTH-1], current_pos}) - $signed({1'b0, order_qty}));

    // Absolute value of new position
    wire signed [WIDTH:0] abs_new = (new_pos < 0) ? -new_pos : new_pos;

    // Compare against limit (unsigned)
    wire exceeds = (abs_new > $signed({1'b0, limit}));

    assign reject = exceeds;
    assign allow  = ~exceeds;

endmodule

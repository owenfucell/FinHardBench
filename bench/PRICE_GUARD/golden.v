module price_guard #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire [WIDTH-1:0] current_price,
    input  wire [WIDTH-1:0] reference_price,
    input  wire [WIDTH-1:0] threshold,
    output wire             alert
);

    wire [WIDTH-1:0] abs_diff = (current_price >= reference_price)
                              ? (current_price - reference_price)
                              : (reference_price - current_price);

    assign alert = (abs_diff > threshold);

endmodule

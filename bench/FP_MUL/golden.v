module fp_mul #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire signed [WIDTH-1:0] a,
    input  wire signed [WIDTH-1:0] b,
    output wire signed [WIDTH-1:0] product,
    output wire                    overflow
);

    localparam signed [WIDTH-1:0] MAX_POS = {1'b0, {(WIDTH-1){1'b1}}};
    localparam signed [WIDTH-1:0] MIN_NEG = {1'b1, {(WIDTH-1){1'b0}}};

    // Full precision multiply
    wire signed [2*WIDTH-1:0] full = a * b;

    // Round: add 0.5 ULP before truncation
    wire signed [2*WIDTH-1:0] rounded = full + (1 <<< (FRAC - 1));

    // Extract result: shift right by FRAC
    wire signed [2*WIDTH-1-FRAC:0] shifted = rounded >>> FRAC;

    // Overflow check: does shifted fit in WIDTH bits?
    // Check if all upper bits (above WIDTH-1) are the same as sign
    wire sign_bit = shifted[2*WIDTH-1-FRAC];
    wire pos_ovf = (~sign_bit) && (shifted[2*WIDTH-1-FRAC:WIDTH-1] != 0);
    wire neg_ovf = ( sign_bit) && (shifted[2*WIDTH-1-FRAC:WIDTH-1] != {(2*WIDTH-FRAC-WIDTH+1){1'b1}});

    assign product  = pos_ovf ? MAX_POS :
                      neg_ovf ? MIN_NEG :
                      shifted[WIDTH-1:0];
    assign overflow = pos_ovf | neg_ovf;

endmodule

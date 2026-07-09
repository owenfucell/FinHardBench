module fp_cmp #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire signed [WIDTH-1:0] a,
    input  wire signed [WIDTH-1:0] b,
    input  wire signed [WIDTH-1:0] epsilon,
    output wire                    gt,
    output wire                    lt,
    output wire                    eq
);

    // Compute difference with extra bit to avoid overflow
    wire signed [WIDTH:0] diff = {a[WIDTH-1], a} - {b[WIDTH-1], b};

    // Absolute value of diff
    wire signed [WIDTH:0] abs_diff = (diff < 0) ? -diff : diff;

    // Sign-extend epsilon to WIDTH+1 bits for comparison
    wire signed [WIDTH:0] eps_ext = {epsilon[WIDTH-1], epsilon};

    // Comparisons
    assign eq = (abs_diff <= eps_ext);
    assign gt = (diff > eps_ext);
    assign lt = (diff < -eps_ext);

endmodule

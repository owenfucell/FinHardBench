module fp_add #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire signed [WIDTH-1:0] a,
    input  wire signed [WIDTH-1:0] b,
    output wire signed [WIDTH-1:0] sum,
    output wire                    overflow
);

    localparam signed [WIDTH-1:0] MAX_POS = {1'b0, {(WIDTH-1){1'b1}}};
    localparam signed [WIDTH-1:0] MIN_NEG = {1'b1, {(WIDTH-1){1'b0}}};

    // Sign-extend to WIDTH+1 bits, add
    wire [WIDTH:0] raw = {a[WIDTH-1], a} + {b[WIDTH-1], b};

    // Overflow: top two bits of extended result disagree
    wire pos_ovf = (raw[WIDTH] == 1'b0 && raw[WIDTH-1] == 1'b1);
    wire neg_ovf = (raw[WIDTH] == 1'b1 && raw[WIDTH-1] == 1'b0);

    assign sum      = pos_ovf ? MAX_POS :
                      neg_ovf ? MIN_NEG :
                      raw[WIDTH-1:0];
    assign overflow = pos_ovf | neg_ovf;

endmodule

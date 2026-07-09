module tick_accum #(
    parameter WIDTH     = 24,
    parameter FRAC      = 8,
    parameter TICK_SIZE = 24'sh000010   // 0.0625 in Q15.8
)(
    input  wire                    clk,
    input  wire                    rst_n,
    input  wire signed [WIDTH-1:0] price_in,
    input  wire                    valid_in,
    input  wire [WIDTH-1:0]        tick_size,
    output reg  signed [WIDTH-1:0] accum_out,
    output reg  [15:0]             tick_count,
    output reg                     valid_out
);

    reg signed [WIDTH-1:0] last_price;
    reg                    initialized;

    // Compute delta and its absolute value
    wire signed [WIDTH-1:0] delta     = price_in - last_price;
    wire        [WIDTH-1:0] abs_delta = delta[WIDTH-1] ? (~delta + 1) : delta;

    // Number of ticks crossed (unsigned division)
    wire [WIDTH-1:0] num_ticks    = abs_delta / tick_size;

    // Aligned delta magnitude
    wire [WIDTH-1:0] aligned_mag  = num_ticks * tick_size;

    // Signed aligned delta
    wire signed [WIDTH-1:0] aligned_delta = delta[WIDTH-1]
                                          ? (~aligned_mag + 1)
                                          : aligned_mag;

    // Tick crossing detected when initialized and |delta| >= tick_size
    wire tick_crossing = initialized && (abs_delta >= tick_size);

    always @(posedge clk) begin
        if (!rst_n) begin
            last_price  <= {WIDTH{1'b0}};
            accum_out   <= {WIDTH{1'b0}};
            tick_count  <= 16'd0;
            valid_out   <= 1'b0;
            initialized <= 1'b0;
        end else begin
            valid_out <= 1'b0;

            if (valid_in) begin
                if (!initialized) begin
                    last_price  <= price_in;
                    initialized <= 1'b1;
                end else if (tick_crossing) begin
                    accum_out  <= accum_out + aligned_delta;
                    tick_count <= tick_count + 16'd1;
                    last_price <= last_price + aligned_delta;
                    valid_out  <= 1'b1;
                end
            end
        end
    end

endmodule

// S3_STRATEGY — SMA (simple moving average) variant
module sma #(
    parameter WIDTH  = 24,
    parameter FRAC   = 8,
    parameter WINDOW = 8
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire [WIDTH-1:0]  price_in,
    input  wire              valid_in,
    output wire [WIDTH-1:0]  avg_out,
    output wire              valid_out
);

    localparam LOG_WIN = $clog2(WINDOW);

    // Circular buffer
    reg [WIDTH-1:0] buffer [0:WINDOW-1];
    reg [LOG_WIN-1:0] wr_ptr;
    reg [4:0] count;  // enough bits to count up to WINDOW

    // Running sum -- needs extra bits to hold sum of WINDOW values
    reg [WIDTH+LOG_WIN-1:0] sum;

    wire filled = (count >= WINDOW);

    assign avg_out   = sum[WIDTH+LOG_WIN-1:LOG_WIN];  // divide by WINDOW (shift right)
    assign valid_out = filled;

    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 0;
            count  <= 0;
            sum    <= 0;
            for (i = 0; i < WINDOW; i = i + 1)
                buffer[i] <= 0;
        end else if (valid_in) begin
            // Subtract old value from sum, add new
            sum    <= sum - buffer[wr_ptr] + price_in;
            buffer[wr_ptr] <= price_in;
            wr_ptr <= wr_ptr + 1;  // wraps naturally for power-of-2 WINDOW
            if (count < WINDOW)
                count <= count + 1;
        end
    end

endmodule

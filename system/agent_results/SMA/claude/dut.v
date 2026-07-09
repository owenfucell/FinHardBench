module sma #(
    parameter WIDTH  = 24,
    parameter FRAC   = 8,
    parameter WINDOW = 8
)(
    input              clk,
    input              rst_n,
    input  [WIDTH-1:0] price_in,
    input              valid_in,
    output [WIDTH-1:0] avg_out,
    output             valid_out
);

    localparam IDX_W = 3;   // log2(WINDOW) for WINDOW=8
    localparam SHIFT = 3;   // divide by WINDOW

    reg [WIDTH-1:0]   buffer [0:WINDOW-1];
    reg [IDX_W-1:0]   wr_idx;
    reg [IDX_W:0]     count;        // 0..WINDOW
    reg [WIDTH+IDX_W-1:0] sum;      // wide enough for WINDOW values

    integer i;

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_idx <= {IDX_W{1'b0}};
            count  <= {(IDX_W+1){1'b0}};
            sum    <= {(WIDTH+IDX_W){1'b0}};
            for (i = 0; i < WINDOW; i = i + 1)
                buffer[i] <= {WIDTH{1'b0}};
        end else if (valid_in) begin
            sum            <= sum - buffer[wr_idx] + price_in;
            buffer[wr_idx] <= price_in;
            wr_idx         <= wr_idx + 1'b1;
            if (count < WINDOW)
                count <= count + 1'b1;
        end
    end

    assign avg_out   = sum[WIDTH+IDX_W-1:SHIFT];
    assign valid_out = (count == WINDOW);

endmodule

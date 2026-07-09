module sma #(
    parameter WIDTH  = 24,
    parameter FRAC   = 8,
    parameter WINDOW = 8
) (
    input                  clk,
    input                  rst_n,
    input      [WIDTH-1:0] price_in,
    input                  valid_in,
    output reg [WIDTH-1:0] avg_out,
    output reg             valid_out
);

    localparam PTR_W = (WINDOW <= 1) ? 1 : $clog2(WINDOW);
    localparam CNT_W = $clog2(WINDOW + 1);
    localparam SUM_W = WIDTH + $clog2(WINDOW);
    localparam SHIFT = $clog2(WINDOW);

    reg [WIDTH-1:0] buffer [0:WINDOW-1];
    reg [PTR_W-1:0] wr_ptr;
    reg [CNT_W-1:0] sample_count;
    reg [SUM_W-1:0] sum;

    wire [SUM_W-1:0] old_sample = {{(SUM_W-WIDTH){1'b0}}, buffer[wr_ptr]};
    wire [SUM_W-1:0] new_sample = {{(SUM_W-WIDTH){1'b0}}, price_in};
    wire [SUM_W-1:0] next_sum   = sum - old_sample + new_sample;

    integer i;

    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < WINDOW; i = i + 1) begin
                buffer[i] <= {WIDTH{1'b0}};
            end
            wr_ptr       <= {PTR_W{1'b0}};
            sample_count <= {CNT_W{1'b0}};
            sum          <= {SUM_W{1'b0}};
            avg_out      <= {WIDTH{1'b0}};
            valid_out    <= 1'b0;
        end else if (valid_in) begin
            buffer[wr_ptr] <= price_in;
            sum            <= next_sum;
            avg_out        <= next_sum[SUM_W-1:SHIFT];
            valid_out      <= (sample_count == WINDOW[CNT_W-1:0] - 1'b1) || valid_out;

            if (wr_ptr == WINDOW[PTR_W-1:0] - 1'b1) begin
                wr_ptr <= {PTR_W{1'b0}};
            end else begin
                wr_ptr <= wr_ptr + 1'b1;
            end

            if (sample_count != WINDOW[CNT_W-1:0]) begin
                sample_count <= sample_count + 1'b1;
            end
        end
    end

endmodule

module minmax #(
    parameter WIDTH  = 24,
    parameter FRAC   = 8,
    parameter WINDOW = 8
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire [WIDTH-1:0]  data_in,
    input  wire              valid_in,
    output wire [WIDTH-1:0]  min_out,
    output wire [WIDTH-1:0]  max_out,
    output wire              valid_out
);

    localparam LOG_WIN = $clog2(WINDOW);

    reg [WIDTH-1:0] buffer [0:WINDOW-1];
    reg [LOG_WIN-1:0] wr_ptr;
    reg [4:0] count;

    wire filled = (count >= WINDOW);
    assign valid_out = filled;

    // Combinational min/max scan
    reg [WIDTH-1:0] min_comb, max_comb;
    integer j;
    always @(*) begin
        min_comb = buffer[0];
        max_comb = buffer[0];
        for (j = 1; j < WINDOW; j = j + 1) begin
            if (buffer[j] < min_comb) min_comb = buffer[j];
            if (buffer[j] > max_comb) max_comb = buffer[j];
        end
    end

    assign min_out = min_comb;
    assign max_out = max_comb;

    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 0;
            count  <= 0;
            for (i = 0; i < WINDOW; i = i + 1)
                buffer[i] <= 0;
        end else if (valid_in) begin
            buffer[wr_ptr] <= data_in;
            wr_ptr <= wr_ptr + 1;  // wraps for power-of-2 WINDOW
            if (count < WINDOW)
                count <= count + 1;
        end
    end

endmodule

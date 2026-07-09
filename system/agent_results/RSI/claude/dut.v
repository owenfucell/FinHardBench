module rsi #(
    parameter WIDTH  = 24,
    parameter FRAC   = 8,
    parameter PERIOD = 14
)(
    input                     clk,
    input                     rst_n,
    input  signed [WIDTH-1:0] price_in,
    input                     valid_in,
    output reg [WIDTH-1:0]    rsi_out,
    output reg                valid_out
);

    localparam ACC_W       = 2*WIDTH;
    localparam [ACC_W-1:0] HUNDRED_FP_LIT = 100 * (1 << FRAC); // 25600 in ACC_W bits

    reg signed [WIDTH-1:0] prev_price;
    reg [4:0]              count;
    reg                    init_done;
    reg [ACC_W-1:0]        sum_gain;
    reg [ACC_W-1:0]        sum_loss;
    reg [ACC_W-1:0]        avg_gain;
    reg [ACC_W-1:0]        avg_loss;

    wire signed [WIDTH:0]  delta = price_in - prev_price;
    wire [WIDTH:0]         gain  = (delta > 0) ?  delta : {(WIDTH+1){1'b0}};
    wire [WIDTH:0]         loss  = (delta < 0) ? -delta : {(WIDTH+1){1'b0}};

    reg [ACC_W-1:0] next_ag;
    reg [ACC_W-1:0] next_al;
    reg [ACC_W-1:0] denom;

    always @(posedge clk) begin
        if (!rst_n) begin
            prev_price <= {WIDTH{1'b0}};
            count      <= 5'd0;
            init_done  <= 1'b0;
            sum_gain   <= {ACC_W{1'b0}};
            sum_loss   <= {ACC_W{1'b0}};
            avg_gain   <= {ACC_W{1'b0}};
            avg_loss   <= {ACC_W{1'b0}};
            rsi_out    <= {WIDTH{1'b0}};
            valid_out  <= 1'b0;
        end else if (valid_in) begin
            prev_price <= price_in;

            if (!init_done) begin
                if (count == 0) begin
                    count <= count + 5'd1;
                end else if (count < PERIOD) begin
                    sum_gain <= sum_gain + gain;
                    sum_loss <= sum_loss + loss;
                    count    <= count + 5'd1;
                end else begin
                    // count == PERIOD: this is the PERIOD-th delta
                    next_ag = (sum_gain + gain) / PERIOD;
                    next_al = (sum_loss + loss) / PERIOD;
                    denom   = next_ag + next_al;
                    avg_gain  <= next_ag;
                    avg_loss  <= next_al;
                    if (denom == {ACC_W{1'b0}})
                        rsi_out <= {WIDTH{1'b0}};
                    else
                        rsi_out <= (next_ag * HUNDRED_FP_LIT) / denom;
                    init_done <= 1'b1;
                    valid_out <= 1'b1;
                    count     <= count + 5'd1;
                end
            end else begin
                // Wilder's smoothing
                next_ag = (avg_gain * (PERIOD-1) + gain) / PERIOD;
                next_al = (avg_loss * (PERIOD-1) + loss) / PERIOD;
                denom   = next_ag + next_al;
                avg_gain <= next_ag;
                avg_loss <= next_al;
                if (denom == {ACC_W{1'b0}})
                    rsi_out <= {WIDTH{1'b0}};
                else
                    rsi_out <= (next_ag * HUNDRED_FP_LIT) / denom;
            end
        end
    end

endmodule

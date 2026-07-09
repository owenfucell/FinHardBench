module pos_calc #(
    parameter WIDTH = 32
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire [WIDTH-1:0]         qty,
    input  wire                     is_buy,
    input  wire                     trade_valid,
    output reg  signed [WIDTH-1:0]  net_position,
    output reg  [WIDTH-1:0]         total_bought,
    output reg  [WIDTH-1:0]         total_sold
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            net_position <= {WIDTH{1'b0}};
            total_bought <= {WIDTH{1'b0}};
            total_sold   <= {WIDTH{1'b0}};
        end else if (trade_valid) begin
            if (is_buy) begin
                total_bought <= total_bought + qty;
                net_position <= net_position + $signed({1'b0, qty});
            end else begin
                total_sold   <= total_sold + qty;
                net_position <= net_position - $signed({1'b0, qty});
            end
        end
    end

endmodule

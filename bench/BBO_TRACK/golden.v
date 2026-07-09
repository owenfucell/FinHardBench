module bbo_track #(
    parameter PRICE_W = 24
)(
    input  wire                clk,
    input  wire                rst_n,
    input  wire [PRICE_W-1:0]  bid_price,
    input  wire [PRICE_W-1:0]  ask_price,
    input  wire                bid_valid,
    input  wire                ask_valid,
    input  wire                bid_update,
    input  wire                ask_update,
    output reg  [PRICE_W-1:0]  best_bid,
    output reg  [PRICE_W-1:0]  best_ask,
    output wire [PRICE_W-1:0]  spread,
    output wire                bbo_valid
);

    reg bid_set, ask_set;

    assign spread    = best_ask - best_bid;
    assign bbo_valid = bid_set & ask_set;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            best_bid <= {PRICE_W{1'b0}};
            best_ask <= {PRICE_W{1'b0}};
            bid_set  <= 1'b0;
            ask_set  <= 1'b0;
        end else begin
            if (bid_update && bid_valid) begin
                best_bid <= bid_price;
                bid_set  <= 1'b1;
            end
            if (ask_update && ask_valid) begin
                best_ask <= ask_price;
                ask_set  <= 1'b1;
            end
        end
    end

endmodule

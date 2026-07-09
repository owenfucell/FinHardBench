// S2_ORDER_BOOK — Sequential architecture, DEPTH=16
module order_book_side #(
    parameter PRICE_W = 24,
    parameter QTY_W   = 16,
    parameter DEPTH   = 16
)(
    input  wire                clk,
    input  wire                rst_n,
    input  wire [PRICE_W-1:0]  price,
    input  wire [QTY_W-1:0]    qty,
    input  wire [2:0]          order_id,
    input  wire                add,
    input  wire                cancel,
    output wire [PRICE_W-1:0]  best_price,
    output wire [QTY_W-1:0]    best_qty,
    output wire                valid
);

    // Price levels: sorted ascending
    reg [PRICE_W-1:0] lvl_price [0:DEPTH-1];
    reg [QTY_W-1:0]   lvl_qty   [0:DEPTH-1];
    reg [$clog2(DEPTH+1)-1:0] num_levels;

    // Order tracking: each order_id stores its price and qty
    reg [PRICE_W-1:0] ord_price [0:7];
    reg [QTY_W-1:0]   ord_qty   [0:7];
    reg [7:0]          ord_valid;

    assign best_price = lvl_price[0];
    assign best_qty   = lvl_qty[0];
    assign valid      = (num_levels > 0);

    integer i, j;

    // Find level index matching a given price (combinational)
    reg [$clog2(DEPTH+1)-1:0] found_idx;
    reg found;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            num_levels <= 0;
            ord_valid  <= 8'b0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                lvl_price[i] <= 0;
                lvl_qty[i]   <= 0;
            end
            for (i = 0; i < 8; i = i + 1) begin
                ord_price[i] <= 0;
                ord_qty[i]   <= 0;
            end
        end else if (add) begin
            // Record order
            ord_price[order_id] <= price;
            ord_qty[order_id]   <= qty;
            ord_valid[order_id] <= 1'b1;

            // Check if price level exists
            found = 0;
            found_idx = 0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                if (i < num_levels && lvl_price[i] == price) begin
                    found = 1;
                    found_idx = i[$clog2(DEPTH+1)-1:0];
                end
            end

            if (found) begin
                // Merge qty
                lvl_qty[found_idx] <= lvl_qty[found_idx] + qty;
            end else if (num_levels < DEPTH[$clog2(DEPTH+1)-1:0]) begin
                // Insert new level in sorted position
                // Find insert position
                found_idx = num_levels;
                for (i = DEPTH-1; i >= 0; i = i - 1) begin
                    if (i < num_levels && lvl_price[i] >= price)
                        found_idx = i[$clog2(DEPTH+1)-1:0];
                end
                // Shift up
                for (i = 0; i < DEPTH; i = i + 1) begin
                    if (i[$clog2(DEPTH+1)-1:0] == found_idx)
                        begin lvl_price[i] <= price; lvl_qty[i] <= qty; end
                    else if (i[$clog2(DEPTH+1)-1:0] > found_idx && i[$clog2(DEPTH+1)-1:0] <= num_levels)
                        begin lvl_price[i] <= lvl_price[i-1]; lvl_qty[i] <= lvl_qty[i-1]; end
                end
                num_levels <= num_levels + 1;
            end
        end else if (cancel) begin
            if (ord_valid[order_id]) begin
                ord_valid[order_id] <= 1'b0;

                // Find the price level
                found = 0;
                found_idx = 0;
                for (i = 0; i < DEPTH; i = i + 1) begin
                    if (i < num_levels && lvl_price[i] == ord_price[order_id]) begin
                        found = 1;
                        found_idx = i[$clog2(DEPTH+1)-1:0];
                    end
                end

                if (found) begin
                    if (lvl_qty[found_idx] <= ord_qty[order_id]) begin
                        // Remove level, shift down
                        for (i = 0; i < DEPTH-1; i = i + 1) begin
                            if (i[$clog2(DEPTH+1)-1:0] >= found_idx && i < num_levels - 1) begin
                                lvl_price[i] <= lvl_price[i+1];
                                lvl_qty[i]   <= lvl_qty[i+1];
                            end
                        end
                        lvl_price[num_levels-1] <= 0;
                        lvl_qty[num_levels-1]   <= 0;
                        num_levels <= num_levels - 1;
                    end else begin
                        lvl_qty[found_idx] <= lvl_qty[found_idx] - ord_qty[order_id];
                    end
                end
            end
        end
    end

endmodule

module order_book_side #(
    parameter PRICE_W = 24,
    parameter QTY_W   = 16,
    parameter DEPTH   = 8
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

    // Price levels: sorted ascending (slot 0 = best/lowest price)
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

    // ---------------------------------------------------------------
    // Parallel comparators: all DEPTH slots evaluated simultaneously
    // ---------------------------------------------------------------

    // --- ADD path: parallel price-match and insertion-point detection ---
    reg [DEPTH-1:0] add_match;        // price == lvl_price[i] && i < num_levels
    reg [DEPTH-1:0] add_ge;           // lvl_price[i] >= price && i < num_levels
    reg             add_found;         // any exact match?
    reg [$clog2(DEPTH+1)-1:0] add_match_idx; // index of the matched level
    reg [$clog2(DEPTH+1)-1:0] add_ins_idx;   // insertion position (first slot >= price)

    // --- CANCEL path: parallel tag match for order's price ---
    reg [DEPTH-1:0] can_match;        // lvl_price[i] == cancel_price && i < num_levels
    reg             can_found;
    reg [$clog2(DEPTH+1)-1:0] can_match_idx;

    integer i;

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
            // --- Record order metadata ---
            ord_price[order_id] <= price;
            ord_qty[order_id]   <= qty;
            ord_valid[order_id] <= 1'b1;

            // --- Parallel comparators: exact-match detection ---
            for (i = 0; i < DEPTH; i = i + 1) begin
                add_match[i] = (i < num_levels) && (lvl_price[i] == price);
                add_ge[i]    = (i < num_levels) && (lvl_price[i] >= price);
            end

            // --- Priority encoder: find first match / first >= ---
            add_found     = 1'b0;
            add_match_idx = 0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                if (add_match[i] && !add_found) begin
                    add_found     = 1'b1;
                    add_match_idx = i[$clog2(DEPTH+1)-1:0];
                end
            end

            // Insertion index = first slot whose price >= new price, else num_levels
            add_ins_idx = num_levels;
            for (i = DEPTH-1; i >= 0; i = i - 1) begin
                if (add_ge[i])
                    add_ins_idx = i[$clog2(DEPTH+1)-1:0];
            end

            if (add_found) begin
                // --- Merge qty into existing level (no shift) ---
                lvl_qty[add_match_idx] <= lvl_qty[add_match_idx] + qty;
            end else if (num_levels < DEPTH[$clog2(DEPTH+1)-1:0]) begin
                // --- Parallel mux network: insert + shift in one cycle ---
                // Each slot decides its next value based on its relationship
                // to add_ins_idx:
                //   slot < ins  -> keep current value
                //   slot == ins -> take new price/qty
                //   slot > ins  -> take value from slot-1 (shift down)
                for (i = 0; i < DEPTH; i = i + 1) begin
                    if (i[$clog2(DEPTH+1)-1:0] == add_ins_idx) begin
                        lvl_price[i] <= price;
                        lvl_qty[i]   <= qty;
                    end else if (i[$clog2(DEPTH+1)-1:0] > add_ins_idx &&
                                 i[$clog2(DEPTH+1)-1:0] <= num_levels) begin
                        lvl_price[i] <= lvl_price[i-1];
                        lvl_qty[i]   <= lvl_qty[i-1];
                    end
                end
                num_levels <= num_levels + 1;
            end

        end else if (cancel) begin
            if (ord_valid[order_id]) begin
                ord_valid[order_id] <= 1'b0;

                // --- Parallel comparators: find price level matching order's price ---
                for (i = 0; i < DEPTH; i = i + 1) begin
                    can_match[i] = (i < num_levels) && (lvl_price[i] == ord_price[order_id]);
                end

                // --- Priority encoder: first match ---
                can_found     = 1'b0;
                can_match_idx = 0;
                for (i = 0; i < DEPTH; i = i + 1) begin
                    if (can_match[i] && !can_found) begin
                        can_found     = 1'b1;
                        can_match_idx = i[$clog2(DEPTH+1)-1:0];
                    end
                end

                if (can_found) begin
                    if (lvl_qty[can_match_idx] <= ord_qty[order_id]) begin
                        // --- Remove level: parallel shift-up (barrel shifter) ---
                        // Each slot at or above the removed index takes from slot+1
                        for (i = 0; i < DEPTH-1; i = i + 1) begin
                            if (i[$clog2(DEPTH+1)-1:0] >= can_match_idx &&
                                i < num_levels - 1) begin
                                lvl_price[i] <= lvl_price[i+1];
                                lvl_qty[i]   <= lvl_qty[i+1];
                            end
                        end
                        lvl_price[num_levels-1] <= 0;
                        lvl_qty[num_levels-1]   <= 0;
                        num_levels <= num_levels - 1;
                    end else begin
                        lvl_qty[can_match_idx] <= lvl_qty[can_match_idx] - ord_qty[order_id];
                    end
                end
            end
        end
    end

endmodule

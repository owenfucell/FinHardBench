module rate_limit #(
    parameter MAX_TOKENS    = 8,
    parameter REFILL_CYCLES = 100
)(
    input  wire clk,
    input  wire rst_n,
    input  wire request,
    output wire allow
);

    localparam TW = $clog2(MAX_TOKENS+1);  // token counter width
    localparam CW = $clog2(REFILL_CYCLES);  // cycle counter width

    reg [TW-1:0] tokens;
    reg [CW-1:0] cycle_cnt;

    assign allow = request & (tokens > 0);

    wire refill_tick = (cycle_cnt == REFILL_CYCLES - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tokens    <= MAX_TOKENS[TW-1:0];
            cycle_cnt <= {CW{1'b0}};
        end else begin
            // Refill counter
            if (refill_tick)
                cycle_cnt <= {CW{1'b0}};
            else
                cycle_cnt <= cycle_cnt + 1;

            // Token update: consume and refill
            if (allow && refill_tick) begin
                // Consume one, refill one: net change depends on current level
                if (tokens < MAX_TOKENS[TW-1:0])
                    tokens <= tokens;       // -1 +1 = net 0, but was below max so stays
                else
                    tokens <= tokens - 1;   // at max, consume but can't add above max
            end else if (allow) begin
                tokens <= tokens - 1;
            end else if (refill_tick && tokens < MAX_TOKENS[TW-1:0]) begin
                tokens <= tokens + 1;
            end
        end
    end

endmodule

// S1_FAST_DEC — Pipelined output variant (PIPELINE=1)
// field_valid and field_value are registered (1-cycle output latency)
module fast_field_decoder (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [7:0]  byte_in,
    input  wire        byte_valid,
    output reg  [31:0] field_value,
    output reg         field_valid,
    output reg  [2:0]  field_len
);

    reg [31:0] accum;
    reg [2:0]  count;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            accum       <= 32'd0;
            count       <= 3'd0;
            field_value <= 32'd0;
            field_valid <= 1'b0;
            field_len   <= 3'd0;
        end else begin
            field_valid <= 1'b0;  // default: de-assert

            if (byte_valid) begin
                // Accumulate: shift previous data left by 7, OR in new 7 bits
                accum <= (accum << 7) | {25'd0, byte_in[6:0]};
                count <= count + 3'd1;

                if (byte_in[7]) begin
                    // Stop bit set: field complete
                    field_value <= (accum << 7) | {25'd0, byte_in[6:0]};
                    field_len   <= count + 3'd1;
                    field_valid <= 1'b1;
                    // Reset for next field
                    accum <= 32'd0;
                    count <= 3'd0;
                end
            end
        end
    end

endmodule

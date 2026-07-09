// S1_FAST_DEC — Combinational output variant (PIPELINE=0)
// field_valid and field_value are combinational (no output registration)
module fast_field_decoder (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [7:0]  byte_in,
    input  wire        byte_valid,
    output wire [31:0] field_value,
    output wire        field_valid,
    output wire [2:0]  field_len
);

    reg [31:0] accum;
    reg [2:0]  count;

    // Combinational outputs: decode completes in the same cycle
    wire [31:0] next_accum = (accum << 7) | {25'd0, byte_in[6:0]};
    wire        stop_bit   = byte_in[7];

    assign field_value = next_accum;
    assign field_valid = byte_valid & stop_bit;
    assign field_len   = count + 3'd1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            accum <= 32'd0;
            count <= 3'd0;
        end else begin
            if (byte_valid) begin
                if (stop_bit) begin
                    // Reset for next field
                    accum <= 32'd0;
                    count <= 3'd0;
                end else begin
                    accum <= next_accum;
                    count <= count + 3'd1;
                end
            end
        end
    end

endmodule

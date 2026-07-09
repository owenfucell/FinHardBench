module fast_msg_decoder (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [7:0]  byte_in,
    input  wire        byte_valid,
    output reg  [31:0] field0,
    output reg  [31:0] field1,
    output reg  [31:0] field2,
    output reg  [31:0] field3,
    output reg         msg_valid,
    output reg  [2:0]  field_count
);

    reg [31:0] accum;       // Current field accumulator
    reg [2:0]  cur_field;   // Which field we are currently decoding (0-3)
    reg        in_field;    // Set when we have received continuation bytes for current field

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            field0      <= 32'd0;
            field1      <= 32'd0;
            field2      <= 32'd0;
            field3      <= 32'd0;
            msg_valid   <= 1'b0;
            field_count <= 3'd0;
            accum       <= 32'd0;
            cur_field   <= 3'd0;
            in_field    <= 1'b0;
        end else begin
            msg_valid <= 1'b0;  // default de-assert

            if (byte_valid) begin
                if (byte_in == 8'h00 && !in_field) begin
                    // Delimiter: message complete (only at field boundary)
                    msg_valid   <= 1'b1;
                    field_count <= cur_field;
                    // Reset for next message
                    accum     <= 32'd0;
                    cur_field <= 3'd0;
                    in_field  <= 1'b0;
                end else begin
                    // Accumulate data bits
                    accum <= (accum << 7) | {25'd0, byte_in[6:0]};
                    in_field <= 1'b1;

                    if (byte_in[7]) begin
                        // Stop bit: field complete, store it
                        case (cur_field)
                            3'd0: field0 <= (accum << 7) | {25'd0, byte_in[6:0]};
                            3'd1: field1 <= (accum << 7) | {25'd0, byte_in[6:0]};
                            3'd2: field2 <= (accum << 7) | {25'd0, byte_in[6:0]};
                            3'd3: field3 <= (accum << 7) | {25'd0, byte_in[6:0]};
                            default: ;
                        endcase
                        cur_field <= cur_field + 3'd1;
                        accum     <= 32'd0;
                        in_field  <= 1'b0;
                    end
                end
            end
        end
    end

endmodule

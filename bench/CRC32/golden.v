module crc32_calc #(
    parameter BUS_WIDTH = 8
)(
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire [BUS_WIDTH-1:0]  data_in,
    input  wire                  data_valid,
    input  wire                  data_last,
    output reg  [31:0]           crc_out,
    output reg                   crc_valid
);

    reg [31:0] crc_state;

    // Compute CRC update for one byte (using reflected polynomial 0xEDB88320)
    // Reflected polynomial of 0x04C11DB7 is 0xEDB88320
    // With the reflected algorithm, input bytes are fed directly (no bit-reversal needed)
    // and the final result needs no bit-reversal either.
    function [31:0] crc_byte;
        input [31:0] crc_in;
        input [7:0]  byte_in;
        reg [31:0] c;
        integer i;
        begin
            c = crc_in ^ {24'b0, byte_in};
            for (i = 0; i < 8; i = i + 1) begin
                if (c[0])
                    c = {1'b0, c[31:1]} ^ 32'hEDB88320;
                else
                    c = {1'b0, c[31:1]};
            end
            crc_byte = c;
        end
    endfunction

    // Compute CRC update for all bytes in data_in
    function [31:0] crc_update;
        input [31:0] crc_in;
        input [BUS_WIDTH-1:0] data;
        reg [31:0] c;
        integer byte_idx;
        begin
            c = crc_in;
            for (byte_idx = 0; byte_idx < BUS_WIDTH/8; byte_idx = byte_idx + 1) begin
                c = crc_byte(c, data[byte_idx*8 +: 8]);
            end
            crc_update = c;
        end
    endfunction

    // Combinational: updated CRC state after processing current data_in
    wire [31:0] crc_next = crc_update(crc_state, data_in);

    always @(posedge clk) begin
        if (!rst_n) begin
            crc_state <= 32'hFFFFFFFF;
            crc_out   <= 32'h0;
            crc_valid <= 1'b0;
        end else begin
            crc_valid <= 1'b0;
            if (data_valid) begin
                if (data_last) begin
                    // Register the final CRC (XOR with 0xFFFFFFFF) and assert valid
                    crc_out   <= crc_next ^ 32'hFFFFFFFF;
                    crc_valid <= 1'b1;
                    // Reset state for next frame
                    crc_state <= 32'hFFFFFFFF;
                end else begin
                    crc_state <= crc_next;
                end
            end
        end
    end

endmodule

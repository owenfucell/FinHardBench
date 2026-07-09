module symbol_hash #(
    parameter HASH_WIDTH = 16
)(
    input  wire                    clk,
    input  wire                    rst_n,
    input  wire [7:0]              char_in,
    input  wire                    char_valid,
    input  wire                    char_last,
    output reg  [HASH_WIDTH-1:0]   hash_out,
    output reg                     hash_valid
);

    // FNV-1a parameters
    localparam [31:0] FNV_OFFSET_BASIS = 32'h811C9DC5;  // 2166136261

    reg [31:0] hash_state;

    // FNV prime multiply using shift-add decomposition:
    // 16777619 = 0x01000193 = 2^24 + 2^8 + 2^7 + 2^4 + 2^1 + 2^0
    // x * 16777619 = (x<<24) + (x<<8) + (x<<7) + (x<<4) + (x<<1) + x
    function [31:0] fnv_multiply;
        input [31:0] x;
        begin
            fnv_multiply = (x << 24) + (x << 8) + (x << 7) + (x << 4) + (x << 1) + x;
        end
    endfunction

    // Combinational: FNV-1a step: hash = (hash XOR byte) * prime
    wire [31:0] xored     = hash_state ^ {24'b0, char_in};
    wire [31:0] hash_next = fnv_multiply(xored);

    always @(posedge clk) begin
        if (!rst_n) begin
            hash_state <= FNV_OFFSET_BASIS;
            hash_out   <= {HASH_WIDTH{1'b0}};
            hash_valid <= 1'b0;
        end else begin
            hash_valid <= 1'b0;
            if (char_valid) begin
                if (char_last) begin
                    // Final character: compute hash, output lower bits, reset state
                    hash_out   <= hash_next[HASH_WIDTH-1:0];
                    hash_valid <= 1'b1;
                    hash_state <= FNV_OFFSET_BASIS;
                end else begin
                    hash_state <= hash_next;
                end
            end
        end
    end

endmodule

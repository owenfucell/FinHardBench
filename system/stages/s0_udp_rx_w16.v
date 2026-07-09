// S0: UDP_RX with 16-bit bus (2 bytes/cycle)
// Header parse: 4 cycles, Payload: 2 bytes/cycle

module s0_udp_rx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [15:0] data_in,       // 2 bytes per cycle
    input  wire        data_valid,
    input  wire        data_last,
    output reg  [15:0] src_port,
    output reg  [15:0] dst_port,
    output reg  [15:0] udp_length,
    output reg  [7:0]  payload_data,  // still output 1 byte at a time for downstream
    output reg         payload_valid,
    output reg         pkt_done,
    output reg         error
);

    reg [2:0] word_cnt;     // counts 16-bit words (0-3 = header, 4+ = payload)
    reg       in_payload;
    reg [7:0] payload_buf;  // buffer for second byte of payload word
    reg       buf_valid;    // second byte pending

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            src_port      <= 16'd0;
            dst_port      <= 16'd0;
            udp_length    <= 16'd0;
            payload_data  <= 8'd0;
            payload_valid <= 1'b0;
            pkt_done      <= 1'b0;
            error         <= 1'b0;
            word_cnt      <= 3'd0;
            in_payload    <= 1'b0;
            payload_buf   <= 8'd0;
            buf_valid     <= 1'b0;
        end else begin
            payload_valid <= 1'b0;
            pkt_done      <= 1'b0;
            error         <= 1'b0;

            // Drain buffered byte first
            if (buf_valid) begin
                payload_data  <= payload_buf;
                payload_valid <= 1'b1;
                buf_valid     <= 1'b0;
            end

            if (data_valid) begin
                case (word_cnt)
                    3'd0: src_port   <= data_in;
                    3'd1: dst_port   <= data_in;
                    3'd2: udp_length <= data_in;
                    3'd3: ; // checksum — ignore
                    default: ;
                endcase

                if (word_cnt < 3'd4) begin
                    if (data_last) begin
                        error    <= 1'b1;
                        word_cnt <= 3'd0;
                        in_payload <= 1'b0;
                    end else begin
                        if (word_cnt == 3'd3)
                            in_payload <= 1'b1;
                        word_cnt <= word_cnt + 3'd1;
                    end
                end else begin
                    // Payload: output high byte now, buffer low byte
                    payload_data  <= data_in[15:8];
                    payload_valid <= 1'b1;
                    payload_buf   <= data_in[7:0];
                    buf_valid     <= 1'b1;

                    if (data_last) begin
                        pkt_done   <= 1'b1;
                        word_cnt   <= 3'd0;
                        in_payload <= 1'b0;
                    end else begin
                        word_cnt <= word_cnt + 3'd1;
                    end
                end
            end
        end
    end

endmodule

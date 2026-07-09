// S0: UDP_RX with 32-bit bus (4 bytes/cycle)
// Header parse: 2 cycles, Payload: 4 bytes/cycle

module s0_udp_rx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [31:0] data_in,       // 4 bytes per cycle
    input  wire        data_valid,
    input  wire        data_last,
    output reg  [15:0] src_port,
    output reg  [15:0] dst_port,
    output reg  [15:0] udp_length,
    output reg  [7:0]  payload_data,  // output 1 byte at a time
    output reg         payload_valid,
    output reg         pkt_done,
    output reg         error
);

    reg [1:0] dword_cnt;    // counts 32-bit words (0-1 = header, 2+ = payload)
    reg       in_payload;
    reg [23:0] payload_buf; // buffer for remaining 3 bytes
    reg [1:0]  buf_cnt;     // bytes remaining in buffer

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            src_port      <= 16'd0;
            dst_port      <= 16'd0;
            udp_length    <= 16'd0;
            payload_data  <= 8'd0;
            payload_valid <= 1'b0;
            pkt_done      <= 1'b0;
            error         <= 1'b0;
            dword_cnt     <= 2'd0;
            in_payload    <= 1'b0;
            payload_buf   <= 24'd0;
            buf_cnt       <= 2'd0;
        end else begin
            payload_valid <= 1'b0;
            pkt_done      <= 1'b0;
            error         <= 1'b0;

            // Drain buffered bytes
            if (buf_cnt > 0) begin
                payload_data  <= payload_buf[23:16];
                payload_valid <= 1'b1;
                payload_buf   <= {payload_buf[15:0], 8'd0};
                buf_cnt       <= buf_cnt - 2'd1;
            end

            if (data_valid) begin
                case (dword_cnt)
                    2'd0: begin
                        src_port <= data_in[31:16];
                        dst_port <= data_in[15:0];
                    end
                    2'd1: begin
                        udp_length <= data_in[31:16];
                        // data_in[15:0] = checksum, ignore
                        in_payload <= 1'b1;
                    end
                    default: ;
                endcase

                if (dword_cnt < 2'd2) begin
                    if (data_last) begin
                        error     <= 1'b1;
                        dword_cnt <= 2'd0;
                        in_payload <= 1'b0;
                    end else begin
                        dword_cnt <= dword_cnt + 2'd1;
                    end
                end else begin
                    // Payload: output first byte, buffer remaining 3
                    payload_data  <= data_in[31:24];
                    payload_valid <= 1'b1;
                    payload_buf   <= data_in[23:0];
                    buf_cnt       <= 2'd3;

                    if (data_last) begin
                        pkt_done   <= 1'b1;
                        dword_cnt  <= 2'd0;
                        in_payload <= 1'b0;
                    end else begin
                        dword_cnt <= dword_cnt + 2'd1;
                    end
                end
            end
        end
    end

endmodule

module udp_rx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [7:0]  data_in,
    input  wire        data_valid,
    input  wire        data_last,
    output reg  [15:0] src_port,
    output reg  [15:0] dst_port,
    output reg  [15:0] udp_length,
    output reg  [7:0]  payload_data,
    output reg         payload_valid,
    output reg         pkt_done,
    output reg         error
);

    reg [3:0] byte_cnt;  // counts bytes received (0-based)
    reg       in_payload; // set after header is complete

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            src_port      <= 16'd0;
            dst_port      <= 16'd0;
            udp_length    <= 16'd0;
            payload_data  <= 8'd0;
            payload_valid <= 1'b0;
            pkt_done      <= 1'b0;
            error         <= 1'b0;
            byte_cnt      <= 4'd0;
            in_payload    <= 1'b0;
        end else begin
            // Default de-assert pulses
            payload_valid <= 1'b0;
            pkt_done      <= 1'b0;
            error         <= 1'b0;

            if (data_valid) begin
                // Header byte collection
                case (byte_cnt)
                    4'd0: src_port[15:8] <= data_in;
                    4'd1: src_port[7:0]  <= data_in;
                    4'd2: dst_port[15:8] <= data_in;
                    4'd3: dst_port[7:0]  <= data_in;
                    4'd4: udp_length[15:8] <= data_in;
                    4'd5: udp_length[7:0]  <= data_in;
                    4'd6: ; // checksum high byte — ignore
                    4'd7: ; // checksum low byte — ignore
                    default: ; // payload bytes handled below
                endcase

                if (byte_cnt < 4'd8) begin
                    // Still in header
                    if (data_last) begin
                        // Packet ended before header complete
                        error      <= 1'b1;
                        byte_cnt   <= 4'd0;
                        in_payload <= 1'b0;
                    end else begin
                        if (byte_cnt == 4'd7) begin
                            // Last header byte received, next will be payload
                            in_payload <= 1'b1;
                        end
                        byte_cnt <= byte_cnt + 4'd1;
                    end
                end else begin
                    // In payload region
                    payload_data  <= data_in;
                    payload_valid <= 1'b1;

                    if (data_last) begin
                        pkt_done   <= 1'b1;
                        byte_cnt   <= 4'd0;
                        in_payload <= 1'b0;
                    end else begin
                        byte_cnt <= byte_cnt + 4'd1;
                    end
                end
            end
        end
    end

endmodule

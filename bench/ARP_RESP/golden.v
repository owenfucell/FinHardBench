module arp_resp (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [31:0] our_ip,
    input  wire [47:0] our_mac,
    input  wire [31:0] req_sender_ip,
    input  wire [47:0] req_sender_mac,
    input  wire [31:0] req_target_ip,
    input  wire        req_valid,
    output reg  [47:0] resp_dst_mac,
    output reg  [31:0] resp_dst_ip,
    output reg  [31:0] resp_src_ip,
    output reg  [47:0] resp_src_mac,
    output reg  [15:0] resp_opcode,
    output reg         resp_valid
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            resp_dst_mac <= 48'd0;
            resp_dst_ip  <= 32'd0;
            resp_src_ip  <= 32'd0;
            resp_src_mac <= 48'd0;
            resp_opcode  <= 16'd0;
            resp_valid   <= 1'b0;
        end else begin
            if (req_valid && (req_target_ip == our_ip)) begin
                // ARP reply: swap sender/target, fill in our info
                resp_opcode  <= 16'd2;       // ARP Reply
                resp_src_mac <= our_mac;
                resp_src_ip  <= our_ip;
                resp_dst_mac <= req_sender_mac;
                resp_dst_ip  <= req_sender_ip;
                resp_valid   <= 1'b1;
            end else begin
                resp_valid <= 1'b0;
            end
        end
    end

endmodule

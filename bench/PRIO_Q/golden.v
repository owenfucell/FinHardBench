module prio_q #(
    parameter WIDTH = 24,
    parameter DEPTH = 8
)(
    input  wire                clk,
    input  wire                rst_n,
    input  wire [WIDTH-1:0]    data_in,
    input  wire                push,
    input  wire                pop,
    output wire [WIDTH-1:0]    min_out,
    output wire                empty,
    output wire                full
);

    reg [WIDTH-1:0] mem [0:DEPTH-1];
    reg [$clog2(DEPTH+1)-1:0] count;

    assign min_out = mem[0];
    assign empty   = (count == 0);
    assign full    = (count == DEPTH[$clog2(DEPTH+1)-1:0]);

    // Combinational: find insert position (first index where mem[index] >= data_in)
    reg [$clog2(DEPTH+1)-1:0] ins_pos;
    integer k;
    always @(*) begin
        ins_pos = count; // default: append at end
        for (k = DEPTH-1; k >= 0; k = k - 1) begin
            if (k < count && mem[k] >= data_in)
                ins_pos = k[$clog2(DEPTH+1)-1:0];
        end
    end

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            count <= 0;
            for (i = 0; i < DEPTH; i = i + 1)
                mem[i] <= {WIDTH{1'b0}};
        end else if (push && !full) begin
            for (i = 0; i < DEPTH; i = i + 1) begin
                if (i[$clog2(DEPTH+1)-1:0] == ins_pos)
                    mem[i] <= data_in;
                else if (i[$clog2(DEPTH+1)-1:0] > ins_pos && i[$clog2(DEPTH+1)-1:0] <= count)
                    mem[i] <= mem[i-1];
                // else keep
            end
            count <= count + 1;
        end else if (pop && !empty) begin
            for (i = 0; i < DEPTH-1; i = i + 1)
                mem[i] <= mem[i+1];
            mem[DEPTH-1] <= {WIDTH{1'b0}};
            count <= count - 1;
        end
    end

endmodule

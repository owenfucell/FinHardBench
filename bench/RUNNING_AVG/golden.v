module running_avg #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire                    clk,
    input  wire                    rst_n,
    input  wire signed [WIDTH-1:0] value_in,
    input  wire                    valid_in,
    output reg  signed [WIDTH-1:0] avg_out,
    output reg  [15:0]             sample_count,
    output reg                     valid_out
);

    // Internal cumulative sum — wide enough to hold many samples
    // 48 bits signed: can accumulate 2^(48-24-1) = 2^23 ~ 8M samples safely
    localparam SUMW = 2 * WIDTH;

    reg signed [SUMW-1:0] cumul_sum;

    // Division parameters
    // We divide cumul_sum (SUMW-bit signed) by sample_count (16-bit unsigned)
    // Result is WIDTH-bit signed fixed-point
    // We use restoring division on unsigned magnitudes, then apply sign.
    // The numerator for division is abs(cumul_sum), which is SUMW bits.
    // We produce SUMW quotient bits but only keep the lower WIDTH bits.
    localparam NBITS = SUMW;  // number of quotient bits to compute

    // FSM states
    localparam S_IDLE = 2'd0;
    localparam S_CALC = 2'd1;
    localparam S_DONE = 2'd2;

    reg [1:0] state;

    // Division working registers
    reg [NBITS-1:0]        numer;
    reg [15:0]             denom;
    reg [16:0]             accum;       // 17-bit accumulator for sign detect
    reg [NBITS-1:0]        q_build;
    reg                    result_neg;
    reg [$clog2(NBITS):0]  count;

    // Registered copy of new sample_count and sum for division
    reg [15:0]             div_sc;

    always @(posedge clk) begin
        if (!rst_n) begin
            cumul_sum    <= 0;
            sample_count <= 16'd0;
            avg_out      <= 0;
            valid_out    <= 1'b0;
            state        <= S_IDLE;
        end else begin
            valid_out <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (valid_in) begin
                        // Accumulate
                        cumul_sum    <= cumul_sum + {{(SUMW-WIDTH){value_in[WIDTH-1]}}, value_in};
                        sample_count <= sample_count + 16'd1;

                        // Start division:
                        // numerator = abs(cumul_sum + value_in)
                        // divisor   = sample_count + 1
                        begin
                            reg signed [SUMW-1:0] new_sum;
                            reg [SUMW-1:0]        abs_sum;
                            new_sum = cumul_sum + {{(SUMW-WIDTH){value_in[WIDTH-1]}}, value_in};
                            abs_sum = new_sum[SUMW-1] ? (~new_sum + 1) : new_sum;

                            numer      <= abs_sum;
                            denom      <= sample_count + 16'd1;
                            accum      <= 17'd0;
                            q_build    <= {NBITS{1'b0}};
                            result_neg <= new_sum[SUMW-1];
                            count      <= 0;
                            state      <= S_CALC;
                        end
                    end
                end

                S_CALC: begin
                    // Restoring division: one bit per cycle
                    reg [16:0] acc_shifted;
                    reg [16:0] trial;

                    acc_shifted = {accum[15:0], numer[NBITS-1]};
                    trial       = acc_shifted - {1'b0, denom};

                    if (!trial[16]) begin
                        accum   <= trial;
                        q_build <= {q_build[NBITS-2:0], 1'b1};
                    end else begin
                        accum   <= acc_shifted;
                        q_build <= {q_build[NBITS-2:0], 1'b0};
                    end

                    numer <= {numer[NBITS-2:0], 1'b0};

                    if (count == NBITS - 1) begin
                        state <= S_DONE;
                    end
                    count <= count + 1;
                end

                S_DONE: begin
                    if (result_neg)
                        avg_out <= ~q_build[WIDTH-1:0] + 1;
                    else
                        avg_out <= q_build[WIDTH-1:0];
                    valid_out <= 1'b1;
                    state     <= S_IDLE;
                end
            endcase
        end
    end

endmodule

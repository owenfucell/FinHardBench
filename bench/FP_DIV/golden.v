module fp_div #(
    parameter WIDTH = 24,
    parameter FRAC  = 8
)(
    input  wire                    clk,
    input  wire                    rst_n,
    input  wire signed [WIDTH-1:0] dividend,
    input  wire signed [WIDTH-1:0] divisor,
    input  wire                    valid_in,
    output reg  signed [WIDTH-1:0] quotient,
    output reg                     valid_out,
    output reg                     div_by_zero
);

    // Fixed-point division: result = (dividend << FRAC) / divisor
    // This gives us a WIDTH-bit result in the same Q format.
    //
    // We work with unsigned magnitudes and fix the sign at the end.
    // The numerator is (abs_dividend << FRAC), which is (WIDTH + FRAC) bits wide.
    // We use restoring division producing (WIDTH + FRAC) quotient bits,
    // but we only need the lower WIDTH bits.

    localparam NBITS = WIDTH + FRAC;  // bits in the shifted numerator / quotient

    // FSM
    localparam S_IDLE = 2'd0;
    localparam S_CALC = 2'd1;
    localparam S_DONE = 2'd2;

    reg [1:0] state;

    // Working registers
    reg [NBITS-1:0] numer;       // numerator bits, shifted out MSB-first
    reg [WIDTH-1:0] denom;       // unsigned divisor (WIDTH bits)
    reg [WIDTH:0]   accum;       // accumulator/remainder (WIDTH+1 bits for sign detect)
    reg [NBITS-1:0] q_build;     // quotient bits being assembled
    reg              result_neg;
    reg              dbz_flag;
    reg [$clog2(NBITS):0] count;

    wire [WIDTH-1:0] abs_dividend_w = dividend[WIDTH-1] ? (~dividend + 1) : dividend;
    wire [WIDTH-1:0] abs_divisor_w  = divisor[WIDTH-1]  ? (~divisor  + 1) : divisor;

    always @(posedge clk) begin
        if (!rst_n) begin
            state       <= S_IDLE;
            valid_out   <= 1'b0;
            div_by_zero <= 1'b0;
            quotient    <= {WIDTH{1'b0}};
        end else begin
            valid_out <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (valid_in) begin
                        if (divisor == 0) begin
                            dbz_flag <= 1'b1;
                            state    <= S_DONE;
                        end else begin
                            // numerator = abs_dividend << FRAC (NBITS bits wide)
                            numer      <= {abs_dividend_w, {FRAC{1'b0}}};
                            denom      <= abs_divisor_w;
                            accum      <= {(WIDTH+1){1'b0}};
                            q_build    <= {NBITS{1'b0}};
                            result_neg <= dividend[WIDTH-1] ^ divisor[WIDTH-1];
                            dbz_flag   <= 1'b0;
                            count      <= 0;
                            state      <= S_CALC;
                        end
                    end
                end

                S_CALC: begin
                    // Restoring division: one bit per cycle
                    // 1. Shift accum left by 1, bring in MSB of numer
                    // 2. Trial subtract denom
                    // 3. If >= 0, quotient bit = 1, keep
                    //    else quotient bit = 0, restore
                    reg [WIDTH:0] acc_shifted;
                    reg [WIDTH:0] trial;

                    acc_shifted = {accum[WIDTH-1:0], numer[NBITS-1]};
                    trial       = acc_shifted - {1'b0, denom};

                    if (!trial[WIDTH]) begin
                        // trial >= 0
                        accum   <= trial;
                        q_build <= {q_build[NBITS-2:0], 1'b1};
                    end else begin
                        // trial < 0, restore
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
                    if (dbz_flag) begin
                        quotient    <= {WIDTH{1'b0}};
                        div_by_zero <= 1'b1;
                    end else begin
                        // The quotient is in q_build. Lower WIDTH bits are the result.
                        if (result_neg)
                            quotient <= ~q_build[WIDTH-1:0] + 1;
                        else
                            quotient <= q_build[WIDTH-1:0];
                        div_by_zero <= 1'b0;
                    end
                    valid_out <= 1'b1;
                    state     <= S_IDLE;
                end
            endcase
        end
    end

endmodule

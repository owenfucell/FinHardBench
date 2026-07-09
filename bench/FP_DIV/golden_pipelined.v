// Fully-pipelined fixed-point divider (restoring division)
// Pipeline depth = WIDTH + FRAC stages. Accepts one new input every clock cycle.
// Latency = WIDTH+FRAC cycles; throughput = 1 result/cycle.
//
// Same interface as the iterative golden.v so the same testbench works.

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

    localparam NBITS = WIDTH + FRAC;  // number of pipeline stages / quotient bits

    // ----------------------------------------------------------------
    // Stage 0 input pre-processing (registered)
    // ----------------------------------------------------------------
    // We compute absolute values and the shifted numerator before
    // entering the pipeline.

    wire [WIDTH-1:0] abs_dividend_w = dividend[WIDTH-1] ? (~dividend + 1) : dividend;
    wire [WIDTH-1:0] abs_divisor_w  = divisor[WIDTH-1]  ? (~divisor  + 1) : divisor;

    // Pipeline registers: for each stage i (0 .. NBITS-1) we keep
    //   numer    : remaining numerator bits   [NBITS-1:0]
    //   denom    : unsigned divisor            [WIDTH-1:0]
    //   accum    : partial remainder           [WIDTH:0]   (WIDTH+1 bits)
    //   q_build  : quotient bits assembled     [NBITS-1:0]
    //   neg_flag : result sign
    //   dbz_flag : divide-by-zero
    //   vld      : data valid

    // Stage 0 outputs (input to stage-1 pipeline register)
    // We use arrays of size NBITS+1: index 0 is the "pre-pipeline" value,
    // indices 1..NBITS are registered outputs of stages 1..NBITS.

    reg [NBITS-1:0] numer_r   [0:NBITS];
    reg [WIDTH-1:0] denom_r   [0:NBITS];
    reg [WIDTH:0]   accum_r   [0:NBITS];
    reg [NBITS-1:0] q_build_r [0:NBITS];
    reg              neg_r     [0:NBITS];
    reg              dbz_r     [0:NBITS];
    reg              vld_r     [0:NBITS];

    // ----------------------------------------------------------------
    // Input stage (stage 0 register load)
    // ----------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst_n) begin
            vld_r[0]     <= 1'b0;
            numer_r[0]   <= {NBITS{1'b0}};
            denom_r[0]   <= {WIDTH{1'b0}};
            accum_r[0]   <= {(WIDTH+1){1'b0}};
            q_build_r[0] <= {NBITS{1'b0}};
            neg_r[0]     <= 1'b0;
            dbz_r[0]     <= 1'b0;
        end else begin
            vld_r[0] <= valid_in;
            if (valid_in) begin
                numer_r[0]   <= {abs_dividend_w, {FRAC{1'b0}}};
                denom_r[0]   <= abs_divisor_w;
                accum_r[0]   <= {(WIDTH+1){1'b0}};
                q_build_r[0] <= {NBITS{1'b0}};
                neg_r[0]     <= dividend[WIDTH-1] ^ divisor[WIDTH-1];
                dbz_r[0]     <= (divisor == {WIDTH{1'b0}});
            end else begin
                numer_r[0]   <= {NBITS{1'b0}};
                denom_r[0]   <= {WIDTH{1'b0}};
                accum_r[0]   <= {(WIDTH+1){1'b0}};
                q_build_r[0] <= {NBITS{1'b0}};
                neg_r[0]     <= 1'b0;
                dbz_r[0]     <= 1'b0;
            end
        end
    end

    // ----------------------------------------------------------------
    // Generate NBITS pipeline stages (one restoring-division step each)
    // ----------------------------------------------------------------
    genvar s;
    generate
        for (s = 0; s < NBITS; s = s + 1) begin : stage
            // Combinational: restoring division step
            wire [WIDTH:0] acc_shifted = {accum_r[s][WIDTH-1:0], numer_r[s][NBITS-1]};
            wire [WIDTH:0] trial       = acc_shifted - {1'b0, denom_r[s]};

            wire           q_bit       = ~trial[WIDTH]; // 1 if trial >= 0

            wire [WIDTH:0]   next_accum   = q_bit ? trial : acc_shifted;
            wire [NBITS-1:0] next_q_build = {q_build_r[s][NBITS-2:0], q_bit};
            wire [NBITS-1:0] next_numer   = {numer_r[s][NBITS-2:0], 1'b0};

            // Register the outputs into stage s+1
            always @(posedge clk) begin
                if (!rst_n) begin
                    vld_r[s+1]     <= 1'b0;
                    accum_r[s+1]   <= {(WIDTH+1){1'b0}};
                    q_build_r[s+1] <= {NBITS{1'b0}};
                    numer_r[s+1]   <= {NBITS{1'b0}};
                    denom_r[s+1]   <= {WIDTH{1'b0}};
                    neg_r[s+1]     <= 1'b0;
                    dbz_r[s+1]     <= 1'b0;
                end else begin
                    vld_r[s+1]     <= vld_r[s];
                    denom_r[s+1]   <= denom_r[s];
                    neg_r[s+1]     <= neg_r[s];
                    dbz_r[s+1]     <= dbz_r[s];

                    if (vld_r[s] && !dbz_r[s]) begin
                        accum_r[s+1]   <= next_accum;
                        q_build_r[s+1] <= next_q_build;
                        numer_r[s+1]   <= next_numer;
                    end else begin
                        accum_r[s+1]   <= {(WIDTH+1){1'b0}};
                        q_build_r[s+1] <= {NBITS{1'b0}};
                        numer_r[s+1]   <= {NBITS{1'b0}};
                    end
                end
            end
        end
    endgenerate

    // ----------------------------------------------------------------
    // Output stage: sign correction & divide-by-zero
    // ----------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst_n) begin
            quotient    <= {WIDTH{1'b0}};
            valid_out   <= 1'b0;
            div_by_zero <= 1'b0;
        end else begin
            valid_out <= vld_r[NBITS];
            if (vld_r[NBITS]) begin
                if (dbz_r[NBITS]) begin
                    quotient    <= {WIDTH{1'b0}};
                    div_by_zero <= 1'b1;
                end else begin
                    if (neg_r[NBITS])
                        quotient <= ~q_build_r[NBITS][WIDTH-1:0] + 1;
                    else
                        quotient <= q_build_r[NBITS][WIDTH-1:0];
                    div_by_zero <= 1'b0;
                end
            end else begin
                quotient    <= {WIDTH{1'b0}};
                div_by_zero <= 1'b0;
            end
        end
    end

endmodule

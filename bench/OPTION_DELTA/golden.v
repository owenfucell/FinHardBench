`timescale 1ns/1ps

module option_delta #(
    parameter WIDTH = 32,
    parameter FRAC  = 16
)(
    input  wire                       clk,
    input  wire                       rst_n,
    input  wire signed [WIDTH-1:0]    spot_price,
    input  wire signed [WIDTH-1:0]    strike_price,
    input  wire signed [WIDTH-1:0]    time_to_expiry,
    input  wire signed [WIDTH-1:0]    volatility,
    input  wire signed [WIDTH-1:0]    risk_free_rate,
    input  wire                       valid_in,
    output reg  signed [WIDTH-1:0]    delta_out,
    output reg                        valid_out
);

    // ----------------------------------------------------------------
    // Fixed-point helpers
    // ----------------------------------------------------------------
    localparam signed [WIDTH-1:0] ONE  = {{(WIDTH-FRAC-1){1'b0}}, 1'b1, {FRAC{1'b0}}};
    localparam signed [WIDTH-1:0] TWO  = {{(WIDTH-FRAC-2){1'b0}}, 2'b10, {FRAC{1'b0}}};
    localparam signed [WIDTH-1:0] HALF = {{(WIDTH-FRAC){1'b0}}, 1'b1, {(FRAC-1){1'b0}}};

    function signed [WIDTH-1:0] fp_mul;
        input signed [WIDTH-1:0] a, b;
        reg signed [2*WIDTH-1:0] tmp;
        begin
            tmp = a * b;
            fp_mul = tmp[WIDTH-1+FRAC:FRAC];
        end
    endfunction

    function signed [WIDTH-1:0] fp_div;
        input signed [WIDTH-1:0] a, b;
        reg signed [2*WIDTH-1:0] num, den;
        begin
            num = a;       // auto sign-extension by assignment to wider signed reg
            num = num <<< FRAC;
            den = b;       // auto sign-extension
            fp_div = num / den;
        end
    endfunction

    // ----------------------------------------------------------------
    // ln(x) for x > 0 using the identity:
    //   ln(x) = 2 * atanh((x-1)/(x+1))
    //   atanh(z) ≈ z + z³/3 + z⁵/5 + z⁷/7  for |z| < 1
    // This converges much better than ln(1+y) because |(x-1)/(x+1)| < |x-1|
    // For x in [0.25, 4], z = (x-1)/(x+1) is in [-0.6, 0.6], so 7 terms suffice
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_ln;
        input signed [WIDTH-1:0] x; // x > 0 in Q16.16
        reg signed [WIDTH-1:0] numer_ln, denom_ln;
        reg signed [WIDTH-1:0] z, z2, z3, z5, z7, z9;
        reg signed [WIDTH-1:0] result;
        // Constants: 1/3 ≈ 0x5555, 1/5 ≈ 0x3333, 1/7 ≈ 0x2492, 1/9 ≈ 0x1C72
        localparam signed [WIDTH-1:0] INV3 = 32'sh00005555;
        localparam signed [WIDTH-1:0] INV5 = 32'sh00003333;
        localparam signed [WIDTH-1:0] INV7 = 32'sh00002492;
        localparam signed [WIDTH-1:0] INV9 = 32'sh00001C72;
        begin
            // z = (x - 1) / (x + 1)
            numer_ln = x - ONE;
            denom_ln = x + ONE;
            z = fp_div(numer_ln, denom_ln);
            z2 = fp_mul(z, z);
            z3 = fp_mul(z2, z);
            z5 = fp_mul(z3, z2);
            z7 = fp_mul(z5, z2);
            z9 = fp_mul(z7, z2);
            // atanh(z) ≈ z + z³/3 + z⁵/5 + z⁷/7 + z⁹/9
            result = z + fp_mul(z3, INV3) + fp_mul(z5, INV5) + fp_mul(z7, INV7) + fp_mul(z9, INV9);
            // ln(x) = 2 * atanh(z)
            fp_ln = result <<< 1;
        end
    endfunction

    // ----------------------------------------------------------------
    // sqrt(x) using Newton-Raphson: y_{n+1} = (y_n + x/y_n) / 2
    // Initial guess: x/2 (or use bit manipulation for better guess)
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_sqrt;
        input signed [WIDTH-1:0] x;
        reg signed [WIDTH-1:0] guess, new_guess;
        integer i;
        begin
            if (x <= 0) begin
                fp_sqrt = 0;
            end else begin
                // Initial guess: x if x < 1, else 1 + (x-1)/2
                if (x < ONE)
                    guess = (x + ONE) >>> 1; // average of x and 1
                else
                    guess = (x >>> 1) + HALF;
                // 5 Newton-Raphson iterations
                for (i = 0; i < 5; i = i + 1) begin
                    new_guess = (guess + fp_div(x, guess)) >>> 1;
                    guess = new_guess;
                end
                fp_sqrt = guess;
            end
        end
    endfunction

    // ----------------------------------------------------------------
    // exp(-x) for x >= 0 using range reduction + Taylor series
    // Range reduction: while x > 1, halve x and square the result
    // exp(-x) = exp(-x/2)^2
    // For x <= 1: use Taylor series 1 - x + x²/2 - x³/6 + x⁴/24 - x⁵/120
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_exp_neg_small;
        input signed [WIDTH-1:0] x; // 0 <= x <= 1
        reg signed [WIDTH-1:0] x2, x3, x4, x5;
        reg signed [WIDTH-1:0] result;
        localparam signed [WIDTH-1:0] INV6   = 32'sh00002AAA; // 1/6
        localparam signed [WIDTH-1:0] INV24  = 32'sh00000AAA; // 1/24
        localparam signed [WIDTH-1:0] INV120 = 32'sh00000222; // 1/120
        begin
            x2 = fp_mul(x, x);
            x3 = fp_mul(x2, x);
            x4 = fp_mul(x3, x);
            x5 = fp_mul(x4, x);
            result = ONE - x + (x2 >>> 1) - fp_mul(x3, INV6) + fp_mul(x4, INV24) - fp_mul(x5, INV120);
            if (result < 0) result = 0;
            if (result > ONE) result = ONE;
            fp_exp_neg_small = result;
        end
    endfunction

    function signed [WIDTH-1:0] fp_exp_neg;
        input signed [WIDTH-1:0] x; // x >= 0, computes exp(-x)
        reg signed [WIDTH-1:0] reduced;
        reg signed [WIDTH-1:0] result;
        integer shifts;
        begin
            // Range reduction: divide x by 2^shifts until x <= 1.0
            reduced = x;
            shifts = 0;
            while (reduced > ONE && shifts < 16) begin
                reduced = reduced >>> 1;
                shifts = shifts + 1;
            end
            // Compute exp(-reduced) using Taylor
            result = fp_exp_neg_small(reduced);
            // Square back: exp(-x) = exp(-reduced)^(2^shifts)
            begin : sq_loop
                integer i;
                for (i = 0; i < shifts; i = i + 1)
                    result = fp_mul(result, result);
            end
            fp_exp_neg = result;
        end
    endfunction

    // ----------------------------------------------------------------
    // N(x) - cumulative normal using Abramowitz & Stegun
    // N(x) ≈ 1 - n(x)*(a1*t + a2*t² + a3*t³) for x >= 0
    // where t = 1/(1 + 0.33267*|x|), n(x) = exp(-x²/2) / sqrt(2*pi)
    // For x < 0: N(x) = 1 - N(-x)
    // a1 = 0.4361836,  a2 = -0.1201676,  a3 = 0.9372980
    // 1/sqrt(2*pi) ≈ 0.39894228
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_cdf;
        input signed [WIDTH-1:0] x;
        reg signed [WIDTH-1:0] abs_x, x_sq_half;
        reg signed [WIDTH-1:0] n_x;  // n(x) = pdf
        reg signed [WIDTH-1:0] t, t2, t3;
        reg signed [WIDTH-1:0] poly;
        reg signed [WIDTH-1:0] result;
        reg is_neg;
        // Constants in Q16.16
        // 0.33267 ≈ 0x00005539
        // a1 = 0.4361836 ≈ 0x00006FA4
        // a2 = -0.1201676 ≈ 0xFFFF1178 (but we'll handle sign explicitly)
        // |a2| = 0.1201676 ≈ 0x00001EB6
        // a3 = 0.9372980 ≈ 0x0000EFED
        // 1/sqrt(2*pi) = 0.39894228 ≈ 0x00006628
        localparam signed [WIDTH-1:0] K_COEFF  = 32'sh00005539; // 0.33267
        localparam signed [WIDTH-1:0] A1       = 32'sh00006FA4; // 0.4361836
        localparam signed [WIDTH-1:0] A2_ABS   = 32'sh00001EB6; // 0.1201676
        localparam signed [WIDTH-1:0] A3       = 32'sh0000EFED; // 0.9372980
        localparam signed [WIDTH-1:0] INV_S2PI = 32'sh00006628; // 1/sqrt(2*pi) = 0.39894228
        begin
            is_neg = x[WIDTH-1]; // sign bit
            abs_x = is_neg ? -x : x;

            // t = 1 / (1 + 0.33267 * |x|)
            t = fp_div(ONE, ONE + fp_mul(K_COEFF, abs_x));

            // n(x) = exp(-x²/2) / sqrt(2*pi) = exp(-x²/2) * (1/sqrt(2*pi))
            x_sq_half = fp_mul(abs_x, abs_x) >>> 1;
            n_x = fp_mul(fp_exp_neg(x_sq_half), INV_S2PI);

            // poly = a1*t + a2*t² + a3*t³
            t2 = fp_mul(t, t);
            t3 = fp_mul(t2, t);
            poly = fp_mul(A1, t) - fp_mul(A2_ABS, t2) + fp_mul(A3, t3);

            result = ONE - fp_mul(n_x, poly);

            // Clamp to [0, 1]
            if (result < 0) result = 0;
            if (result > ONE) result = ONE;

            if (is_neg)
                fp_cdf = ONE - result;
            else
                fp_cdf = result;
        end
    endfunction

    // ----------------------------------------------------------------
    // State machine
    // ----------------------------------------------------------------
    localparam S_IDLE = 3'd0;
    localparam S_COMP = 3'd1;
    localparam S_DONE = 3'd2;

    reg [2:0] state;
    reg signed [WIDTH-1:0] l_S, l_K, l_T, l_sigma, l_r;

    always @(posedge clk) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            valid_out <= 1'b0;
            delta_out <= 0;
        end else begin
            valid_out <= 1'b0;
            case (state)
                S_IDLE: begin
                    if (valid_in) begin
                        l_S     <= spot_price;
                        l_K     <= strike_price;
                        l_T     <= time_to_expiry;
                        l_sigma <= volatility;
                        l_r     <= risk_free_rate;
                        state   <= S_COMP;
                    end
                end

                S_COMP: begin
                    // Compute d1 = (ln(S/K) + (r + sigma²/2)*T) / (sigma*sqrt(T))
                    begin : compute_block
                        reg signed [WIDTH-1:0] ratio;
                        reg signed [WIDTH-1:0] ln_ratio;
                        reg signed [WIDTH-1:0] sigma_sq;
                        reg signed [WIDTH-1:0] drift;
                        reg signed [WIDTH-1:0] sqrt_T;
                        reg signed [WIDTH-1:0] d1;
                        reg signed [WIDTH-1:0] denom;
                        reg signed [WIDTH-1:0] numer;

                        // ln(S/K): compute S/K then ln(S/K)
                        ratio = fp_div(l_S, l_K);
                        ln_ratio = fp_ln(ratio);

                        // (r + sigma²/2) * T
                        sigma_sq = fp_mul(l_sigma, l_sigma);
                        drift = fp_mul(l_r + (sigma_sq >>> 1), l_T);

                        // sigma * sqrt(T)
                        sqrt_T = fp_sqrt(l_T);
                        denom = fp_mul(l_sigma, sqrt_T);

                        // d1
                        numer = ln_ratio + drift;
                        d1 = fp_div(numer, denom);

                        // delta = N(d1)
                        delta_out <= fp_cdf(d1);
                    end
                    state <= S_DONE;
                end

                S_DONE: begin
                    valid_out <= 1'b1;
                    state     <= S_IDLE;
                end
            endcase
        end
    end

endmodule

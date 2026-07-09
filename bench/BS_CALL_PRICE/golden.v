`timescale 1ns/1ps

module bs_call_price #(
    parameter WIDTH     = 32,
    parameter FRAC      = 16,
    parameter PRECISION = 4
)(
    input  wire                       clk,
    input  wire                       rst_n,
    input  wire signed [WIDTH-1:0]    spot_price,
    input  wire signed [WIDTH-1:0]    strike_price,
    input  wire signed [WIDTH-1:0]    time_to_expiry,
    input  wire signed [WIDTH-1:0]    volatility,
    input  wire signed [WIDTH-1:0]    risk_free_rate,
    input  wire                       valid_in,
    output reg  signed [WIDTH-1:0]    call_price,
    output reg                        valid_out
);

    // ----------------------------------------------------------------
    // Fixed-point constants
    // ----------------------------------------------------------------
    localparam signed [WIDTH-1:0] ONE  = {{(WIDTH-FRAC-1){1'b0}}, 1'b1, {FRAC{1'b0}}};
    localparam signed [WIDTH-1:0] HALF = {{(WIDTH-FRAC){1'b0}}, 1'b1, {(FRAC-1){1'b0}}};

    // ----------------------------------------------------------------
    // Fixed-point multiply: (a * b) >> FRAC
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_mul;
        input signed [WIDTH-1:0] a, b;
        reg signed [2*WIDTH-1:0] tmp;
        begin
            tmp = a * b;
            fp_mul = tmp[WIDTH-1+FRAC:FRAC];
        end
    endfunction

    // ----------------------------------------------------------------
    // Fixed-point divide: (a << FRAC) / b
    // Uses signed intermediate to avoid unsigned conversion bug
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_div;
        input signed [WIDTH-1:0] a, b;
        reg signed [2*WIDTH-1:0] num, den;
        begin
            num = a;
            num = num <<< FRAC;
            den = b;
            fp_div = num / den;
        end
    endfunction

    // ----------------------------------------------------------------
    // ln(x) for x > 0 using 2*atanh((x-1)/(x+1))
    // atanh(z) ≈ z + z³/3 + z⁵/5 + z⁷/7 + z⁹/9
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_ln;
        input signed [WIDTH-1:0] x;
        reg signed [WIDTH-1:0] numer_ln, denom_ln;
        reg signed [WIDTH-1:0] z, z2, z3, z5, z7, z9;
        reg signed [WIDTH-1:0] result;
        localparam signed [WIDTH-1:0] INV3 = 32'sh00005555;
        localparam signed [WIDTH-1:0] INV5 = 32'sh00003333;
        localparam signed [WIDTH-1:0] INV7 = 32'sh00002492;
        localparam signed [WIDTH-1:0] INV9 = 32'sh00001C72;
        begin
            numer_ln = x - ONE;
            denom_ln = x + ONE;
            z = fp_div(numer_ln, denom_ln);
            z2 = fp_mul(z, z);
            z3 = fp_mul(z2, z);
            z5 = fp_mul(z3, z2);
            z7 = fp_mul(z5, z2);
            z9 = fp_mul(z7, z2);
            result = z + fp_mul(z3, INV3) + fp_mul(z5, INV5) + fp_mul(z7, INV7) + fp_mul(z9, INV9);
            fp_ln = result <<< 1;
        end
    endfunction

    // ----------------------------------------------------------------
    // sqrt(x) using Newton-Raphson, 5 iterations
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_sqrt;
        input signed [WIDTH-1:0] x;
        reg signed [WIDTH-1:0] guess, new_guess;
        integer i;
        begin
            if (x <= 0) begin
                fp_sqrt = 0;
            end else begin
                if (x < ONE)
                    guess = (x + ONE) >>> 1;
                else
                    guess = (x >>> 1) + HALF;
                for (i = 0; i < 5; i = i + 1) begin
                    new_guess = (guess + fp_div(x, guess)) >>> 1;
                    guess = new_guess;
                end
                fp_sqrt = guess;
            end
        end
    endfunction

    // ----------------------------------------------------------------
    // exp(-x) with range reduction + Taylor series
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_exp_neg_small;
        input signed [WIDTH-1:0] x;
        reg signed [WIDTH-1:0] x2, x3, x4, x5;
        reg signed [WIDTH-1:0] result;
        localparam signed [WIDTH-1:0] INV6   = 32'sh00002AAA;
        localparam signed [WIDTH-1:0] INV24  = 32'sh00000AAA;
        localparam signed [WIDTH-1:0] INV120 = 32'sh00000222;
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
        input signed [WIDTH-1:0] x;
        reg signed [WIDTH-1:0] reduced;
        reg signed [WIDTH-1:0] result;
        integer shifts;
        begin
            reduced = x;
            shifts = 0;
            while (reduced > ONE && shifts < 16) begin
                reduced = reduced >>> 1;
                shifts = shifts + 1;
            end
            result = fp_exp_neg_small(reduced);
            begin : sq_loop
                integer i;
                for (i = 0; i < shifts; i = i + 1)
                    result = fp_mul(result, result);
            end
            fp_exp_neg = result;
        end
    endfunction

    // ----------------------------------------------------------------
    // N(x) - cumulative normal (Abramowitz & Stegun)
    // ----------------------------------------------------------------
    function signed [WIDTH-1:0] fp_cdf;
        input signed [WIDTH-1:0] x;
        reg signed [WIDTH-1:0] abs_x, x_sq_half;
        reg signed [WIDTH-1:0] n_x;
        reg signed [WIDTH-1:0] t, t2, t3;
        reg signed [WIDTH-1:0] poly;
        reg signed [WIDTH-1:0] result;
        reg is_neg;
        localparam signed [WIDTH-1:0] K_COEFF  = 32'sh00005539; // 0.33267
        localparam signed [WIDTH-1:0] A1       = 32'sh00006FA4; // 0.4361836
        localparam signed [WIDTH-1:0] A2_ABS   = 32'sh00001EB6; // 0.1201676
        localparam signed [WIDTH-1:0] A3       = 32'sh0000EFED; // 0.9372980
        localparam signed [WIDTH-1:0] INV_S2PI = 32'sh00006628; // 1/sqrt(2*pi)
        begin
            is_neg = x[WIDTH-1];
            abs_x = is_neg ? -x : x;
            t = fp_div(ONE, ONE + fp_mul(K_COEFF, abs_x));
            x_sq_half = fp_mul(abs_x, abs_x) >>> 1;
            n_x = fp_mul(fp_exp_neg(x_sq_half), INV_S2PI);
            t2 = fp_mul(t, t);
            t3 = fp_mul(t2, t);
            poly = fp_mul(A1, t) - fp_mul(A2_ABS, t2) + fp_mul(A3, t3);
            result = ONE - fp_mul(n_x, poly);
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
            state      <= S_IDLE;
            valid_out  <= 1'b0;
            call_price <= 0;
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
                    begin : compute_block
                        reg signed [WIDTH-1:0] ratio, ln_ratio;
                        reg signed [WIDTH-1:0] sigma_sq, drift;
                        reg signed [WIDTH-1:0] sqrt_T, sig_sqrt_T;
                        reg signed [WIDTH-1:0] d1, d2, numer;
                        reg signed [WIDTH-1:0] nd1, nd2;
                        reg signed [WIDTH-1:0] disc;
                        reg signed [WIDTH-1:0] price;

                        // d1 = (ln(S/K) + (r + sigma²/2)*T) / (sigma*sqrt(T))
                        ratio = fp_div(l_S, l_K);
                        ln_ratio = fp_ln(ratio);
                        sigma_sq = fp_mul(l_sigma, l_sigma);
                        drift = fp_mul(l_r + (sigma_sq >>> 1), l_T);
                        sqrt_T = fp_sqrt(l_T);
                        sig_sqrt_T = fp_mul(l_sigma, sqrt_T);
                        numer = ln_ratio + drift;
                        d1 = fp_div(numer, sig_sqrt_T);

                        // d2 = d1 - sigma * sqrt(T)
                        d2 = d1 - sig_sqrt_T;

                        // N(d1), N(d2)
                        nd1 = fp_cdf(d1);
                        nd2 = fp_cdf(d2);

                        // exp(-r*T)
                        disc = fp_exp_neg(fp_mul(l_r, l_T));

                        // C = S*N(d1) - K*exp(-rT)*N(d2)
                        price = fp_mul(l_S, nd1) - fp_mul(fp_mul(l_K, disc), nd2);
                        if (price < 0) price = 0;
                        call_price <= price;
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

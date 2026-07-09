`timescale 1ns/1ps

module binom_pricer #(
    parameter WIDTH   = 32,
    parameter FRAC    = 16,
    parameter N_STEPS = 8
)(
    input  wire                       clk,
    input  wire                       rst_n,
    input  wire signed [WIDTH-1:0]    spot,
    input  wire signed [WIDTH-1:0]    strike,
    input  wire signed [WIDTH-1:0]    up_factor,
    input  wire signed [WIDTH-1:0]    down_factor,
    input  wire signed [WIDTH-1:0]    discount,
    input  wire                       is_call,
    input  wire                       valid_in,
    output reg  signed [WIDTH-1:0]    option_price,
    output reg                        valid_out
);

    // State machine
    localparam S_IDLE     = 3'd0;
    localparam S_POWERS   = 3'd1;  // compute u^j and d^(N-j) powers
    localparam S_PAYOFF   = 3'd2;  // compute terminal payoffs
    localparam S_BACKWARD = 3'd3;  // backward induction
    localparam S_DONE     = 3'd4;

    reg [2:0] state;

    // Latched inputs
    reg signed [WIDTH-1:0] l_spot, l_strike, l_up, l_down, l_disc;
    reg l_is_call;

    // Node values array
    reg signed [WIDTH-1:0] V [0:N_STEPS];

    // Power arrays for u^j and d^(N-j)
    reg signed [WIDTH-1:0] pow_u [0:N_STEPS];
    reg signed [WIDTH-1:0] pow_d [0:N_STEPS];

    // Risk-neutral probability p and (1-p) in Q16.16
    reg signed [WIDTH-1:0] prob_p;
    reg signed [WIDTH-1:0] prob_1mp;

    // Counters
    reg [7:0] step_i;   // current backward step (N_STEPS-1 down to 0)
    reg [7:0] node_j;   // current node index within step
    reg [7:0] power_idx; // index for computing powers

    // Fixed-point multiply: (a * b) >> FRAC
    function signed [WIDTH-1:0] fp_mul;
        input signed [WIDTH-1:0] a;
        input signed [WIDTH-1:0] b;
        reg signed [2*WIDTH-1:0] tmp;
        begin
            tmp = a * b;
            fp_mul = tmp[WIDTH-1+FRAC:FRAC];
        end
    endfunction

    // Fixed-point divide: (a << FRAC) / b  — simple iterative not needed here,
    // we do it combinationally for small values
    // Actually let's compute p differently: p = (inv_disc - d) / (u - d)
    // where inv_disc = 1/discount. We'll approximate 1/discount with Newton-Raphson.

    // Instead, let's precompute p during POWERS state using long division approach.
    // For simplicity, we compute: numerator = (1<<FRAC)/discount - down_factor (shifted properly)
    //                             denominator = up_factor - down_factor
    // Then p = (numerator << FRAC) / denominator

    reg signed [2*WIDTH-1:0] div_num;
    reg signed [WIDTH-1:0]   div_den;
    reg signed [WIDTH-1:0]   div_quot;

    // Simple sequential divider (we have many cycles anyway)
    // We'll just do combinational division during setup since N_STEPS is small

    integer k; // loop variable for reset

    always @(posedge clk) begin
        if (!rst_n) begin
            state       <= S_IDLE;
            valid_out   <= 1'b0;
            option_price <= {WIDTH{1'b0}};
            for (k = 0; k <= N_STEPS; k = k + 1) begin
                V[k]     <= {WIDTH{1'b0}};
                pow_u[k] <= {WIDTH{1'b0}};
                pow_d[k] <= {WIDTH{1'b0}};
            end
        end else begin
            valid_out <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (valid_in) begin
                        l_spot    <= spot;
                        l_strike  <= strike;
                        l_up      <= up_factor;
                        l_down    <= down_factor;
                        l_disc    <= discount;
                        l_is_call <= is_call;

                        // Initialize powers: u^0 = 1.0, d^0 = 1.0
                        pow_u[0] <= {{(WIDTH-FRAC-1){1'b0}}, 1'b1, {FRAC{1'b0}}}; // 1.0
                        pow_d[0] <= {{(WIDTH-FRAC-1){1'b0}}, 1'b1, {FRAC{1'b0}}}; // 1.0
                        power_idx <= 8'd1;
                        state     <= S_POWERS;
                    end
                end

                S_POWERS: begin
                    // Compute pow_u[power_idx] = pow_u[power_idx-1] * up_factor
                    // Compute pow_d[power_idx] = pow_d[power_idx-1] * down_factor
                    pow_u[power_idx] <= fp_mul(pow_u[power_idx - 1], l_up);
                    pow_d[power_idx] <= fp_mul(pow_d[power_idx - 1], l_down);

                    if (power_idx == N_STEPS) begin
                        // Also compute risk-neutral probability p
                        // p = (1/discount - d) / (u - d)
                        // 1/discount ≈ we receive it precomputed or approximate
                        // Actually, let's define: the user provides discount = exp(-r*dt)
                        // so 1/discount = exp(r*dt). We need this.
                        // Alternative: p = (1.0/discount - d) / (u - d)
                        // Let's compute it: since discount ≈ 0.95-0.99, 1/discount ≈ 1.01-1.05
                        // We'll compute via: inv = (1 << 2*FRAC) / discount (integer division)
                        state <= S_PAYOFF;
                        node_j <= 8'd0;
                    end else begin
                        power_idx <= power_idx + 8'd1;
                    end
                end

                S_PAYOFF: begin
                    // Compute terminal payoff for node_j
                    // asset_price = spot * u^node_j * d^(N-node_j)
                    // payoff = max(0, asset - strike) for call
                    // payoff = max(0, strike - asset) for put
                    begin : payoff_block
                        reg signed [WIDTH-1:0] asset;
                        reg signed [WIDTH-1:0] ud_prod;
                        reg signed [WIDTH-1:0] payoff;
                        // u^j * d^(N-j)
                        ud_prod = fp_mul(pow_u[node_j], pow_d[N_STEPS - node_j]);
                        asset = fp_mul(l_spot, ud_prod);

                        if (l_is_call) begin
                            payoff = asset - l_strike;
                            if (payoff < 0) payoff = 0;
                        end else begin
                            payoff = l_strike - asset;
                            if (payoff < 0) payoff = 0;
                        end
                        V[node_j] <= payoff;
                    end

                    if (node_j == N_STEPS) begin
                        // Compute p: p = (inv_disc - d) / (u - d)
                        // inv_disc = (1 << 2*FRAC) / discount  (gives Q16.16 result)
                        begin : prob_block
                            reg signed [2*WIDTH-1:0] one_shifted;
                            reg signed [WIDTH-1:0] inv_disc;
                            reg signed [WIDTH-1:0] numer;
                            reg signed [WIDTH-1:0] denom;
                            reg signed [2*WIDTH-1:0] p_tmp;
                            one_shifted = 1;
                            one_shifted = one_shifted <<< (2*FRAC);
                            begin : inv_block
                                reg signed [2*WIDTH-1:0] disc_ext;
                                disc_ext = l_disc;
                                inv_disc = one_shifted / disc_ext;
                            end
                            numer = inv_disc - l_down;
                            denom = l_up - l_down;
                            // p = numer / denom in Q16.16
                            p_tmp = numer; // auto sign-extend to 2*WIDTH
                            p_tmp = p_tmp <<< FRAC;
                            begin : div_block
                                reg signed [2*WIDTH-1:0] den_ext;
                                den_ext = denom; // auto sign-extend
                                prob_p <= p_tmp / den_ext;
                            end
                        end
                        state   <= S_BACKWARD;
                        step_i  <= N_STEPS - 1;
                        node_j  <= 8'd0;
                    end else begin
                        node_j <= node_j + 8'd1;
                    end
                end

                S_BACKWARD: begin
                    // V[node_j] = discount * (p * V[node_j+1] + (1-p) * V[node_j])
                    begin : backward_block
                        reg signed [WIDTH-1:0] one_fp;
                        reg signed [WIDTH-1:0] p_1mp;
                        reg signed [WIDTH-1:0] weighted;
                        reg signed [WIDTH-1:0] val;
                        one_fp = {{(WIDTH-FRAC-1){1'b0}}, 1'b1, {FRAC{1'b0}}};
                        p_1mp = one_fp - prob_p;
                        weighted = fp_mul(prob_p, V[node_j + 1]) + fp_mul(p_1mp, V[node_j]);
                        val = fp_mul(l_disc, weighted);
                        V[node_j] <= val;
                    end

                    if (node_j == step_i) begin
                        if (step_i == 0) begin
                            state <= S_DONE;
                        end else begin
                            step_i <= step_i - 8'd1;
                            node_j <= 8'd0;
                        end
                    end else begin
                        node_j <= node_j + 8'd1;
                    end
                end

                S_DONE: begin
                    option_price <= V[0];
                    valid_out    <= 1'b1;
                    state        <= S_IDLE;
                end
            endcase
        end
    end

endmodule

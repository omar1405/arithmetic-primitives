// -----------------------------------------------------------------------------
// dadda_tree: column compression of N operands down to two rows.
//
// The operands form a bit heap: column c holds every bit of weight 2^c. Each
// stage places full adders (3:2 counters) and half adders in the columns so
// that no column is higher than the next number of Dadda's sequence
// 2, 3, 4, 6, 9, 13, 19, ... and the last stage leaves at most two bits per
// column. Add out_row0 and out_row1 to get the sum modulo 2^OW.
//
// Signed operands are not sign-extended. The sign bit of each operand enters
// the heap inverted, and the constant -N * 2^(W-1) is added as fixed 1 bits.
//
// A register can follow every STAGES_PER_REG-th stage. The valid bit takes the
// same path. Shared by popcount (N one-bit operands) and csa_tree.
//
// Parameters
//   N               number of operands, 1 or more
//   W               operand width in bits, 1 or more
//   OW              width of the two output rows. Use W + $clog2(N) to hold
//                   any sum. SIGNED needs exactly that value; carries above
//                   OW are dropped.
//   SIGNED          1: operands are two's complement, 0: unsigned
//   STAGES_PER_REG  0: no registers; k: a register after every k-th stage
// -----------------------------------------------------------------------------
module dadda_tree #(
    parameter N              = 4,
    parameter W              = 8,
    parameter OW             = 10,
    parameter SIGNED         = 0,
    parameter STAGES_PER_REG = 0
) (
    input  wire           clk,
    input  wire           rst,
    input  wire           en,
    input  wire           in_valid,
    input  wire [N*W-1:0] in_data,     // operand i is in_data[i*W +: W]
    output wire           out_valid,
    output wire [OW-1:0]  out_row0,
    output wire [OW-1:0]  out_row1
);
    localparam SPR_NZ = (STAGES_PER_REG > 0) ? STAGES_PER_REG : 1;

    // Height of column c of the initial heap. Bit c of the sign constant is
    // bit (c - W + 1) of -N.
    function integer init_height;
        input integer c;
        integer k;
        begin
            k = 0;
            if (SIGNED != 0 && c >= W - 1)
                k = ((-N) >> (c - W + 1)) & 1;
            init_height = ((c < W) ? N : 0) + k;
        end
    endfunction

    // Number of reduction stages for the highest column of the initial heap.
    function integer num_stages;
        input integer dummy;
        integer c, hm, d;
        begin
            hm = dummy;
            for (c = 0; c < OW; c = c + 1)
                if (init_height(c) > hm)
                    hm = init_height(c);
            num_stages = 0;
            for (d = 2; d < hm; d = (d * 3) / 2)
                num_stages = num_stages + 1;
        end
    endfunction

    localparam S = num_stages(0);

    // The reduction plan of one stage (1-based), packed as three 32-bit fields
    // per column c:
    //   [c*96      +: 32]  bits in the column before the stage
    //   [c*96 + 32 +: 32]  full adders placed in the column
    //   [c*96 + 64 +: 32]  half adders placed in the column (0 or 1)
    // Stage S + 1 places no adders and gives the final heights.
    function [OW*96-1:0] stage_plan;
        input integer stage;
        integer t, c, j, d, hcol, he, cin, nfa, nha;
        reg [OW*32-1:0] h;
        begin
            stage_plan = {OW*96{1'b0}};
            for (c = 0; c < OW; c = c + 1)
                h[c*32 +: 32] = init_height(c);
            for (t = 1; t <= stage; t = t + 1) begin
                d = 2;                               // height allowed after stage t
                for (j = 0; j < S - t; j = j + 1)
                    d = (d * 3) / 2;
                cin = 0;                             // carries arriving from column c - 1
                for (c = 0; c < OW; c = c + 1) begin
                    hcol = h[c*32 +: 32];
                    he   = hcol + cin;
                    nfa  = 0;
                    nha  = 0;
                    if (t <= S && he > d) begin
                        nfa = (he - d) / 2;
                        nha = (he - d) % 2;
                    end
                    if (t == stage) begin
                        stage_plan[c*96      +: 32] = hcol;
                        stage_plan[c*96 + 32 +: 32] = nfa;
                        stage_plan[c*96 + 64 +: 32] = nha;
                    end
                    h[c*32 +: 32] = he - 2 * nfa - nha;
                    cin = nfa + nha;
                end
            end
        end
    endfunction

    localparam [OW*96-1:0] FINAL = stage_plan(S + 1);

    wire _unused_ok = &{1'b0, clk, rst, en};

    genvar s, c, j;
    generate
        // g_st[0] is the initial heap, g_st[s] the heap after stage s.
        for (s = 0; s <= S; s = s + 1) begin : g_st
            localparam REG = (s > 0 && STAGES_PER_REG > 0 && (s % SPR_NZ) == 0) ? 1 : 0;
            localparam [OW*96-1:0] PLAN = stage_plan(s);
            wire vq;
            if (s == 0) begin : g_v0
                assign vq = in_valid;
            end else begin : g_v
                valid_pipe #(.DEPTH(REG)) u_valid (
                    .clk(clk), .rst(rst), .en(en), .d(g_st[s-1].vq), .q(vq)
                );
            end

            for (c = 0; c < OW; c = c + 1) begin : g_col
                // Column c before this stage: H bits, of which NFA full adders
                // take 3 each, NHA half adders take 2, and NP pass through.
                localparam integer H   = (s == 0) ? 0 : PLAN[c*96      +: 32];
                localparam integer NFA = (s == 0) ? 0 : PLAN[c*96 + 32 +: 32];
                localparam integer NHA = (s == 0) ? 0 : PLAN[c*96 + 64 +: 32];
                localparam integer CP  = (c == 0) ? 0 : c - 1;
                localparam integer PFA = (s == 0 || c == 0) ? 0 : PLAN[CP*96 + 32 +: 32];
                localparam integer PHA = (s == 0 || c == 0) ? 0 : PLAN[CP*96 + 64 +: 32];
                localparam integer NP  = H - 3 * NFA - 2 * NHA;
                // Column c after this stage.
                localparam integer HN  = (s == 0) ? init_height(c) : NP + NFA + NHA + PFA + PHA;

                for (j = 0; j < NFA; j = j + 1) begin : g_fa
                    wire a   = g_st[s-1].g_col[c].g_q[3*j].qb;
                    wire b   = g_st[s-1].g_col[c].g_q[3*j+1].qb;
                    wire ci  = g_st[s-1].g_col[c].g_q[3*j+2].qb;
                    wire x   = a ^ b;
                    wire s_o = x ^ ci;
                    if (c < OW - 1) begin : g_c
                        wire c_o = (a & b) | (x & ci);
                    end
                end

                if (NHA != 0) begin : g_ha
                    wire a   = g_st[s-1].g_col[c].g_q[3*NFA].qb;
                    wire b   = g_st[s-1].g_col[c].g_q[3*NFA+1].qb;
                    wire s_o = a ^ b;
                    if (c < OW - 1) begin : g_c
                        wire c_o = a & b;
                    end
                end

                // Bit order after the stage: passed bits, full adder sums, the
                // half adder sum, then the carries from column c - 1.
                for (j = 0; j < HN; j = j + 1) begin : g_d
                    wire db;
                    if (s == 0) begin : g_init
                        if (c < W && j < N) begin : g_op
                            if (SIGNED != 0 && c == W - 1) begin : g_inv
                                assign db = ~in_data[j*W + c];
                            end else begin : g_pos
                                assign db = in_data[j*W + c];
                            end
                        end else begin : g_const
                            assign db = 1'b1;
                        end
                    end else begin : g_red
                        if (j < NP) begin : g_pass
                            assign db = g_st[s-1].g_col[c].g_q[3*NFA + 2*NHA + j].qb;
                        end else if (j < NP + NFA) begin : g_fs
                            assign db = g_st[s].g_col[c].g_fa[j - NP].s_o;
                        end else if (j < NP + NFA + NHA) begin : g_hs
                            assign db = g_st[s].g_col[c].g_ha.s_o;
                        end else if (j < NP + NFA + NHA + PFA) begin : g_fc
                            assign db = g_st[s].g_col[c-1].g_fa[j - NP - NFA - NHA].g_c.c_o;
                        end else begin : g_hc
                            assign db = g_st[s].g_col[c-1].g_ha.g_c.c_o;
                        end
                    end
                end

                // One register for the whole column.
                if (REG != 0 && HN > 0) begin : g_reg
                    wire [HN-1:0] dv;
                    wire [HN-1:0] qv;
                    for (j = 0; j < HN; j = j + 1) begin : g_pack
                        assign dv[j] = g_st[s].g_col[c].g_d[j].db;
                    end
                    delay_line #(.WIDTH(HN), .DEPTH(1)) u_reg (
                        .clk(clk), .en(en), .d(dv), .q(qv)
                    );
                end

                // The bits of the column that the next stage reads.
                for (j = 0; j < HN; j = j + 1) begin : g_q
                    wire qb;
                    if (REG != 0) begin : g_r
                        assign qb = g_st[s].g_col[c].g_reg.qv[j];
                    end else begin : g_w
                        assign qb = g_st[s].g_col[c].g_d[j].db;
                    end
                end
            end
        end

        for (c = 0; c < OW; c = c + 1) begin : g_out
            localparam integer HF = FINAL[c*96 +: 32];
            if (HF >= 1) begin : g_r0
                assign out_row0[c] = g_st[S].g_col[c].g_q[0].qb;
            end else begin : g_z0
                assign out_row0[c] = 1'b0;
            end
            if (HF >= 2) begin : g_r1
                assign out_row1[c] = g_st[S].g_col[c].g_q[1].qb;
            end else begin : g_z1
                assign out_row1[c] = 1'b0;
            end
        end
    endgenerate

    assign out_valid = g_st[S].vq;
endmodule

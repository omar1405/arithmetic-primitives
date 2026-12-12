// -----------------------------------------------------------------------------
// barrel_shifter: logical or arithmetic shift, left or right, in log stages.
//
// One 2-to-1 multiplexer level per bit of the shift amount, the largest shift
// first. The core shifts right only; a left shift reverses the bits before and
// after it. With DIR = 0 or 1 the reversal is wiring. With DIR = 2 it is one
// multiplexer level at each end.
//
//   in_right = 0   out_data = in_data << in_shamt
//   in_right = 1   out_data = in_data >> in_shamt, filled with 0 (in_arith = 0)
//                  or with the sign bit in_data[WIDTH-1] (in_arith = 1)
//
// in_arith has no effect on a left shift. A shift amount of WIDTH or more
// shifts every bit out. out_sticky (STICKY = 1) is the OR of all bits shifted
// out, in either direction; for a right shift it is the sticky bit a rounding
// stage needs.
//
// Latency in enabled clocks:
//   ((STAGES_PER_REG > 0 && SHIFT_W > 1) ? (SHIFT_W - 1) / STAGES_PER_REG : 0) + OUT_REG
//
// Parameters
//   WIDTH           data width in bits, 1 or more, any value
//   SHIFT_W         width of the shift amount, 1 to 30. The default covers
//                   shifts of 0 to WIDTH - 1 (or more when WIDTH is not a
//                   power of two).
//   DIR             0: left only, 1: right only, 2: chosen by in_right
//   STICKY          1: compute out_sticky, 0: out_sticky is 0
//   STAGES_PER_REG  0: no registers between levels; k: one after every k-th level
//   OUT_REG         1: register the outputs, 0: leave them combinational
// -----------------------------------------------------------------------------
module barrel_shifter #(
    parameter WIDTH          = 32,
    parameter SHIFT_W        = (WIDTH > 1) ? $clog2(WIDTH) : 1,
    parameter DIR            = 2,
    parameter STICKY         = 1,
    parameter STAGES_PER_REG = 0,
    parameter OUT_REG        = 1
) (
    input  wire               clk,
    input  wire               rst,
    input  wire               en,
    input  wire               in_valid,
    input  wire [WIDTH-1:0]   in_data,
    input  wire [SHIFT_W-1:0] in_shamt,
    input  wire               in_right,    // used when DIR = 2
    input  wire               in_arith,
    output wire               out_valid,
    output wire [WIDTH-1:0]   out_data,
    output wire               out_sticky
);
    localparam L      = SHIFT_W;
    localparam SPR_NZ = (STAGES_PER_REG > 0) ? STAGES_PER_REG : 1;
    localparam OREG   = (OUT_REG != 0) ? 1 : 0;

    wire _unused_ok = &{1'b0, in_right};

    wire             is_right = (DIR == 2) ? in_right : (DIR == 1);
    wire             fill0    = in_arith & is_right & in_data[WIDTH-1];
    wire [WIDTH-1:0] in_rev;
    wire [WIDTH-1:0] d0       = is_right ? in_data : in_rev;

    wire [WIDTH-1:0] t_data;      // after the last level, still in right-shift order
    wire [WIDTH-1:0] t_rev;
    wire             t_sticky;
    wire             t_right;
    wire             t_valid;

    genvar k, i;
    generate
        for (i = 0; i < WIDTH; i = i + 1) begin : g_rev
            assign in_rev[i] = in_data[WIDTH-1-i];
            assign t_rev[i]  = t_data[WIDTH-1-i];
        end

        // Level k handles bit B = L - k of the shift amount.
        for (k = 1; k <= L; k = k + 1) begin : g_lvl
            localparam B   = L - k;
            localparam AMT = 1 << B;
            localparam REG = (STAGES_PER_REG > 0 && (k % SPR_NZ) == 0 && k < L) ? 1 : 0;

            wire [WIDTH-1:0] p_data;      // from the level before
            wire             p_fill;
            wire             p_right;
            wire [B:0]       p_sh;        // shift amount bits still to apply
            wire             p_valid;
            if (k == 1) begin : g_first
                assign p_data  = d0;
                assign p_fill  = fill0;
                assign p_right = is_right;
                assign p_sh    = in_shamt;
                assign p_valid = in_valid;
            end else begin : g_next
                assign p_data  = g_lvl[k-1].q_data;
                assign p_fill  = g_lvl[k-1].g_sh.q_fill;
                assign p_right = g_lvl[k-1].q_right;
                assign p_sh    = g_lvl[k-1].g_sh.q_sh;
                assign p_valid = g_lvl[k-1].q_valid;
            end

            wire [WIDTH-1:0] shifted;
            if (AMT >= WIDTH) begin : g_all
                assign shifted = {WIDTH{p_fill}};
            end else begin : g_part
                assign shifted = {{AMT{p_fill}}, p_data[WIDTH-1:AMT]};
            end
            wire [WIDTH-1:0] c_data = p_sh[B] ? shifted : p_data;

            wire [WIDTH-1:0] q_data;
            wire             q_right;
            wire             q_valid;
            delay_line #(.WIDTH(WIDTH + 1), .DEPTH(REG)) u_reg (
                .clk(clk), .en(en), .d({p_right, c_data}), .q({q_right, q_data})
            );
            valid_pipe #(.DEPTH(REG)) u_valid (
                .clk(clk), .rst(rst), .en(en), .d(p_valid), .q(q_valid)
            );

            // Sticky bit: OR of the bits this level drops, added to the bits
            // dropped by the levels before.
            if (STICKY != 0) begin : g_st
                wire p_sticky;
                wire lost;
                wire q_sticky;
                if (k == 1) begin : g_first
                    assign p_sticky = 1'b0;
                end else begin : g_next
                    assign p_sticky = g_lvl[k-1].g_st.q_sticky;
                end
                if (AMT >= WIDTH) begin : g_all
                    assign lost = |p_data;
                end else begin : g_part
                    assign lost = |p_data[AMT-1:0];
                end
                delay_line #(.WIDTH(1), .DEPTH(REG)) u_sticky (
                    .clk(clk), .en(en), .d(p_sticky | (p_sh[B] & lost)), .q(q_sticky)
                );
            end

            // The fill bit and the rest of the shift amount go to the next level.
            if (B > 0) begin : g_sh
                wire [B-1:0] q_sh;
                wire         q_fill;
                delay_line #(.WIDTH(B + 1), .DEPTH(REG)) u_sh (
                    .clk(clk), .en(en), .d({p_fill, p_sh[B-1:0]}), .q({q_fill, q_sh})
                );
            end
        end

        if (STICKY != 0) begin : g_sticky
            assign t_sticky = g_lvl[L].g_st.q_sticky;
        end else begin : g_nosticky
            assign t_sticky = 1'b0;
        end
    endgenerate

    assign t_data  = g_lvl[L].q_data;
    assign t_right = g_lvl[L].q_right;
    assign t_valid = g_lvl[L].q_valid;

    delay_line #(.WIDTH(WIDTH + 1), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en),
        .d({t_sticky, t_right ? t_data : t_rev}),
        .q({out_sticky, out_data})
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(t_valid), .q(out_valid)
    );
endmodule

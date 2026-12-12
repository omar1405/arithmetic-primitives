// -----------------------------------------------------------------------------
// min_max_tree: value and index of the minimum or maximum of N inputs.
//
// A binary tree of compare-and-select nodes (a comparator tree). Each node
// keeps the smaller (MAX = 0) or larger (MAX = 1) of its two inputs and adds
// one bit to the index of the winner. When values are equal the lower index
// wins.
//
// Latency in enabled clocks, with L = $clog2(N) levels:
//   ((STAGES_PER_REG > 0 && L > 1) ? (L - 1) / STAGES_PER_REG : 0) + OUT_REG
//
// Parameters
//   N               number of inputs, 1 or more, any value
//   WIDTH           input width in bits, 1 or more
//   SIGNED          1: compare as two's complement, 0: unsigned
//   MAX             1: find the maximum, 0: find the minimum
//   STAGES_PER_REG  0: no registers between levels; k: one after every k-th level
//   OUT_REG         1: register the outputs, 0: leave them combinational
// -----------------------------------------------------------------------------
module min_max_tree #(
    parameter N              = 8,
    parameter WIDTH          = 16,
    parameter SIGNED         = 0,
    parameter MAX            = 0,
    parameter STAGES_PER_REG = 0,
    parameter OUT_REG        = 1
) (
    input  wire                                   clk,
    input  wire                                   rst,
    input  wire                                   en,
    input  wire                                   in_valid,
    input  wire [N*WIDTH-1:0]                     in_data,   // input i is in_data[i*WIDTH +: WIDTH]
    output wire                                   out_valid,
    output wire [WIDTH-1:0]                       out_value,
    output wire [((N > 1) ? $clog2(N) : 1)-1:0]   out_index
);
    localparam L      = $clog2(N);
    localparam IW     = (N > 1) ? $clog2(N) : 1;
    localparam SPR_NZ = (STAGES_PER_REG > 0) ? STAGES_PER_REG : 1;
    localparam OREG   = (OUT_REG != 0) ? 1 : 0;

    wire [IW-1:0] t_index;

    genvar k, j;
    generate
        // Level k has one candidate per 2^k inputs, with a k-bit index.
        for (k = 0; k <= L; k = k + 1) begin : g_lvl
            localparam CNT = (N + (1 << k) - 1) >> k;
            wire [CNT*WIDTH-1:0] q;
            wire                 vq;

            if (k == 0) begin : g_in
                assign q  = in_data;
                assign vq = in_valid;
            end else begin : g_cmp
                localparam PCNT = (N + (1 << (k - 1)) - 1) >> (k - 1);
                localparam REG  = (STAGES_PER_REG > 0 && (k % SPR_NZ) == 0 && k < L) ? 1 : 0;
                wire [CNT*WIDTH-1:0] d;
                wire [CNT*k-1:0]     di;
                wire [CNT*k-1:0]     qi;

                for (j = 0; j < CNT; j = j + 1) begin : g_node
                    wire [WIDTH-1:0] lo = g_lvl[k-1].q[(2*j)*WIDTH +: WIDTH];
                    if (2*j + 1 < PCNT) begin : g_two
                        wire [WIDTH-1:0] hi = g_lvl[k-1].q[(2*j+1)*WIDTH +: WIDTH];
                        // pick_hi = (x < y): hi < lo for a minimum, lo < hi for a maximum.
                        wire [WIDTH-1:0] x  = (MAX != 0) ? lo : hi;
                        wire [WIDTH-1:0] y  = (MAX != 0) ? hi : lo;
                        wire             pick_hi;
                        if (SIGNED != 0) begin : g_s
                            assign pick_hi = $signed(x) < $signed(y);
                        end else begin : g_u
                            assign pick_hi = x < y;
                        end
                        assign d[j*WIDTH +: WIDTH] = pick_hi ? hi : lo;
                        if (k == 1) begin : g_i1
                            assign di[j] = pick_hi;
                        end else begin : g_ix
                            assign di[j*k +: k] = {pick_hi,
                                pick_hi ? g_lvl[k-1].g_cmp.qi[(2*j+1)*(k-1) +: (k-1)]
                                        : g_lvl[k-1].g_cmp.qi[(2*j)*(k-1) +: (k-1)]};
                        end
                    end else begin : g_one
                        assign d[j*WIDTH +: WIDTH] = lo;
                        if (k == 1) begin : g_i1
                            assign di[j] = 1'b0;
                        end else begin : g_ix
                            assign di[j*k +: k] = {1'b0, g_lvl[k-1].g_cmp.qi[(2*j)*(k-1) +: (k-1)]};
                        end
                    end
                end

                delay_line #(.WIDTH(CNT*(WIDTH + k)), .DEPTH(REG)) u_reg (
                    .clk(clk), .en(en), .d({di, d}), .q({qi, q})
                );
                valid_pipe #(.DEPTH(REG)) u_valid (
                    .clk(clk), .rst(rst), .en(en), .d(g_lvl[k-1].vq), .q(vq)
                );
            end
        end

        if (L == 0) begin : g_single
            assign t_index = 1'b0;
        end else begin : g_root
            assign t_index = g_lvl[L].g_cmp.qi;
        end
    endgenerate

    delay_line #(.WIDTH(WIDTH + IW), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en), .d({t_index, g_lvl[L].q}), .q({out_index, out_value})
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(g_lvl[L].vq), .q(out_valid)
    );
endmodule

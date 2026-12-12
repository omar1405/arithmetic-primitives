// -----------------------------------------------------------------------------
// lzc: leading-zero counter.
//
// out_count is the number of 0 bits above the highest set bit of in_data. For
// an all-zero input out_count is WIDTH and out_all_zero is 1. The shared
// enc_tree searches the input in reverse bit order for its first set bit, so
// the index that leaves the tree is already the count and no subtraction is
// needed. With TRAILING = 1 the bit order is not reversed and the block counts
// trailing zeros (see tzc.v).
//
// Latency in enabled clocks: the tree registers plus the output register,
//   ((STAGES_PER_REG > 0 && L > 1) ? (L - 1) / STAGES_PER_REG : 0) + OUT_REG
// with L = $clog2(WIDTH).
//
// Parameters
//   WIDTH           input width in bits, 1 or more, any value
//   TRAILING        0: count leading zeros, 1: count trailing zeros
//   STAGES_PER_REG  0: no registers inside the tree; k: one after every k-th level
//   OUT_REG         1: register the outputs, 0: leave them combinational
// -----------------------------------------------------------------------------
module lzc #(
    parameter WIDTH          = 32,
    parameter TRAILING       = 0,
    parameter STAGES_PER_REG = 0,
    parameter OUT_REG        = 1
) (
    input  wire                         clk,
    input  wire                         rst,
    input  wire                         en,
    input  wire                         in_valid,
    input  wire [WIDTH-1:0]             in_data,
    output wire                         out_valid,
    output wire [$clog2(WIDTH+1)-1:0]   out_count,
    output wire                         out_all_zero
);
    localparam IW   = (WIDTH > 1) ? $clog2(WIDTH) : 1;
    localparam CW   = $clog2(WIDTH + 1);
    localparam OREG = (OUT_REG != 0) ? 1 : 0;

    wire             t_valid;
    wire [IW-1:0]    t_idx;
    wire             t_any;
    wire [CW-1:0]    t_count;

    enc_tree #(
        .WIDTH(WIDTH), .MSB_FIRST(0), .ONEHOT(0), .REVERSE((TRAILING != 0) ? 0 : 1),
        .STAGES_PER_REG(STAGES_PER_REG)
    ) u_tree (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_data),
        .out_valid(t_valid), .out_idx(t_idx), .out_any(t_any)
    );

    // The tree gives index 0 for an all-zero input: replace it with WIDTH.
    generate
        if (CW > IW) begin : g_wide
            assign t_count = t_any ? {1'b0, t_idx} : WIDTH[CW-1:0];
        end else begin : g_same
            assign t_count = t_any ? t_idx : WIDTH[CW-1:0];
        end
    endgenerate

    delay_line #(.WIDTH(CW + 1), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en), .d({~t_any, t_count}), .q({out_all_zero, out_count})
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(t_valid), .q(out_valid)
    );
endmodule

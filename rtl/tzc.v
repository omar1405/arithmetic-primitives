// -----------------------------------------------------------------------------
// tzc: trailing-zero counter.
//
// out_count is the number of 0 bits below the lowest set bit of in_data. For an
// all-zero input out_count is WIDTH and out_all_zero is 1. This is lzc on the
// bit-reversed input: the two blocks are the same tree, connected to the input
// bits in opposite order, so the reversal costs no logic.
//
// Latency in enabled clocks: the same as lzc.
//
// Parameters
//   WIDTH           input width in bits, 1 or more, any value
//   STAGES_PER_REG  0: no registers inside the tree; k: one after every k-th level
//   OUT_REG         1: register the outputs, 0: leave them combinational
// -----------------------------------------------------------------------------
module tzc #(
    parameter WIDTH          = 32,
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
    lzc #(
        .WIDTH(WIDTH), .TRAILING(1), .STAGES_PER_REG(STAGES_PER_REG), .OUT_REG(OUT_REG)
    ) u_lzc (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_data),
        .out_valid(out_valid), .out_count(out_count), .out_all_zero(out_all_zero)
    );
endmodule

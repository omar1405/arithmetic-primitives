// -----------------------------------------------------------------------------
// priority_encoder: index of the first set bit of a request vector.
//
// out_idx is the index of the lowest set bit (MSB_FIRST = 0) or of the highest
// set bit (MSB_FIRST = 1). out_any is 0 and out_idx is 0 when no bit is set.
//
// Latency in enabled clocks: the tree registers plus the output register,
//   ((STAGES_PER_REG > 0 && L > 1) ? (L - 1) / STAGES_PER_REG : 0) + OUT_REG
// with L = $clog2(WIDTH).
//
// Parameters
//   WIDTH           input width in bits, 1 or more, any value
//   MSB_FIRST       1: highest set bit wins, 0: lowest set bit wins
//   STAGES_PER_REG  0: no registers inside the tree; k: one after every k-th level
//   OUT_REG         1: register the outputs, 0: leave them combinational
// -----------------------------------------------------------------------------
module priority_encoder #(
    parameter WIDTH          = 8,
    parameter MSB_FIRST      = 0,
    parameter STAGES_PER_REG = 0,
    parameter OUT_REG        = 1
) (
    input  wire                                           clk,
    input  wire                                           rst,
    input  wire                                           en,
    input  wire                                           in_valid,
    input  wire [WIDTH-1:0]                               in_data,
    output wire                                           out_valid,
    output wire [((WIDTH > 1) ? $clog2(WIDTH) : 1)-1:0]   out_idx,
    output wire                                           out_any
);
    localparam IW   = (WIDTH > 1) ? $clog2(WIDTH) : 1;
    localparam OREG = (OUT_REG != 0) ? 1 : 0;

    wire          t_valid;
    wire [IW-1:0] t_idx;
    wire          t_any;

    enc_tree #(
        .WIDTH(WIDTH), .MSB_FIRST(MSB_FIRST), .ONEHOT(0), .STAGES_PER_REG(STAGES_PER_REG)
    ) u_tree (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_data),
        .out_valid(t_valid), .out_idx(t_idx), .out_any(t_any)
    );

    delay_line #(.WIDTH(IW + 1), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en), .d({t_any, t_idx}), .q({out_any, out_idx})
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(t_valid), .q(out_valid)
    );
endmodule

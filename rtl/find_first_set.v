// -----------------------------------------------------------------------------
// find_first_set: first set bit of a vector, as an index and as a one-hot mask.
//
// The search starts at bit 0 (MSB_FIRST = 0) or at the top bit (MSB_FIRST = 1).
// out_onehot has only the found bit set. When no bit is set, out_any is 0,
// out_idx is 0 and out_onehot is 0. The mask is decoded from the index after the
// tree, so the pipeline carries the index and not the whole vector.
//
// Latency in enabled clocks: the same formula as priority_encoder.
//
// Parameters
//   WIDTH           input width in bits, 1 or more, any value
//   MSB_FIRST       1: highest set bit, 0: lowest set bit
//   STAGES_PER_REG  0: no registers inside the tree; k: one after every k-th level
//   OUT_REG         1: register the outputs, 0: leave them combinational
// -----------------------------------------------------------------------------
module find_first_set #(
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
    output wire [WIDTH-1:0]                               out_onehot,
    output wire                                           out_any
);
    localparam IW   = (WIDTH > 1) ? $clog2(WIDTH) : 1;
    localparam OREG = (OUT_REG != 0) ? 1 : 0;

    wire             t_valid;
    wire [IW-1:0]    t_idx;
    wire             t_any;
    wire [WIDTH-1:0] t_onehot;

    enc_tree #(
        .WIDTH(WIDTH), .MSB_FIRST(MSB_FIRST), .ONEHOT(0), .STAGES_PER_REG(STAGES_PER_REG)
    ) u_tree (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_data),
        .out_valid(t_valid), .out_idx(t_idx), .out_any(t_any)
    );

    genvar i;
    generate
        for (i = 0; i < WIDTH; i = i + 1) begin : g_dec
            assign t_onehot[i] = t_any && (t_idx == i);
        end
    endgenerate

    delay_line #(.WIDTH(WIDTH + IW + 1), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en),
        .d({t_any, t_onehot, t_idx}), .q({out_any, out_onehot, out_idx})
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(t_valid), .q(out_valid)
    );
endmodule

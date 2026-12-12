// -----------------------------------------------------------------------------
// popcount: population count (number of set bits) with a compressor tree.
//
// The input bits are one column of a bit heap. dadda_tree reduces the heap with
// full and half adders to two rows, and one short adder adds the rows.
//
// Latency in enabled clocks, with S the number of reduction stages (the count
// of terms of 2, 3, 4, 6, 9, 13, 19, 28, 42, 63, ... that are below WIDTH):
//   ((STAGES_PER_REG > 0) ? S / STAGES_PER_REG : 0) + OUT_REG
//
// Parameters
//   WIDTH           input width in bits, 1 or more, any value
//   STAGES_PER_REG  0: no registers in the tree; k: one after every k-th stage
//   OUT_REG         1: register the output, 0: leave it combinational
// -----------------------------------------------------------------------------
module popcount #(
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
    output wire [$clog2(WIDTH+1)-1:0]   out_count
);
    localparam CW   = $clog2(WIDTH + 1);
    localparam OREG = (OUT_REG != 0) ? 1 : 0;

    wire          t_valid;
    wire [CW-1:0] row0;
    wire [CW-1:0] row1;

    dadda_tree #(
        .N(WIDTH), .W(1), .OW(CW), .SIGNED(0), .STAGES_PER_REG(STAGES_PER_REG)
    ) u_tree (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_data),
        .out_valid(t_valid), .out_row0(row0), .out_row1(row1)
    );

    delay_line #(.WIDTH(CW), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en), .d(row0 + row1), .q(out_count)
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(t_valid), .q(out_valid)
    );
endmodule

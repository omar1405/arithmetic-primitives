// -----------------------------------------------------------------------------
// csa_tree: multi-operand adder with carry-save compression.
//
// N operands of WIDTH bits are reduced to two rows without carry propagation,
// and one carry-propagate adder adds the two rows.
//
//   COMPRESSOR = 32   dadda_tree: column reduction with 3:2 counters (full
//                     adders) and half adders on Dadda's height schedule
//   COMPRESSOR = 42   comp42_tree: row-wise tree of 4:2 compressors
//
// out_sum has WIDTH + $clog2(N) bits and holds every possible sum.
//
// Latency in enabled clocks, with S the number of reduction stages (see
// dadda_tree.v and comp42_tree.v):
//   ((STAGES_PER_REG > 0) ? S / STAGES_PER_REG : 0) + OUT_REG
//
// Parameters
//   N               number of operands, 1 or more
//   WIDTH           operand width in bits, 1 or more
//   SIGNED          1: operands and sum are two's complement, 0: unsigned
//   COMPRESSOR      32 or 42, see above
//   STAGES_PER_REG  0: no registers in the tree; k: one after every k-th stage
//   OUT_REG         1: register the sum, 0: leave it combinational
// -----------------------------------------------------------------------------
module csa_tree #(
    parameter N              = 4,
    parameter WIDTH          = 16,
    parameter SIGNED         = 0,
    parameter COMPRESSOR     = 32,
    parameter STAGES_PER_REG = 0,
    parameter OUT_REG        = 1
) (
    input  wire                         clk,
    input  wire                         rst,
    input  wire                         en,
    input  wire                         in_valid,
    input  wire [N*WIDTH-1:0]           in_data,   // operand i is in_data[i*WIDTH +: WIDTH]
    output wire                         out_valid,
    output wire [WIDTH+$clog2(N)-1:0]   out_sum
);
    localparam OW   = WIDTH + $clog2(N);
    localparam OREG = (OUT_REG != 0) ? 1 : 0;

    wire          t_valid;
    wire [OW-1:0] row0;
    wire [OW-1:0] row1;

    generate
        if (COMPRESSOR == 42) begin : g_42
            comp42_tree #(
                .N(N), .W(WIDTH), .OW(OW), .SIGNED(SIGNED), .STAGES_PER_REG(STAGES_PER_REG)
            ) u_tree (
                .clk(clk), .rst(rst), .en(en),
                .in_valid(in_valid), .in_data(in_data),
                .out_valid(t_valid), .out_row0(row0), .out_row1(row1)
            );
        end else begin : g_32
            dadda_tree #(
                .N(N), .W(WIDTH), .OW(OW), .SIGNED(SIGNED), .STAGES_PER_REG(STAGES_PER_REG)
            ) u_tree (
                .clk(clk), .rst(rst), .en(en),
                .in_valid(in_valid), .in_data(in_data),
                .out_valid(t_valid), .out_row0(row0), .out_row1(row1)
            );
        end
    endgenerate

    delay_line #(.WIDTH(OW), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en), .d(row0 + row1), .q(out_sum)
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(t_valid), .q(out_valid)
    );
endmodule

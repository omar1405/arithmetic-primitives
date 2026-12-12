// -----------------------------------------------------------------------------
// round_rne: round to nearest, ties to even.
//
// in_data is the part of a number that is kept. in_guard and in_round are the
// two bits directly below it, and in_sticky is the OR of every bit below those.
// The value is rounded up when the discarded part is more than half of the last
// kept bit, or exactly half and in_data is odd:
//
//   increment = in_guard & (in_round | in_sticky | in_data[0])
//   {out_carry, out_data} = in_data + increment
//
// out_carry is 1 when the increment overflows in_data (all ones rounded up):
// out_data is then 0 and a floating-point datapath adds one to the exponent.
// out_inexact is 1 when any discarded bit was set.
//
// Latency in enabled clocks: OUT_REG.
//
// Parameters
//   WIDTH    width of in_data in bits, 1 or more
//   OUT_REG  1: register the outputs, 0: leave them combinational
// -----------------------------------------------------------------------------
module round_rne #(
    parameter WIDTH   = 24,
    parameter OUT_REG = 1
) (
    input  wire             clk,
    input  wire             rst,
    input  wire             en,
    input  wire             in_valid,
    input  wire [WIDTH-1:0] in_data,
    input  wire             in_guard,
    input  wire             in_round,
    input  wire             in_sticky,
    output wire             out_valid,
    output wire [WIDTH-1:0] out_data,
    output wire             out_carry,
    output wire             out_inexact
);
    localparam OREG = (OUT_REG != 0) ? 1 : 0;

    wire           inc     = in_guard & (in_round | in_sticky | in_data[0]);
    wire [WIDTH:0] rounded = {1'b0, in_data} + {{WIDTH{1'b0}}, inc};
    wire           inexact = in_guard | in_round | in_sticky;

    delay_line #(.WIDTH(WIDTH + 2), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en),
        .d({inexact, rounded}), .q({out_inexact, out_carry, out_data})
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(in_valid), .q(out_valid)
    );
endmodule

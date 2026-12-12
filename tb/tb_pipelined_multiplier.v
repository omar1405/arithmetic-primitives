// Testbench for rtl/pipelined_multiplier.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : {in_b, in_a}
//   output word : out_p
`timescale 1ns/1ps
module tb_pipelined_multiplier (
    output wire done
);
    parameter WIDTH_A        = 8;
    parameter WIDTH_B        = 8;
    parameter SIGNED         = 1;
    parameter MULT_LATENCY   = 3;
    parameter USE_DSP        = 1;
    localparam IN_W          = WIDTH_A + WIDTH_B;
    localparam OUT_W         = WIDTH_A + WIDTH_B;
    `include "tb_common.vh"

    pipelined_multiplier #(
        .WIDTH_A(WIDTH_A), .WIDTH_B(WIDTH_B), .SIGNED(SIGNED),
        .LATENCY(MULT_LATENCY), .USE_DSP(USE_DSP)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_a(in_vec[WIDTH_A-1:0]), .in_b(in_vec[WIDTH_A +: WIDTH_B]),
        .out_valid(out_valid), .out_p(out_vec)
    );
endmodule

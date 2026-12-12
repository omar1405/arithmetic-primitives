// Testbench for rtl/round_rne.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : {in_sticky, in_round, in_guard, in_data}
//   output word : {out_inexact, out_carry, out_data}
`timescale 1ns/1ps
module tb_round_rne (
    output wire done
);
    parameter WIDTH          = 8;
    parameter OUT_REG        = 1;
    localparam IN_W          = WIDTH + 3;
    localparam OUT_W         = WIDTH + 2;
    `include "tb_common.vh"

    round_rne #(
        .WIDTH(WIDTH), .OUT_REG(OUT_REG)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_vec[WIDTH-1:0]), .in_guard(in_vec[WIDTH]),
        .in_round(in_vec[WIDTH+1]), .in_sticky(in_vec[WIDTH+2]),
        .out_valid(out_valid), .out_data(out_vec[WIDTH-1:0]),
        .out_carry(out_vec[WIDTH]), .out_inexact(out_vec[WIDTH+1])
    );
endmodule

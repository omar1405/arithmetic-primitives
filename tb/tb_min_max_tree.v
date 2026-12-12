// Testbench for rtl/min_max_tree.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : in_data (input 0 in the low bits)
//   output word : {out_index, out_value}
`timescale 1ns/1ps
module tb_min_max_tree (
    output wire done
);
    parameter N              = 4;
    parameter WIDTH          = 8;
    parameter SIGNED         = 0;
    parameter MAX            = 0;
    parameter STAGES_PER_REG = 0;
    parameter OUT_REG        = 1;
    localparam IW            = (N > 1) ? $clog2(N) : 1;
    localparam IN_W          = N * WIDTH;
    localparam OUT_W         = WIDTH + IW;
    `include "tb_common.vh"

    min_max_tree #(
        .N(N), .WIDTH(WIDTH), .SIGNED(SIGNED), .MAX(MAX),
        .STAGES_PER_REG(STAGES_PER_REG), .OUT_REG(OUT_REG)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_vec),
        .out_valid(out_valid), .out_value(out_vec[WIDTH-1:0]), .out_index(out_vec[WIDTH +: IW])
    );
endmodule

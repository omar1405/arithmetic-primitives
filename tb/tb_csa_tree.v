// Testbench for rtl/csa_tree.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : in_data (operand 0 in the low bits)
//   output word : out_sum
`timescale 1ns/1ps
module tb_csa_tree (
    output wire done
);
    parameter N              = 4;
    parameter WIDTH          = 8;
    parameter SIGNED         = 0;
    parameter COMPRESSOR     = 32;
    parameter STAGES_PER_REG = 0;
    parameter OUT_REG        = 1;
    localparam IN_W          = N * WIDTH;
    localparam OUT_W         = WIDTH + $clog2(N);
    `include "tb_common.vh"

    csa_tree #(
        .N(N), .WIDTH(WIDTH), .SIGNED(SIGNED), .COMPRESSOR(COMPRESSOR),
        .STAGES_PER_REG(STAGES_PER_REG), .OUT_REG(OUT_REG)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_vec),
        .out_valid(out_valid), .out_sum(out_vec)
    );
endmodule

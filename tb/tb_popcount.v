// Testbench for rtl/popcount.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : in_data
//   output word : out_count
`timescale 1ns/1ps
module tb_popcount (
    output wire done
);
    parameter WIDTH          = 8;
    parameter STAGES_PER_REG = 0;
    parameter OUT_REG        = 1;
    localparam CW            = $clog2(WIDTH + 1);
    localparam IN_W          = WIDTH;
    localparam OUT_W         = CW;
    `include "tb_common.vh"

    popcount #(
        .WIDTH(WIDTH), .STAGES_PER_REG(STAGES_PER_REG), .OUT_REG(OUT_REG)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_vec),
        .out_valid(out_valid), .out_count(out_vec)
    );
endmodule

// Testbench for rtl/find_first_set.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : in_data
//   output word : {out_any, out_onehot, out_idx}
`timescale 1ns/1ps
module tb_find_first_set (
    output wire done
);
    parameter WIDTH          = 8;
    parameter MSB_FIRST      = 0;
    parameter STAGES_PER_REG = 0;
    parameter OUT_REG        = 1;
    localparam IW            = (WIDTH > 1) ? $clog2(WIDTH) : 1;
    localparam IN_W          = WIDTH;
    localparam OUT_W         = WIDTH + IW + 1;
    `include "tb_common.vh"

    find_first_set #(
        .WIDTH(WIDTH), .MSB_FIRST(MSB_FIRST), .STAGES_PER_REG(STAGES_PER_REG), .OUT_REG(OUT_REG)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_vec),
        .out_valid(out_valid), .out_idx(out_vec[IW-1:0]),
        .out_onehot(out_vec[IW +: WIDTH]), .out_any(out_vec[IW+WIDTH])
    );
endmodule

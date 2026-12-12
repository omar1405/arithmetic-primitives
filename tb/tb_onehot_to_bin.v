// Testbench for rtl/onehot_to_bin.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : in_data
//   output word : {out_any, out_bin}
`timescale 1ns/1ps
module tb_onehot_to_bin (
    output wire done
);
    parameter WIDTH          = 8;
    parameter STAGES_PER_REG = 0;
    parameter OUT_REG        = 1;
    localparam IW            = (WIDTH > 1) ? $clog2(WIDTH) : 1;
    localparam IN_W          = WIDTH;
    localparam OUT_W         = IW + 1;
    `include "tb_common.vh"

    onehot_to_bin #(
        .WIDTH(WIDTH), .STAGES_PER_REG(STAGES_PER_REG), .OUT_REG(OUT_REG)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_vec),
        .out_valid(out_valid), .out_bin(out_vec[IW-1:0]), .out_any(out_vec[IW])
    );
endmodule

// Testbench for rtl/barrel_shifter.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : {in_arith, in_right, in_shamt, in_data}
//   output word : {out_sticky, out_data}
`timescale 1ns/1ps
module tb_barrel_shifter (
    output wire done
);
    parameter WIDTH          = 8;
    parameter SHIFT_W        = 3;
    parameter DIR            = 2;
    parameter STICKY         = 1;
    parameter STAGES_PER_REG = 0;
    parameter OUT_REG        = 1;
    localparam IN_W          = WIDTH + SHIFT_W + 2;
    localparam OUT_W         = WIDTH + 1;
    `include "tb_common.vh"

    barrel_shifter #(
        .WIDTH(WIDTH), .SHIFT_W(SHIFT_W), .DIR(DIR), .STICKY(STICKY),
        .STAGES_PER_REG(STAGES_PER_REG), .OUT_REG(OUT_REG)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_data(in_vec[WIDTH-1:0]),
        .in_shamt(in_vec[WIDTH +: SHIFT_W]),
        .in_right(in_vec[WIDTH+SHIFT_W]), .in_arith(in_vec[WIDTH+SHIFT_W+1]),
        .out_valid(out_valid), .out_data(out_vec[WIDTH-1:0]), .out_sticky(out_vec[WIDTH])
    );
endmodule

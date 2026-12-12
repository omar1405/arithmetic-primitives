// Testbench for rtl/pipelined_adder.v. Vectors and expected outputs come from
// scripts/run_tests.py; tb_harness drives and checks them.
//   input word  : {in_cin, in_b, in_a}
//   output word : {out_cout, out_sum}
`timescale 1ns/1ps
module tb_pipelined_adder (
    output wire done
);
    parameter WIDTH          = 8;
    parameter STAGES         = 2;
    localparam IN_W          = 2 * WIDTH + 1;
    localparam OUT_W         = WIDTH + 1;
    `include "tb_common.vh"

    pipelined_adder #(
        .WIDTH(WIDTH), .STAGES(STAGES)
    ) dut (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_a(in_vec[WIDTH-1:0]), .in_b(in_vec[WIDTH +: WIDTH]),
        .in_cin(in_vec[2*WIDTH]),
        .out_valid(out_valid), .out_sum(out_vec[WIDTH-1:0]), .out_cout(out_vec[WIDTH])
    );
endmodule

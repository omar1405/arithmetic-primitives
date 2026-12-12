// -----------------------------------------------------------------------------
// pipelined_adder: wide adder cut into STAGES carry-chain segments.
//
// Segment k covers bits [k*WIDTH/STAGES, (k+1)*WIDTH/STAGES). It is added in
// pipeline stage k, and its carry out is registered and feeds segment k + 1 in
// the next clock. The operand bits of the upper segments wait in delay lines
// until their carry arrives, and the sum bits of the lower segments wait until
// the top segment is done. The longest carry chain is one segment.
//
//   {out_cout, out_sum} = in_a + in_b + in_cin
//
// Latency in enabled clocks: STAGES. STAGES = 1 is a plain registered adder.
//
// Parameters
//   WIDTH   operand width in bits, 1 or more
//   STAGES  number of segments and of pipeline stages, 1 to WIDTH
// -----------------------------------------------------------------------------
module pipelined_adder #(
    parameter WIDTH  = 64,
    parameter STAGES = 2
) (
    input  wire             clk,
    input  wire             rst,
    input  wire             en,
    input  wire             in_valid,
    input  wire [WIDTH-1:0] in_a,
    input  wire [WIDTH-1:0] in_b,
    input  wire             in_cin,
    output wire             out_valid,
    output wire [WIDTH-1:0] out_sum,
    output wire             out_cout
);
    wire [STAGES:0] carry;        // carry[k] enters segment k
    assign carry[0] = in_cin;

    genvar k;
    generate
        for (k = 0; k < STAGES; k = k + 1) begin : g_seg
            localparam LO = (k * WIDTH) / STAGES;
            localparam HI = ((k + 1) * WIDTH) / STAGES;
            localparam SW = HI - LO;

            wire [SW-1:0] a_k;
            wire [SW-1:0] b_k;
            wire [SW:0]   s_k;
            wire [SW-1:0] s_r;

            // Wait k clocks for the carry of the segments below.
            delay_line #(.WIDTH(2*SW), .DEPTH(k)) u_skew (
                .clk(clk), .en(en),
                .d({in_b[HI-1:LO], in_a[HI-1:LO]}), .q({b_k, a_k})
            );

            assign s_k = {1'b0, a_k} + {1'b0, b_k} + {{SW{1'b0}}, carry[k]};

            delay_line #(.WIDTH(SW + 1), .DEPTH(1)) u_sum (
                .clk(clk), .en(en), .d(s_k), .q({carry[k+1], s_r})
            );

            // Wait for the segments above.
            delay_line #(.WIDTH(SW), .DEPTH(STAGES - 1 - k)) u_deskew (
                .clk(clk), .en(en), .d(s_r), .q(out_sum[HI-1:LO])
            );
        end
    endgenerate

    assign out_cout = carry[STAGES];

    valid_pipe #(.DEPTH(STAGES)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(in_valid), .q(out_valid)
    );
endmodule

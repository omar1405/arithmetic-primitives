// -----------------------------------------------------------------------------
// adder_tree: multi-operand adder as a binary tree of two-input adders.
//
// Level k adds pairs of the results of level k - 1, and each level is one bit
// wider than the one before. An odd result passes to the next level. On FPGAs
// every adder maps to a fast carry chain, which is why this plain tree is the
// usual alternative to csa_tree.
//
// out_sum has WIDTH + $clog2(N) bits and holds every possible sum.
//
// Latency in enabled clocks, with L = $clog2(N) levels:
//   ((STAGES_PER_REG > 0 && L > 1) ? (L - 1) / STAGES_PER_REG : 0) + OUT_REG
//
// Parameters
//   N               number of operands, 1 or more, any value
//   WIDTH           operand width in bits, 1 or more
//   SIGNED          1: operands and sum are two's complement, 0: unsigned
//   STAGES_PER_REG  0: no registers between levels; k: one after every k-th level
//   OUT_REG         1: register the sum, 0: leave it combinational
// -----------------------------------------------------------------------------
module adder_tree #(
    parameter N              = 4,
    parameter WIDTH          = 16,
    parameter SIGNED         = 0,
    parameter STAGES_PER_REG = 0,
    parameter OUT_REG        = 1
) (
    input  wire                         clk,
    input  wire                         rst,
    input  wire                         en,
    input  wire                         in_valid,
    input  wire [N*WIDTH-1:0]           in_data,   // operand i is in_data[i*WIDTH +: WIDTH]
    output wire                         out_valid,
    output wire [WIDTH+$clog2(N)-1:0]   out_sum
);
    localparam L      = $clog2(N);
    localparam OW     = WIDTH + L;
    localparam SPR_NZ = (STAGES_PER_REG > 0) ? STAGES_PER_REG : 1;
    localparam OREG   = (OUT_REG != 0) ? 1 : 0;

    genvar k, j;
    generate
        for (k = 0; k <= L; k = k + 1) begin : g_lvl
            localparam CNT = (N + (1 << k) - 1) >> k;     // results at this level
            localparam NW  = WIDTH + k;                   // their width
            wire [CNT*NW-1:0] q;
            wire              vq;

            if (k == 0) begin : g_in
                assign q  = in_data;
                assign vq = in_valid;
            end else begin : g_add
                localparam PCNT = (N + (1 << (k - 1)) - 1) >> (k - 1);
                localparam PW   = NW - 1;
                localparam REG  = (STAGES_PER_REG > 0 && (k % SPR_NZ) == 0 && k < L) ? 1 : 0;
                wire [CNT*NW-1:0] d;

                for (j = 0; j < CNT; j = j + 1) begin : g_node
                    wire [PW-1:0] lo   = g_lvl[k-1].q[(2*j)*PW +: PW];
                    wire          lo_x = (SIGNED != 0) ? lo[PW-1] : 1'b0;
                    if (2*j + 1 < PCNT) begin : g_two
                        wire [PW-1:0] hi   = g_lvl[k-1].q[(2*j+1)*PW +: PW];
                        wire          hi_x = (SIGNED != 0) ? hi[PW-1] : 1'b0;
                        assign d[j*NW +: NW] = {lo_x, lo} + {hi_x, hi};
                    end else begin : g_one
                        assign d[j*NW +: NW] = {lo_x, lo};
                    end
                end

                delay_line #(.WIDTH(CNT*NW), .DEPTH(REG)) u_reg (
                    .clk(clk), .en(en), .d(d), .q(q)
                );
                valid_pipe #(.DEPTH(REG)) u_valid (
                    .clk(clk), .rst(rst), .en(en), .d(g_lvl[k-1].vq), .q(vq)
                );
            end
        end
    endgenerate

    delay_line #(.WIDTH(OW), .DEPTH(OREG)) u_out (
        .clk(clk), .en(en), .d(g_lvl[L].q), .q(out_sum)
    );
    valid_pipe #(.DEPTH(OREG)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(g_lvl[L].vq), .q(out_valid)
    );
endmodule

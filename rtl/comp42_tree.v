// -----------------------------------------------------------------------------
// comp42_tree: row-wise tree of 4:2 compressors, N operands down to two rows.
//
// Every operand is extended to OW bits and treated as one row. A level groups
// the rows in fours; each group goes through a row of 4:2 compressors (two
// chained full adders per bit, with a carry that moves one bit to the left
// inside the row and never ripples further) and leaves two rows. Three
// left-over rows take a row of 3:2 full adders; one or two pass through.
// Add out_row0 and out_row1 to get the sum modulo 2^OW.
//
// A register can follow every STAGES_PER_REG-th level. The valid bit takes the
// same path.
//
// Parameters
//   N               number of operands, 1 or more
//   W               operand width in bits, 1 or more
//   OW              width of the rows, W or more. Use W + $clog2(N) to hold
//                   any sum.
//   SIGNED          1: operands are two's complement, 0: unsigned
//   STAGES_PER_REG  0: no registers; k: a register after every k-th level
// -----------------------------------------------------------------------------
module comp42_tree #(
    parameter N              = 4,
    parameter W              = 8,
    parameter OW             = 10,
    parameter SIGNED         = 0,
    parameter STAGES_PER_REG = 0
) (
    input  wire           clk,
    input  wire           rst,
    input  wire           en,
    input  wire           in_valid,
    input  wire [N*W-1:0] in_data,     // operand i is in_data[i*W +: W]
    output wire           out_valid,
    output wire [OW-1:0]  out_row0,
    output wire [OW-1:0]  out_row1
);
    localparam SPR_NZ = (STAGES_PER_REG > 0) ? STAGES_PER_REG : 1;

    // Rows left after `level` levels.
    function integer rows_at;
        input integer level;
        integer i, n;
        begin
            n = N;
            for (i = 0; i < level; i = i + 1)
                n = 2 * (n / 4) + (((n % 4) == 3) ? 2 : (n % 4));
            rows_at = n;
        end
    endfunction

    // Levels needed to reach two rows.
    function integer num_levels;
        input integer dummy;
        integer n;
        begin
            num_levels = dummy;
            for (n = N; n > 2; n = 2 * (n / 4) + (((n % 4) == 3) ? 2 : (n % 4)))
                num_levels = num_levels + 1;
        end
    endfunction

    localparam S = num_levels(0);

    wire _unused_ok = &{1'b0, clk, rst, en};

    genvar k, j, b;
    generate
        for (k = 0; k <= S; k = k + 1) begin : g_lvl
            localparam R = rows_at(k);
            wire [R*OW-1:0] q;
            wire            vq;

            if (k == 0) begin : g_init
                for (j = 0; j < N; j = j + 1) begin : g_row
                    for (b = 0; b < OW; b = b + 1) begin : g_bit
                        if (b < W) begin : g_op
                            assign q[j*OW + b] = in_data[j*W + b];
                        end else if (SIGNED != 0) begin : g_sx
                            assign q[j*OW + b] = in_data[j*W + W - 1];
                        end else begin : g_zx
                            assign q[j*OW + b] = 1'b0;
                        end
                    end
                end
                assign vq = in_valid;
            end else begin : g_red
                localparam PR  = rows_at(k - 1);
                localparam Q4  = PR / 4;
                localparam REM = PR % 4;
                localparam REG = (STAGES_PER_REG > 0 && (k % SPR_NZ) == 0) ? 1 : 0;
                wire [R*OW-1:0] d;

                for (j = 0; j < Q4; j = j + 1) begin : g_c42
                    wire [OW-1:0] a  = g_lvl[k-1].q[(4*j  )*OW +: OW];
                    wire [OW-1:0] b0 = g_lvl[k-1].q[(4*j+1)*OW +: OW];
                    wire [OW-1:0] c  = g_lvl[k-1].q[(4*j+2)*OW +: OW];
                    wire [OW-1:0] e  = g_lvl[k-1].q[(4*j+3)*OW +: OW];
                    wire [OW-1:0] x1 = a ^ b0 ^ c;
                    wire [OW-1:0] co = (a & b0) | (a & c) | (b0 & c);
                    wire [OW-1:0] ci = co << 1;            // from the bit to the right
                    wire [OW-1:0] cy = (x1 & e) | (x1 & ci) | (e & ci);
                    assign d[(2*j  )*OW +: OW] = x1 ^ e ^ ci;
                    assign d[(2*j+1)*OW +: OW] = cy << 1;
                end

                if (REM == 3) begin : g_c32
                    wire [OW-1:0] a  = g_lvl[k-1].q[(4*Q4  )*OW +: OW];
                    wire [OW-1:0] b0 = g_lvl[k-1].q[(4*Q4+1)*OW +: OW];
                    wire [OW-1:0] c  = g_lvl[k-1].q[(4*Q4+2)*OW +: OW];
                    wire [OW-1:0] cy = (a & b0) | (a & c) | (b0 & c);
                    assign d[(2*Q4  )*OW +: OW] = a ^ b0 ^ c;
                    assign d[(2*Q4+1)*OW +: OW] = cy << 1;
                end else if (REM != 0) begin : g_pass
                    assign d[(2*Q4)*OW +: REM*OW] = g_lvl[k-1].q[(4*Q4)*OW +: REM*OW];
                end

                delay_line #(.WIDTH(R*OW), .DEPTH(REG)) u_reg (
                    .clk(clk), .en(en), .d(d), .q(q)
                );
                valid_pipe #(.DEPTH(REG)) u_valid (
                    .clk(clk), .rst(rst), .en(en), .d(g_lvl[k-1].vq), .q(vq)
                );
            end
        end

        if (rows_at(S) >= 2) begin : g_two
            assign out_row0 = g_lvl[S].q[0 +: OW];
            assign out_row1 = g_lvl[S].q[OW +: OW];
        end else begin : g_one
            assign out_row0 = g_lvl[S].q;
            assign out_row1 = {OW{1'b0}};
        end
    endgenerate

    assign out_valid = g_lvl[S].vq;
endmodule

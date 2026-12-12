// -----------------------------------------------------------------------------
// enc_tree: the binary tree shared by the bit-scan blocks.
//
// Each node joins the two halves of its bit range. It reports whether any bit
// in the range is set and the index, inside the range, of the bit it selects:
//
//   ONEHOT = 0, MSB_FIRST = 0   lowest set bit  (priority to the low half)
//   ONEHOT = 0, MSB_FIRST = 1   highest set bit (priority to the high half)
//   ONEHOT = 1                  OR of the indices of all set bits, which is
//                               the index of the set bit when the input is
//                               one-hot. No priority logic.
//
// With REVERSE = 1 the leaves are connected to the input in reverse bit order,
// so index i means bit WIDTH - 1 - i. That turns "lowest set bit" into a
// leading-zero count with no extra logic.
//
// out_idx is 0 when no bit is set. The tree has $clog2(WIDTH) levels. A
// register follows every STAGES_PER_REG-th level, except the last level: the
// wrapper puts its output register there. The valid bit takes the same path.
//
// Parameters
//   WIDTH           input width in bits, 1 or more, any value
//   MSB_FIRST       1: search from the top index, 0: from index 0
//   ONEHOT          1: plain one-hot to binary encoder
//   REVERSE         1: index i is input bit WIDTH - 1 - i
//   STAGES_PER_REG  0: no registers; k: a register after every k-th level
// -----------------------------------------------------------------------------
module enc_tree #(
    parameter WIDTH          = 8,
    parameter MSB_FIRST      = 0,
    parameter ONEHOT         = 0,
    parameter REVERSE        = 0,
    parameter STAGES_PER_REG = 0
) (
    input  wire                                           clk,
    input  wire                                           rst,
    input  wire                                           en,
    input  wire                                           in_valid,
    input  wire [WIDTH-1:0]                               in_data,
    output wire                                           out_valid,
    output wire [((WIDTH > 1) ? $clog2(WIDTH) : 1)-1:0]   out_idx,
    output wire                                           out_any
);
    localparam L      = $clog2(WIDTH);                    // tree levels
    localparam SPR_NZ = (STAGES_PER_REG > 0) ? STAGES_PER_REG : 1;

    wire _unused_ok = &{1'b0, clk, rst, en};

    genvar k, j;
    generate
        // Level k has one node per 2^k leaves. A node at level k carries a
        // k-bit index. g_node holds the logic of a node, g_q its value after
        // the optional register of the level.
        for (k = 1; k <= L; k = k + 1) begin : g_lvl
            localparam CNT  = (WIDTH + (1 << k) - 1) >> k;            // nodes here
            localparam PCNT = (WIDTH + (1 << (k - 1)) - 1) >> (k - 1); // nodes below
            localparam REG  = (STAGES_PER_REG > 0 && (k % SPR_NZ) == 0 && k < L) ? 1 : 0;
            wire vd;
            wire vq;

            for (j = 0; j < CNT; j = j + 1) begin : g_node
                wire         any_d;
                wire [k-1:0] idx_d;
                if (k == 1) begin : g_leaf
                    // The children are input bits and have no index.
                    localparam LO = (REVERSE != 0) ? WIDTH - 1 - 2*j : 2*j;
                    if (2*j + 1 < PCNT) begin : g_two
                        localparam HI = (REVERSE != 0) ? WIDTH - 2 - 2*j : 2*j + 1;
                        assign any_d = in_data[LO] | in_data[HI];
                        if (ONEHOT != 0 || MSB_FIRST != 0) begin : g_hi
                            assign idx_d = in_data[HI];
                        end else begin : g_lo
                            assign idx_d = ~in_data[LO] & in_data[HI];
                        end
                    end else begin : g_one
                        assign any_d = in_data[LO];
                        assign idx_d = 1'b0;
                    end
                end else begin : g_inner
                    if (2*j + 1 < PCNT) begin : g_two
                        assign any_d = g_lvl[k-1].g_q[2*j].any_q | g_lvl[k-1].g_q[2*j+1].any_q;
                        if (ONEHOT != 0) begin : g_or
                            assign idx_d = {g_lvl[k-1].g_q[2*j+1].any_q,
                                            g_lvl[k-1].g_q[2*j].idx_q | g_lvl[k-1].g_q[2*j+1].idx_q};
                        end else if (MSB_FIRST != 0) begin : g_msb
                            assign idx_d = {g_lvl[k-1].g_q[2*j+1].any_q,
                                            g_lvl[k-1].g_q[2*j+1].any_q ? g_lvl[k-1].g_q[2*j+1].idx_q
                                                                        : g_lvl[k-1].g_q[2*j].idx_q};
                        end else begin : g_lsb
                            assign idx_d = {~g_lvl[k-1].g_q[2*j].any_q & g_lvl[k-1].g_q[2*j+1].any_q,
                                            g_lvl[k-1].g_q[2*j].any_q ? g_lvl[k-1].g_q[2*j].idx_q
                                                                      : g_lvl[k-1].g_q[2*j+1].idx_q};
                        end
                    end else begin : g_one
                        assign any_d = g_lvl[k-1].g_q[2*j].any_q;
                        assign idx_d = {1'b0, g_lvl[k-1].g_q[2*j].idx_q};
                    end
                end
            end

            if (k == 1) begin : g_v1
                assign vd = in_valid;
            end else begin : g_vn
                assign vd = g_lvl[k-1].vq;
            end
            valid_pipe #(.DEPTH(REG)) u_valid (
                .clk(clk), .rst(rst), .en(en), .d(vd), .q(vq)
            );

            // One register for the whole level.
            if (REG != 0) begin : g_reg
                wire [CNT*(k+1)-1:0] dv;
                wire [CNT*(k+1)-1:0] qv;
                for (j = 0; j < CNT; j = j + 1) begin : g_pack
                    assign dv[j*(k+1) +: (k+1)] = {g_lvl[k].g_node[j].any_d, g_lvl[k].g_node[j].idx_d};
                end
                delay_line #(.WIDTH(CNT*(k+1)), .DEPTH(1)) u_reg (
                    .clk(clk), .en(en), .d(dv), .q(qv)
                );
            end

            for (j = 0; j < CNT; j = j + 1) begin : g_q
                wire         any_q;
                wire [k-1:0] idx_q;
                if (REG != 0) begin : g_r
                    assign {any_q, idx_q} = g_lvl[k].g_reg.qv[j*(k+1) +: (k+1)];
                end else begin : g_w
                    assign any_q = g_lvl[k].g_node[j].any_d;
                    assign idx_q = g_lvl[k].g_node[j].idx_d;
                end
            end
        end

        if (L == 0) begin : g_single
            assign out_valid = in_valid;
            assign out_idx   = 1'b0;
            assign out_any   = in_data[0];
        end else begin : g_root
            assign out_valid = g_lvl[L].vq;
            assign out_idx   = g_lvl[L].g_q[0].idx_q;
            assign out_any   = g_lvl[L].g_q[0].any_q;
        end
    endgenerate
endmodule

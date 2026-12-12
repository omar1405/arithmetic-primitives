// -----------------------------------------------------------------------------
// pipelined_multiplier: signed or unsigned multiplier with LATENCY registers.
//
// The registers are placed where synthesis tools can move them into a DSP
// block: one on each operand when LATENCY is 2 or more, and the rest in a row
// after the product. The tools retime that row into the multiplier (the M and P
// registers of a DSP block, and the stages between DSP blocks when the
// operands are wider than one block). No register has a reset.
//
// USE_DSP sets the synthesis attributes `use_dsp` (Vivado) and `multstyle`
// (Quartus) on the product: 1 asks for DSP blocks, 0 for a multiplier built
// from LUTs and carry chains. Tools that do not know the attributes ignore
// them.
//
// Latency in enabled clocks: LATENCY.
//
// Parameters
//   WIDTH_A   width of in_a in bits, 1 or more
//   WIDTH_B   width of in_b in bits, 1 or more
//   SIGNED    1: both operands and the product are two's complement, 0: unsigned
//   LATENCY   number of register stages, 0 or more. 0 is combinational.
//   USE_DSP   1: ask for DSP blocks, 0: ask for LUT logic
// -----------------------------------------------------------------------------
module pipelined_multiplier #(
    parameter WIDTH_A = 18,
    parameter WIDTH_B = 18,
    parameter SIGNED  = 1,
    parameter LATENCY = 3,
    parameter USE_DSP = 1
) (
    input  wire                       clk,
    input  wire                       rst,
    input  wire                       en,
    input  wire                       in_valid,
    input  wire [WIDTH_A-1:0]         in_a,
    input  wire [WIDTH_B-1:0]         in_b,
    output wire                       out_valid,
    output wire [WIDTH_A+WIDTH_B-1:0] out_p
);
    localparam PW     = WIDTH_A + WIDTH_B;
    localparam IN_REG = (LATENCY >= 2) ? 1 : 0;       // operand registers
    localparam POST   = LATENCY - IN_REG;             // registers after the product

    wire _unused_ok = &{1'b0, clk, en};

    wire [WIDTH_A-1:0] a_q;
    wire [WIDTH_B-1:0] b_q;

    generate
        if (IN_REG != 0) begin : g_inreg
            reg [WIDTH_A-1:0] a_r;
            reg [WIDTH_B-1:0] b_r;
            always @(posedge clk) begin
                if (en) begin
                    a_r <= in_a;
                    b_r <= in_b;
                end
            end
            assign a_q = a_r;
            assign b_q = b_r;
        end else begin : g_noinreg
            assign a_q = in_a;
            assign b_q = in_b;
        end

        // The two branches differ only in the attribute values.
        if (USE_DSP != 0) begin : g_dsp
            (* use_dsp = "yes", multstyle = "dsp" *)
            wire [PW-1:0] prod;
            if (SIGNED != 0) begin : g_s
                assign prod = $signed(a_q) * $signed(b_q);
            end else begin : g_u
                assign prod = a_q * b_q;
            end
            if (POST == 0) begin : g_comb
                assign out_p = prod;
            end else begin : g_pipe
                (* use_dsp = "yes", multstyle = "dsp" *)
                reg [PW-1:0] p_r [0:POST-1];
                integer i;
                always @(posedge clk) begin
                    if (en) begin
                        p_r[0] <= prod;
                        for (i = 1; i < POST; i = i + 1)
                            p_r[i] <= p_r[i-1];
                    end
                end
                assign out_p = p_r[POST-1];
            end
        end else begin : g_lut
            (* use_dsp = "no", multstyle = "logic" *)
            wire [PW-1:0] prod;
            if (SIGNED != 0) begin : g_s
                assign prod = $signed(a_q) * $signed(b_q);
            end else begin : g_u
                assign prod = a_q * b_q;
            end
            if (POST == 0) begin : g_comb
                assign out_p = prod;
            end else begin : g_pipe
                (* use_dsp = "no", multstyle = "logic" *)
                reg [PW-1:0] p_r [0:POST-1];
                integer i;
                always @(posedge clk) begin
                    if (en) begin
                        p_r[0] <= prod;
                        for (i = 1; i < POST; i = i + 1)
                            p_r[i] <= p_r[i-1];
                    end
                end
                assign out_p = p_r[POST-1];
            end
        end
    endgenerate

    valid_pipe #(.DEPTH(LATENCY)) u_valid (
        .clk(clk), .rst(rst), .en(en), .d(in_valid), .q(out_valid)
    );
endmodule

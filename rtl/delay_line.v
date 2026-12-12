// -----------------------------------------------------------------------------
// delay_line: data shift register with clock enable and no reset.
//
// The pipeline register used by every block in this repository. DEPTH = 0 makes
// it a wire, so the blocks can turn each register on or off with a parameter.
//
// Parameters
//   WIDTH   data width in bits, 1 or more
//   DEPTH   number of register stages, 0 or more
// -----------------------------------------------------------------------------
module delay_line #(
    parameter WIDTH = 1,
    parameter DEPTH = 1
) (
    input  wire             clk,
    input  wire             en,
    input  wire [WIDTH-1:0] d,
    output wire [WIDTH-1:0] q
);
    generate
        if (DEPTH == 0) begin : g_wire
            wire _unused_ok = &{1'b0, clk, en};
            assign q = d;
        end else if (DEPTH == 1) begin : g_one
            reg [WIDTH-1:0] r;
            always @(posedge clk) begin
                if (en)
                    r <= d;
            end
            assign q = r;
        end else begin : g_many
            reg [WIDTH*DEPTH-1:0] sr;      // stage 0 in the low bits
            always @(posedge clk) begin
                if (en)
                    sr <= {sr[WIDTH*(DEPTH-1)-1:0], d};
            end
            assign q = sr[WIDTH*DEPTH-1 -: WIDTH];
        end
    endgenerate
endmodule

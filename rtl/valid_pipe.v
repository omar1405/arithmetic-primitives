// -----------------------------------------------------------------------------
// valid_pipe: the valid bit that travels next to the data of a pipeline.
//
// A 1-bit shift register with synchronous reset and clock enable. DEPTH = 0
// makes it a wire.
//
// Parameters
//   DEPTH   number of register stages, 0 or more
// -----------------------------------------------------------------------------
module valid_pipe #(
    parameter DEPTH = 1
) (
    input  wire clk,
    input  wire rst,
    input  wire en,
    input  wire d,
    output wire q
);
    generate
        if (DEPTH == 0) begin : g_wire
            wire _unused_ok = &{1'b0, clk, rst, en};
            assign q = d;
        end else begin : g_reg
            reg [DEPTH-1:0] sr;
            integer i;
            always @(posedge clk) begin
                if (rst) begin
                    sr <= {DEPTH{1'b0}};
                end else if (en) begin
                    sr[0] <= d;
                    for (i = 1; i < DEPTH; i = i + 1)
                        sr[i] <= sr[i-1];
                end
            end
            assign q = sr[DEPTH-1];
        end
    endgenerate
endmodule

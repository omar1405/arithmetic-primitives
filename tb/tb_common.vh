// Parameters and harness shared by every testbench. The including module must
// define the localparams IN_W and OUT_W and connect its design to clk, rst, en,
// in_valid, in_vec, out_valid and out_vec.
    parameter LATENCY    = 1;
    parameter NVEC       = 16;
    parameter SEED       = 1;
    parameter GAP_PCT    = 25;
    parameter STALL_PCT  = 15;
    parameter STANDALONE = 1;
    parameter TRACE      = 0;
    parameter TAG        = "tb";
    parameter IN_FILE    = "in.hex";
    parameter EXP_FILE   = "exp.hex";
    parameter TRACE_FILE = "trace.txt";

    wire             clk, rst, en, in_valid, out_valid;
    wire [IN_W-1:0]  in_vec;
    wire [OUT_W-1:0] out_vec;

    tb_harness #(
        .IN_W(IN_W), .OUT_W(OUT_W), .LATENCY(LATENCY), .NVEC(NVEC), .SEED(SEED),
        .GAP_PCT(GAP_PCT), .STALL_PCT(STALL_PCT), .STANDALONE(STANDALONE),
        .TRACE(TRACE), .TAG(TAG),
        .IN_FILE(IN_FILE), .EXP_FILE(EXP_FILE), .TRACE_FILE(TRACE_FILE)
    ) u_harness (
        .clk(clk), .rst(rst), .en(en),
        .in_valid(in_valid), .in_vec(in_vec),
        .out_valid(out_valid), .out_vec(out_vec),
        .done(done)
    );

// -----------------------------------------------------------------------------
// tb_harness: clock, reset, stimulus and checker shared by every testbench.
//
// Reads NVEC input vectors and the NVEC expected outputs from two hex files
// (one word per line, written by scripts/run_tests.py from the Python model).
// It drives the vectors with random gaps (in_valid low for GAP_PCT % of the
// cycles) and random stalls (en low for STALL_PCT % of the cycles), and checks:
//
//   - every output word against the expected word, in order
//   - the latency: output k must appear exactly LATENCY enabled clocks after
//     input k was accepted
//   - no output without an input, and none after the last one
//   - out_valid and the output word hold while en is low
//
// It prints one line "RESULT PASS ..." or "RESULT FAIL ..." and raises `done`.
// With TRACE = 1 it also writes one line per clock to TRACE_FILE.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_harness #(
    parameter IN_W       = 8,
    parameter OUT_W      = 8,
    parameter LATENCY    = 1,
    parameter NVEC       = 16,
    parameter SEED       = 1,
    parameter GAP_PCT    = 25,
    parameter STALL_PCT  = 15,
    parameter STANDALONE = 1,          // 1: call $finish when done
    parameter TRACE      = 0,
    parameter TAG        = "tb",
    parameter IN_FILE    = "in.hex",
    parameter EXP_FILE   = "exp.hex",
    parameter TRACE_FILE = "trace.txt"
) (
    output reg              clk,
    output reg              rst,
    output reg              en,
    output reg              in_valid,
    output reg  [IN_W-1:0]  in_vec,
    input  wire             out_valid,
    input  wire [OUT_W-1:0] out_vec,
    output reg              done
);
    localparam [7:0] GAP_T   = (GAP_PCT * 256) / 100;      // thresholds on a random byte
    localparam [7:0] STALL_T = (STALL_PCT * 256) / 100;
    localparam       REP     = (IN_W + 31) / 32;

    reg [IN_W-1:0]  vin  [0:NVEC-1];
    reg [OUT_W-1:0] vexp [0:NVEC-1];
    integer         stamp [0:NVEC-1];     // enabled-clock count when input k was accepted

    integer wr, rd, ecnt, errors, tail, fd;
    reg [31:0]      x;                    // xorshift random state
    reg             run;
    reg             accepted;
    reg             held;                 // a valid output was seen while en was low
    reg [OUT_W-1:0] held_out;
    reg [32*REP-1:0] junk;

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    initial begin
        $readmemh(IN_FILE, vin);
        $readmemh(EXP_FILE, vexp);
        x = SEED;
        if (x == 32'd0) x = 32'd1;
        wr = 0; rd = 0; ecnt = 0; errors = 0; tail = 0;
        accepted = 1'b0; held = 1'b0; held_out = {OUT_W{1'b0}};
        done = 1'b0; run = 1'b0;
        rst = 1'b1; en = 1'b1; in_valid = 1'b0; in_vec = {IN_W{1'b0}};
        fd = 0;
        if (TRACE != 0) fd = $fopen(TRACE_FILE, "w");
        repeat (3) @(negedge clk);
        rst = 1'b0;
        run = 1'b1;
        // Watchdog: far longer than any run with these gap and stall rates.
        #((40 * NVEC + 4000) * 10);
        if (!done) begin
            errors = errors + 1;
            $display("  %0s: timeout at vector %0d", TAG, rd);
            finish_run;
        end
    end

    task fail;
        input [8*40-1:0] what;
        begin
            errors = errors + 1;
            if (errors <= 5)
                $display("  %0s: %0s at vector %0d (time %0t)", TAG, what, rd, $time);
        end
    endtask

    task finish_run;
        begin
            if (rd != NVEC)
                errors = errors + 1;
            if (errors == 0)
                $display("RESULT PASS %0s vectors=%0d", TAG, rd);
            else
                $display("RESULT FAIL %0s vectors=%0d errors=%0d", TAG, rd, errors);
            if (fd != 0) $fclose(fd);
            run  = 1'b0;
            done = 1'b1;
            if (STANDALONE != 0) $finish;
        end
    endtask

    // Stimulus changes on the falling edge, so the design and the checker see
    // stable values at the rising edge.
    always @(negedge clk) begin
        if (run) begin
            x = x ^ (x << 13);
            x = x ^ (x >> 17);
            x = x ^ (x << 5);
            en = (x[7:0] >= STALL_T);
            if (!in_valid || accepted) begin
                if (wr < NVEC && x[15:8] >= GAP_T) begin
                    in_valid = 1'b1;
                    in_vec   = vin[wr];
                end else begin
                    in_valid = 1'b0;
                    junk     = {REP{x}};          // the data input is noise while idle
                    in_vec   = junk[IN_W-1:0];
                end
            end
        end
    end

    always @(posedge clk) begin
        accepted = 1'b0;
        if (run) begin
            if (fd != 0)
                $fdisplay(fd, "%b %b %h %b %h", en, in_valid, in_vec, out_valid, out_vec);

            if (held) begin
                if (out_valid !== 1'b1 || out_vec !== held_out)
                    fail("output changed while en was low");
                held = 1'b0;
            end

            if (en) begin
                if (in_valid) begin
                    stamp[wr] = ecnt;
                    wr = wr + 1;
                    accepted = 1'b1;
                end
                if (out_valid === 1'b1) begin
                    if (rd >= wr) begin
                        fail("output without an input");
                    end else begin
                        if (out_vec !== vexp[rd]) begin
                            fail("wrong output");
                            if (errors <= 5)
                                $display("    in %h  got %h  expected %h", vin[rd], out_vec, vexp[rd]);
                        end
                        if (ecnt - stamp[rd] != LATENCY) begin
                            fail("wrong latency");
                            if (errors <= 5)
                                $display("    measured %0d, expected %0d", ecnt - stamp[rd], LATENCY);
                        end
                        rd = rd + 1;
                    end
                end else if (out_valid !== 1'b0) begin
                    fail("out_valid is X");
                end
                ecnt = ecnt + 1;
            end else if (out_valid === 1'b1) begin
                held     = 1'b1;
                held_out = out_vec;
            end

            // After the last output, watch a few more clocks for stray outputs.
            if (rd == NVEC) begin
                tail = tail + 1;
                if (tail > LATENCY + 8)
                    finish_run;
            end
        end
    end
endmodule

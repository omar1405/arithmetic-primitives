# Arithmetic primitives

[![ci](https://github.com/omar1405/arithmetic-primitives/actions/workflows/ci.yml/badge.svg)](https://github.com/omar1405/arithmetic-primitives/actions/workflows/ci.yml) ![Verilog-2005](https://img.shields.io/badge/Verilog-2005-blue) ![License: MIT](https://img.shields.io/badge/license-MIT-green)

Parameterised integer arithmetic blocks for FPGAs in plain Verilog: counters of leading zeros, shifters, compressor trees, multi-operand adders, pipelined adders and multipliers, and a rounding stage. Every block takes any width, has optional pipeline registers, and is checked against a Python model.

![The blocks and the trees they share](docs/img/blocks.png)

## Features

- 13 blocks built on 5 shared modules. Widths and operand counts can be any value, not only powers of two.
- The same pipeline controls on every block: `STAGES_PER_REG` puts a register after every k-th level of a tree, and `OUT_REG` registers the outputs. A valid bit travels with the data, and `en` stalls the whole pipeline.
- No vendor primitives. Multipliers are written so that DSP blocks infer, with a parameter to force LUT logic instead.
- Two multi-operand adders, a carry-save tree and a plain adder tree, so the two can be compared on the same FPGA.
- Checked against a Python model: exhaustive up to 8 bits, random vectors up to 128 bits, and every latency.
- Lint-clean under Verilator `-Wall` at 96 parameter sets.

## Blocks

| Block | What it computes | Pipeline parameters |
|---|---|---|
| `lzc`, `tzc` | Leading or trailing zeros, with an all-zero flag | `STAGES_PER_REG`, `OUT_REG` |
| `priority_encoder` | Index of the first set bit, from either end | `STAGES_PER_REG`, `OUT_REG` |
| `find_first_set` | The same, plus a one-hot mask | `STAGES_PER_REG`, `OUT_REG` |
| `onehot_to_bin` | One-hot to binary index | `STAGES_PER_REG`, `OUT_REG` |
| `barrel_shifter` | Logical or arithmetic shift, left or right, with a sticky bit | `STAGES_PER_REG`, `OUT_REG` |
| `popcount` | Number of set bits, by column compression | `STAGES_PER_REG`, `OUT_REG` |
| `csa_tree` | Sum of N operands: 3:2 counters (Dadda) or 4:2 compressors, then one adder | `STAGES_PER_REG`, `OUT_REG` |
| `adder_tree` | Sum of N operands: binary tree of two-input adders | `STAGES_PER_REG`, `OUT_REG` |
| `pipelined_adder` | Wide adder cut into `STAGES` carry-chain segments | `STAGES` |
| `pipelined_multiplier` | Signed or unsigned product, DSP or LUT | `LATENCY` |
| `min_max_tree` | Value and index of the minimum or maximum of N inputs | `STAGES_PER_REG`, `OUT_REG` |
| `round_rne` | Round to nearest, ties to even, from guard, round and sticky bits | `OUT_REG` |

Shared modules: `enc_tree` (first-set-bit search), `dadda_tree` and `comp42_tree` (compression to two rows), `delay_line` and `valid_pipe` (pipeline registers).

## How it works

**Leading zeros and priority encoding.** `enc_tree` splits the vector in halves, level by level. Each node reports whether its half has a set bit and adds one bit to the index of the winner. `lzc` feeds the tree the input in reverse bit order, so the index that comes out is already the count and no subtraction is needed.

**Barrel shifter.** One 2-to-1 multiplexer level per bit of the shift amount. The core shifts right only; a left shift reverses the bits before and after. The sticky output is the OR of every bit shifted out, which is what a floating-point rounding stage needs.

**Multi-operand addition.** `csa_tree` treats the operands as a bit heap and reduces it to two rows without propagating carries. Two reductions are available: Dadda's column schedule with full and half adders, and a row-wise tree of 4:2 compressors. One carry-propagate adder finishes the sum. `adder_tree` is the plain alternative: a binary tree of `+`. On an ASIC the carry-save tree wins clearly. On an FPGA every `+` maps to a dedicated carry chain, so the plain tree is often as good or better. The PPA table below measures both at 16 operands of 16 bits.

![Depth and size of the three reductions](docs/img/reduction.png)

On the ZU7EV the measurement goes the other way from the usual FPGA advice. With one output register and no internal pipeline, the carry-save tree reaches 621 MHz in 321 LUTs and the adder tree 490 MHz in 252 LUTs: the carry-save tree is 27 % faster and 27 % larger. In the RTL the adder tree has four carry-propagate adders in series, and the carry-save tree has six levels of counters and one adder.

**Pipelined adder.** The adder is cut into `STAGES` segments. Segment k is added in stage k and its carry is registered for segment k + 1. Delay lines hold the upper operand bits until their carry arrives, so the longest carry chain is one segment.

**Pipelined multiplier.** One register on each operand and the rest in a row after the product, where synthesis tools retime them into the DSP block registers.

## Interface

Every block has the same control ports.

| Port | Direction | Meaning |
|---|---|---|
| `clk` | in | Clock |
| `rst` | in | Synchronous reset, active high. Clears the valid bits only |
| `en` | in | Clock enable for the whole pipeline. Hold low to stall |
| `in_valid` | in | The inputs carry a value |
| `out_valid` | out | The outputs carry a value, `LATENCY` enabled clocks after its input |

Data ports are named `in_*` and `out_*`. The header comment of each file lists its parameters and gives the latency as a formula.

## Performance

Every block accepts one input per clock and produces one output per clock. The latency in clocks follows from the parameters:

| Block | Latency (enabled clocks) |
|---|---|
| Tree blocks with L levels | (L − 1) / `STAGES_PER_REG` (integer division, 0 when `STAGES_PER_REG` = 0) + `OUT_REG` |
| `csa_tree`, `popcount` with S reduction stages | S / `STAGES_PER_REG` + `OUT_REG` |
| `pipelined_adder` | `STAGES` |
| `pipelined_multiplier` | `LATENCY` |
| `round_rne` | `OUT_REG` |

The regression checks these formulas: an output must match the model exactly `LATENCY` enabled clocks after its input.

## PPA

<!-- PPA-TABLE:BEGIN -->
| Config | Parameters | LUT | FF | BRAM | DSP | Fmax (MHz) | Dynamic power (mW) |
|---|---|--:|--:|--:|--:|--:|--:|
| `lzc64` | WIDTH=64 | 58 | 8 | 0 | 0 | 745 | 1 |
| `bshift64_p0` | WIDTH=64, STAGES_PER_REG=0 | 287 | 66 | 0 | 0 | 615 | 12 |
| `bshift64_p2` | WIDTH=64, STAGES_PER_REG=2 | 339 | 208 | 0 | 0 | 775 | 15 |
| `popcount64` | WIDTH=64, STAGES_PER_REG=4 | 95 | 68 | 0 | 0 | 775 | 7 |
| `csa16x16` | N=16, WIDTH=16 | 321 | 21 | 0 | 0 | 621 | 21 |
| `addtree16x16` | N=16, WIDTH=16 | 252 | 21 | 0 | 0 | 490 | 9 |
| `mult16` | WIDTH_A=16, WIDTH_B=16, LATENCY=3 | 0 | 3 | 0 | 1 | 775 | 2 |
| `mult32` | WIDTH_A=32, WIDTH_B=32, LATENCY=5 | 9 (9 as RAM) | 69 | 0 | 4 | 646 | 11 |
| `add128_s1` | WIDTH=128, STAGES=1 | 129 | 130 | 0 | 0 | 775 | 5 |
| `add128_s4` | WIDTH=128, STAGES=4 | 144 (16 as RAM) | 648 | 0 | 0 | 775 | 28 |

- **Vivado**: Vivado 2025.2, part `xczu7ev-ffvc1156-2-e` (ZCU104), out-of-context, placed and routed. Fmax is the lowest of three limits: the worst logic path, 1 / (clock period − WNS); the minimum clock period of the cells used, from the pulse-width checks of the timing report (637 MHz for a RAMB36, 600 MHz for an UltraRAM); and the 775 MHz limit of the clock buffer (DS925, speed grade -2), which an out-of-context run does not contain. BRAM counts RAMB36 tiles (a RAMB18 is 0.5); UltraRAM blocks are listed beside it.
- **Dynamic power** is Vivado's vectorless estimate at the constrained clock, so compare it between configurations, not against measurements.
- n/a means the run is missing or failed. Raw tool reports are not committed; the parsed CSV files are in [`ppa/results/`](ppa/results/).
<!-- PPA-TABLE:END -->

![LUTs, flip-flops and Fmax per configuration](docs/img/ppa.png)

Fmax values of 775 MHz are the clock-buffer limit of the device, not a logic path. Cutting the 128-bit adder into four segments does not help on this device: one carry chain already exceeds that limit, so the pipeline only adds registers and shift-register LUTs. The 32-bit multiplier, built from four DSP blocks, is limited by a logic path at 646 MHz.

## Verification

`scripts/run_tests.py` writes input vectors and the outputs the Python model (`model/arith_model.py`) expects, then runs each block in Icarus Verilog. The testbench applies the vectors with random gaps and random `en` stalls, and checks every output word and its latency.

- **Exhaustive:** every input, shift amount and mode for all widths up to 8 bits.
- **Random:** at least 100,000 vectors per configuration at 16, 24, 32, 48 and 64 bits, 20,000 at 128 bits, and widths that are not powers of two (3, 5, 7, 11, 24, 53).
- **Pipelines:** every `STAGES_PER_REG`, `OUT_REG`, `STAGES` and `LATENCY` setting used.
- **Totals:** the full regression runs 3,360 configurations and 20.8 million vectors. `make test` runs a subset of 983 configurations and 226,628 vectors in under a minute.

What is not tested: the blocks have been simulated and synthesized, not run on a board. Timing closure depends on the device and on the surrounding logic.

## Running it

Needs Python 3 with matplotlib, Icarus Verilog and Verilator. `make synth` also needs Yosys. The OSS CAD Suite has all the tools.

```bash
make lint        # Verilator -Wall over 96 parameter sets
make test        # regression subset
make full        # full regression (several minutes)
make synth       # Yosys synth_xilinx check of every PPA configuration
make figures     # docs/img/*.png
```

On Windows use `make PY=python`.

## Repository layout

```
rtl/        one module per file
model/      Python model of every block
tb/         self-checking testbenches and the shared harness
scripts/    regression, lint, synthesis check, figures, PPA report
ppa/        FPGA flow inputs, scripts and parsed results
docs/img/   figures
```

## References

- C. S. Wallace, "A suggestion for a fast multiplier," *IEEE Transactions on Electronic Computers*, vol. EC-13, no. 1, pp. 14–17, 1964.
- L. Dadda, "Some schemes for parallel multipliers," *Alta Frequenza*, vol. 34, pp. 349–356, 1965.
- M. D. Ercegovac and T. Lang, *Digital Arithmetic*, Morgan Kaufmann, 2004.

## License

MIT. See [LICENSE](LICENSE).

#!/usr/bin/env python3
"""Figures for the README, computed from the Python model (no simulation).

    python scripts/make_figures.py

docs/img/reduction.png   reduction stages and adder cells of the three
                         multi-operand adders against the number of operands
docs/img/blocks.png      the blocks and the shared trees they are built from
"""
import pathlib
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "model"))
import arith_model as m  # noqa: E402

C = ["#257de0", "#f47230", "#00b894", "#f2a600", "#8e5cd9"]
INK, INK2, GRID = "#191919", "#666666", "#e6e6e6"
IMG = ROOT / "docs" / "img"


def style(ax):
    ax.grid(True, color=GRID, lw=0.8)
    ax.set_axisbelow(True)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    ax.tick_params(colors=INK2, labelsize=9)


def reduction():
    W = 16
    ns = [3, 4, 6, 8, 12, 16, 24, 32, 48, 64]
    dadda_s, c42_s, tree_s, fa, ha, tree_bits = [], [], [], [], [], []
    for n in ns:
        ow = W + m.clog2(n)
        heights = m.heap_heights(n, W, ow, 0)
        dadda_s.append(m.dadda_stages(max(heights)))
        c42_s.append(m.comp42_levels(n))
        tree_s.append(m.clog2(n))
        f, h = m.adder_counts(heights)
        fa.append(f)
        ha.append(h)
        # binary tree: level k has ceil(n / 2^k) adders of W + k bits
        bits, rows, k = 0, n, 0
        while rows > 1:
            bits += (rows // 2) * (W + k + 1)
            rows = (rows + 1) // 2
            k += 1
        tree_bits.append(bits)
    fig, axs = plt.subplots(1, 2, figsize=(10.5, 3.8))
    ax = axs[0]
    ax.plot(ns, dadda_s, "o-", color=C[0], lw=2, label="csa_tree, 3:2 counters (Dadda)")
    ax.plot(ns, c42_s, "s-", color=C[1], lw=2, label="csa_tree, 4:2 compressors")
    ax.plot(ns, tree_s, "^-", color=C[2], lw=2, label="adder_tree (carry-propagate levels)")
    ax.set_xscale("log", base=2)
    ax.set_xticks(ns)
    ax.set_xticklabels([str(n) for n in ns])
    ax.set_xlabel("operands N", color=INK2)
    ax.set_ylabel("levels before the final adder", color=INK2)
    ax.set_title("Depth of the reduction", loc="left", fontsize=10, color=INK)
    ax.legend(fontsize=8, frameon=False)
    style(ax)
    ax = axs[1]
    ax.plot(ns, [f + h for f, h in zip(fa, ha)], "o-", color=C[0], lw=2,
            label="Dadda: full + half adder cells")
    ax.plot(ns, tree_bits, "^-", color=C[2], lw=2, label="adder_tree: carry-chain bits")
    ax.set_xscale("log", base=2)
    ax.set_yscale("log")
    ax.set_xticks(ns)
    ax.set_xticklabels([str(n) for n in ns])
    ax.set_xlabel("operands N (16 bits each)", color=INK2)
    ax.set_ylabel("cells", color=INK2)
    ax.set_title("Size of the reduction", loc="left", fontsize=10, color=INK)
    ax.legend(fontsize=8, frameon=False)
    style(ax)
    fig.tight_layout()
    fig.savefig(IMG / "reduction.png", dpi=150)
    plt.close(fig)


def blocks():
    fig, ax = plt.subplots(figsize=(10.5, 4.2))
    ax.set_xlim(0, 100)
    ax.set_ylim(0, 50)
    ax.axis("off")

    def box(x, y, w, h, text, color, fc="white"):
        ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0.3,rounding_size=1.2",
                                    ec=color, fc=fc, lw=1.6))
        ax.text(x + w / 2, y + h / 2, text, ha="center", va="center", fontsize=8.5, color=INK)

    def arrow(x0, y0, x1, y1):
        ax.annotate("", xy=(x1, y1), xytext=(x0, y0),
                    arrowprops=dict(arrowstyle="-|>", color=INK2, lw=1.1))

    ax.text(1, 47.5, "blocks without a shared tree", fontsize=9, color=INK2)
    ax.text(1, 36, "blocks built on a shared tree", fontsize=9, color=INK2)
    ax.text(1, 13.5, "shared trees", fontsize=9, color=INK2)
    top = [("lzc\ntzc", 1), ("priority_encoder\nfind_first_set\nonehot_to_bin", 13), ("popcount", 32),
           ("csa_tree", 44), ("adder_tree", 56), ("min_max_tree", 68), ("barrel_shifter", 81)]
    for text, x in top:
        box(x, 24, 11 if "priority" not in text else 17, 10, text, C[0])
    box(1, 2, 29, 9, "enc_tree\nfirst set bit, index built level by level", C[2])
    box(32, 2, 16, 9, "dadda_tree\n3:2 counters", C[1])
    box(50, 2, 16, 9, "comp42_tree\n4:2 compressors", C[1])
    box(68, 2, 31, 9, "delay_line, valid_pipe\npipeline registers and the valid bit", C[4])
    arrow(6, 24, 10, 11)
    arrow(21, 24, 18, 11)
    arrow(37, 24, 39, 11)
    arrow(48, 24, 42, 11)
    arrow(51, 24, 57, 11)
    arrow(62, 24, 76, 11)
    arrow(74, 24, 82, 11)
    arrow(87, 24, 88, 11)
    box(1, 40.5, 20, 5, "pipelined_adder", C[3])
    box(23, 40.5, 22, 5, "pipelined_multiplier", C[3])
    box(47, 40.5, 14, 5, "round_rne", C[3])
    fig.savefig(IMG / "blocks.png", dpi=150, bbox_inches="tight")
    fig.savefig(IMG / "blocks.svg", bbox_inches="tight")
    plt.close(fig)


if __name__ == "__main__":
    IMG.mkdir(parents=True, exist_ok=True)
    reduction()
    blocks()
    print("wrote docs/img/reduction.png, blocks.png, blocks.svg")

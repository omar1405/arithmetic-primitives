#!/usr/bin/env python3
"""Regression: every block in rtl/ against the Python model in model/.

    python scripts/run_tests.py            # full regression
    python scripts/run_tests.py --quick    # short subset
    python scripts/run_tests.py -k lzc -k popcount   # only some blocks
    python scripts/run_tests.py --list     # show the plan without running it

For each configuration the script writes the input vectors and the outputs the
model expects to hex files, builds a small top level that instantiates the
block's testbench once per pipeline setting, and runs it with Icarus Verilog.
The testbench (tb/tb_harness.v) applies the vectors with random gaps and stalls
and checks every output word and its latency. Needs iverilog and vvp on PATH.
Exits non-zero on any mismatch.
"""
from __future__ import annotations

import argparse
import concurrent.futures as cf
import os
import pathlib
import random
import re
import subprocess
import sys
import time
import zlib

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "model"))
import arith_model as M  # noqa: E402

BUILD = ROOT / "build" / "sim"

COMMON_RTL = ["delay_line.v", "valid_pipe.v"]
RTL_FILES = {
    "priority_encoder": ["enc_tree.v", "priority_encoder.v"],
    "onehot_to_bin": ["enc_tree.v", "onehot_to_bin.v"],
    "find_first_set": ["enc_tree.v", "find_first_set.v"],
    "lzc": ["enc_tree.v", "lzc.v"],
    "tzc": ["enc_tree.v", "lzc.v", "tzc.v"],
    "barrel_shifter": ["barrel_shifter.v"],
    "popcount": ["dadda_tree.v", "popcount.v"],
    "csa_tree": ["dadda_tree.v", "comp42_tree.v", "csa_tree.v"],
    "adder_tree": ["adder_tree.v"],
    "pipelined_adder": ["pipelined_adder.v"],
    "pipelined_multiplier": ["pipelined_multiplier.v"],
    "min_max_tree": ["min_max_tree.v"],
    "round_rne": ["round_rne.v"],
}
BLOCKS = list(RTL_FILES)

# (STAGES_PER_REG, OUT_REG) settings used for the exhaustive runs
PIPES = [(0, 0), (0, 1), (1, 0), (1, 1), (2, 0), (2, 1)]
PIPES_QUICK = [(0, 1), (1, 0), (2, 1)]


# ----------------------------------------------------------------------------
# Per-block description: word widths, model and latency
# ----------------------------------------------------------------------------
def widths(block, fp):
    """(input word width, output word width) of the testbench."""
    w = fp.get("WIDTH", 0)
    if block in ("priority_encoder", "onehot_to_bin"):
        return w, M.idx_width(w) + 1
    if block == "find_first_set":
        return w, w + M.idx_width(w) + 1
    if block in ("lzc", "tzc"):
        return w, M.clog2(w + 1) + 1
    if block == "barrel_shifter":
        return w + fp["SHIFT_W"] + 2, w + 1
    if block == "popcount":
        return w, M.clog2(w + 1)
    if block in ("csa_tree", "adder_tree"):
        return fp["N"] * w, M.sum_width(fp["N"], w)
    if block == "pipelined_adder":
        return 2 * w + 1, w + 1
    if block == "pipelined_multiplier":
        return fp["WIDTH_A"] + fp["WIDTH_B"], fp["WIDTH_A"] + fp["WIDTH_B"]
    if block == "min_max_tree":
        return fp["N"] * w, w + M.idx_width(fp["N"])
    if block == "round_rne":
        return w + 3, w + 2
    raise KeyError(block)


def unpack(word, n, w):
    return [(word >> (i * w)) & M.mask(w) for i in range(n)]


def expected(block, fp, x):
    """Output word of the model for input word x."""
    w = fp.get("WIDTH", 0)
    if block == "priority_encoder":
        idx, found = M.priority_encoder(x, w, fp["MSB_FIRST"])
        return idx | (found << M.idx_width(w))
    if block == "onehot_to_bin":
        idx, found = M.onehot_to_bin(x, w)
        return idx | (found << M.idx_width(w))
    if block == "find_first_set":
        iw = M.idx_width(w)
        idx, onehot, found = M.find_first_set(x, w, fp["MSB_FIRST"])
        return idx | (onehot << iw) | (found << (iw + w))
    if block == "lzc":
        cnt, z = M.lzc(x, w)
        return cnt | (z << M.clog2(w + 1))
    if block == "tzc":
        cnt, z = M.tzc(x, w)
        return cnt | (z << M.clog2(w + 1))
    if block == "barrel_shifter":
        sw = fp["SHIFT_W"]
        data, sticky = M.barrel_shift(x & M.mask(w), (x >> w) & M.mask(sw), w,
                                      (x >> (w + sw)) & 1, (x >> (w + sw + 1)) & 1,
                                      fp["DIR"], fp["STICKY"])
        return data | (sticky << w)
    if block == "popcount":
        return M.popcount(x, w)
    if block in ("csa_tree", "adder_tree"):
        return M.multi_add(unpack(x, fp["N"], w), w, fp["SIGNED"])
    if block == "pipelined_adder":
        s, c = M.add(x & M.mask(w), (x >> w) & M.mask(w), (x >> (2 * w)) & 1, w)
        return s | (c << w)
    if block == "pipelined_multiplier":
        wa, wb = fp["WIDTH_A"], fp["WIDTH_B"]
        return M.multiply(x & M.mask(wa), (x >> wa) & M.mask(wb), wa, wb, fp["SIGNED"])
    if block == "min_max_tree":
        val, idx = M.min_max(unpack(x, fp["N"], w), w, fp["SIGNED"], fp["MAX"])
        return val | (idx << w)
    if block == "round_rne":
        data, carry, inexact = M.round_rne(x & M.mask(w), (x >> w) & 1, (x >> (w + 1)) & 1,
                                           (x >> (w + 2)) & 1, w)
        return data | (carry << w) | (inexact << (w + 1))
    raise KeyError(block)


def latency(block, fp, vp):
    """Latency of the block for functional parameters fp and pipeline parameters vp."""
    spr, oreg = vp.get("STAGES_PER_REG", 0), vp.get("OUT_REG", 1)
    w = fp.get("WIDTH", 0)
    if block in ("priority_encoder", "onehot_to_bin", "find_first_set", "lzc", "tzc"):
        return M.scan_latency(w, spr, oreg)
    if block == "barrel_shifter":
        return M.barrel_latency(fp["SHIFT_W"], spr, oreg)
    if block == "popcount":
        return M.popcount_latency(w, spr, oreg)
    if block == "csa_tree":
        return M.csa_latency(fp["N"], w, fp["SIGNED"], fp["COMPRESSOR"], spr, oreg)
    if block == "adder_tree":
        return M.adder_tree_latency(fp["N"], spr, oreg)
    if block == "pipelined_adder":
        return vp["STAGES"]
    if block == "pipelined_multiplier":
        return vp["MULT_LATENCY"]
    if block == "min_max_tree":
        return M.min_max_latency(fp["N"], spr, oreg)
    if block == "round_rne":
        return 1 if oreg else 0
    raise KeyError(block)


# ----------------------------------------------------------------------------
# Random vectors
# ----------------------------------------------------------------------------
def rand_word(rng, w):
    """A w-bit word from a mix of distributions: uniform, long runs of zeros at
    either end, one-hot, sparse, dense, all zeros and all ones."""
    full = M.mask(w)
    r = rng.random()
    if r < 0.45:
        return rng.getrandbits(w)
    if r < 0.57:
        return rng.getrandbits(w) >> rng.randrange(w + 1)
    if r < 0.69:
        return (rng.getrandbits(w) << rng.randrange(w + 1)) & full
    if r < 0.79:
        return 1 << rng.randrange(w)
    if r < 0.85:
        return (1 << rng.randrange(w)) | (1 << rng.randrange(w)) | (1 << rng.randrange(w))
    if r < 0.90:
        return full ^ (1 << rng.randrange(w)) ^ (1 << rng.randrange(w))
    if r < 0.94:
        return 0
    if r < 0.97:
        return full
    return rng.getrandbits(w) & rng.getrandbits(w) & rng.getrandbits(w)


def pack(words, w):
    x = 0
    for i, v in enumerate(words):
        x |= v << (i * w)
    return x


def random_input(block, fp, rng):
    w = fp.get("WIDTH", 0)
    if block == "onehot_to_bin":
        return (1 << rng.randrange(w)) if rng.random() < 0.6 else rand_word(rng, w)
    if block in ("priority_encoder", "find_first_set", "lzc", "tzc", "popcount"):
        return rand_word(rng, w)
    if block == "barrel_shifter":
        sw = fp["SHIFT_W"]
        return rand_word(rng, w) | (rng.getrandbits(sw + 2) << w)
    if block in ("csa_tree", "adder_tree"):
        n = fp["N"]
        r = rng.random()
        if r < 0.05:        # every operand at one extreme
            v = rng.choice([0, M.mask(w), 1 << (w - 1), M.mask(w) >> 1])
            return pack([v] * n, w)
        if r < 0.15:        # extremes mixed
            return pack([rng.choice([0, M.mask(w), 1 << (w - 1), M.mask(w) >> 1, 1])
                         for _ in range(n)], w)
        return pack([rand_word(rng, w) for _ in range(n)], w)
    if block == "pipelined_adder":
        a = rand_word(rng, w)
        r = rng.random()
        if r < 0.12:        # carry runs through every segment
            b = a ^ M.mask(w)
        elif r < 0.20:
            b = (a ^ M.mask(w)) ^ (1 << rng.randrange(w))
        else:
            b = rand_word(rng, w)
        return a | (b << w) | (rng.getrandbits(1) << (2 * w))
    if block == "pipelined_multiplier":
        wa, wb = fp["WIDTH_A"], fp["WIDTH_B"]
        return rand_word(rng, wa) | (rand_word(rng, wb) << wa)
    if block == "min_max_tree":
        n = fp["N"]
        r = rng.random()
        if r < 0.25:        # a narrow range of values: many ties
            base = rng.getrandbits(w)
            return pack([(base + rng.randrange(3)) & M.mask(w) for _ in range(n)], w)
        if r < 0.40:        # all equal except one
            ops = [rng.getrandbits(w)] * n
            ops[rng.randrange(n)] = rand_word(rng, w)
            return pack(ops, w)
        if r < 0.45:        # all equal
            return pack([rand_word(rng, w)] * n, w)
        return pack([rand_word(rng, w) for _ in range(n)], w)
    if block == "round_rne":
        return rand_word(rng, w) | (rng.getrandbits(3) << w)
    raise KeyError(block)


def make_vectors(block, fp, kind, nvec, seed):
    inw, _ = widths(block, fp)
    if kind == "exhaustive":
        assert nvec == 1 << inw
        xs = range(nvec)
    else:
        rng = random.Random(seed)
        xs = [random_input(block, fp, rng) for _ in range(nvec)]
    return xs, [expected(block, fp, x) for x in xs]


# ----------------------------------------------------------------------------
# Test plan
# ----------------------------------------------------------------------------
def group(block, fp, kind, nvec, variants, gap=25, stall=15):
    """One functional configuration, its vectors, and the pipeline settings
    (variants) that all share those vectors."""
    if kind == "exhaustive":
        nvec = 1 << widths(block, fp)[0]
    return dict(block=block, fp=dict(fp), kind=kind, nvec=nvec,
                variants=[dict(v) for v in variants], gap=gap, stall=stall)


def pipes(sel):
    return [dict(STAGES_PER_REG=s, OUT_REG=o) for s, o in sel]


def ppa_groups(nvec):
    """Every configuration of ppa/configs.txt, with exactly its parameters."""
    out = []
    split = {
        "lzc": (["WIDTH"], ["STAGES_PER_REG", "OUT_REG"]),
        "barrel_shifter": (["WIDTH", "SHIFT_W", "DIR", "STICKY"], ["STAGES_PER_REG", "OUT_REG"]),
        "popcount": (["WIDTH"], ["STAGES_PER_REG", "OUT_REG"]),
        "csa_tree": (["N", "WIDTH", "SIGNED", "COMPRESSOR"], ["STAGES_PER_REG", "OUT_REG"]),
        "adder_tree": (["N", "WIDTH", "SIGNED"], ["STAGES_PER_REG", "OUT_REG"]),
        "pipelined_adder": (["WIDTH"], ["STAGES"]),
        "pipelined_multiplier": (["WIDTH_A", "WIDTH_B", "SIGNED"], ["MULT_LATENCY", "USE_DSP"]),
    }
    defaults = {
        "lzc": dict(WIDTH=32, STAGES_PER_REG=0, OUT_REG=1),
        "barrel_shifter": dict(WIDTH=32, DIR=2, STICKY=1, STAGES_PER_REG=0, OUT_REG=1),
        "popcount": dict(WIDTH=32, STAGES_PER_REG=0, OUT_REG=1),
        "csa_tree": dict(N=4, WIDTH=16, SIGNED=0, COMPRESSOR=32, STAGES_PER_REG=0, OUT_REG=1),
        "adder_tree": dict(N=4, WIDTH=16, SIGNED=0, STAGES_PER_REG=0, OUT_REG=1),
        "pipelined_adder": dict(WIDTH=64, STAGES=2),
        "pipelined_multiplier": dict(WIDTH_A=18, WIDTH_B=18, SIGNED=1, MULT_LATENCY=3, USE_DSP=1),
    }
    for line in (ROOT / "ppa" / "configs.txt").read_text().splitlines():
        parts = line.split()
        if not parts or parts[0].startswith("#"):
            continue
        top = parts[1]
        p = dict(defaults[top])
        if parts[3] != "-":
            for kv in parts[3].split(","):
                k, v = kv.split("=")
                p["MULT_LATENCY" if (top == "pipelined_multiplier" and k == "LATENCY") else k] = int(v)
        if top == "barrel_shifter" and "SHIFT_W" not in p:
            p["SHIFT_W"] = M.default_shift_w(p["WIDTH"])
        fkeys, vkeys = split[top]
        g = group(top, {k: p[k] for k in fkeys}, "random", nvec, [{k: p[k] for k in vkeys}])
        g["note"] = f"ppa:{parts[0]}"
        out.append(g)
    return out


def build_plan(quick):
    G = []
    nrand = 3000 if quick else 100000
    nmid = 2000 if quick else 50000
    P = PIPES_QUICK if quick else PIPES
    small = range(1, 5) if quick else range(1, 9)

    # --- bit-scan family --------------------------------------------------
    scan = [("lzc", {}), ("tzc", {}), ("priority_encoder", {"MSB_FIRST": 0}),
            ("priority_encoder", {"MSB_FIRST": 1}), ("find_first_set", {"MSB_FIRST": 0}),
            ("find_first_set", {"MSB_FIRST": 1}), ("onehot_to_bin", {})]
    wide = [(16, (0, 1)), (53, (2, 1)), (64, (1, 1))] if quick else \
           [(16, (0, 1)), (24, (1, 1)), (32, (2, 1)), (48, (3, 0)), (53, (1, 0)), (64, (2, 1))]
    for block, extra in scan:
        for w in small:
            G.append(group(block, dict(WIDTH=w, **extra), "exhaustive", 0, pipes(P)))
        if not quick:
            G.append(group(block, dict(WIDTH=11, **extra), "exhaustive", 0, pipes([(1, 1), (3, 0)])))
        for w, pp in wide:
            G.append(group(block, dict(WIDTH=w, **extra), "random", nmid if w == 53 else nrand, pipes([pp])))

    # --- barrel shifter ---------------------------------------------------
    for w in small:
        sw = M.default_shift_w(w)
        for d in (0, 1, 2):
            for st in (0, 1):
                G.append(group("barrel_shifter", dict(WIDTH=w, SHIFT_W=sw, DIR=d, STICKY=st),
                               "exhaustive", 0, pipes(P)))
        # one more shift-amount bit: amounts of WIDTH and above
        G.append(group("barrel_shifter", dict(WIDTH=w, SHIFT_W=sw + 1, DIR=2, STICKY=1),
                       "exhaustive", 0, pipes([(0, 1), (1, 1)])))
    bs_wide = [(16, 4, (1, 1)), (53, 6, (2, 1)), (64, 6, (3, 1))] if quick else \
              [(11, 4, (1, 0)), (16, 4, (0, 1)), (24, 5, (1, 1)), (32, 5, (2, 1)),
               (48, 6, (3, 0)), (53, 6, (2, 1)), (64, 6, (1, 1))]
    for w, sw, pp in bs_wide:
        n = nmid if w in (11, 53) else nrand
        G.append(group("barrel_shifter", dict(WIDTH=w, SHIFT_W=sw, DIR=2, STICKY=1), "random", n, pipes([pp])))
    if not quick:
        G.append(group("barrel_shifter", dict(WIDTH=32, SHIFT_W=5, DIR=0, STICKY=0), "random", nmid, pipes([(2, 0)])))
        G.append(group("barrel_shifter", dict(WIDTH=64, SHIFT_W=6, DIR=1, STICKY=1), "random", nmid, pipes([(2, 1)])))
        G.append(group("barrel_shifter", dict(WIDTH=24, SHIFT_W=6, DIR=2, STICKY=1), "random", nmid, pipes([(1, 1)])))

    # --- popcount ---------------------------------------------------------
    for w in small:
        G.append(group("popcount", dict(WIDTH=w), "exhaustive", 0, pipes(P)))
    if not quick:
        G.append(group("popcount", dict(WIDTH=11), "exhaustive", 0, pipes([(1, 1), (3, 0)])))
        G.append(group("popcount", dict(WIDTH=100), "random", 20000, pipes([(3, 1)])))
    pc_wide = [(16, (0, 1)), (53, (2, 1)), (64, (4, 1))] if quick else \
              [(16, (0, 1)), (24, (1, 1)), (32, (2, 1)), (48, (3, 0)), (53, (2, 0)), (64, (4, 1))]
    for w, pp in pc_wide:
        G.append(group("popcount", dict(WIDTH=w), "random", nmid if w == 53 else nrand, pipes([pp])))

    # --- multi-operand blocks: csa_tree, adder_tree, min_max_tree -----------
    lim_small = 8 if quick else 12
    pairs_small = [(n, w) for n in range(1, 9) for w in range(1, 9) if n * w <= lim_small]
    pairs_mid = [] if quick else \
        [(n, w) for n in range(1, 9) for w in range(1, 9) if 12 < n * w <= 16]
    multi_wide = [(16, 16, (1, 1)), (3, 53, (2, 1)), (4, 64, (1, 0))] if quick else \
                 [(16, 16, (0, 1)), (9, 24, (1, 1)), (7, 32, (2, 1)), (5, 48, (1, 0)),
                  (4, 64, (2, 0)), (3, 53, (1, 1)), (12, 11, (3, 1)), (33, 7, (2, 1))]
    for n, w in pairs_small:
        for sg in (0, 1):
            for comp in (32, 42):
                G.append(group("csa_tree", dict(N=n, WIDTH=w, SIGNED=sg, COMPRESSOR=comp),
                               "exhaustive", 0, pipes(P)))
            G.append(group("adder_tree", dict(N=n, WIDTH=w, SIGNED=sg), "exhaustive", 0, pipes(P)))
            for mx in (0, 1):
                G.append(group("min_max_tree", dict(N=n, WIDTH=w, SIGNED=sg, MAX=mx),
                               "exhaustive", 0, pipes(P)))
    for n, w in pairs_mid:
        for sg in (0, 1):
            for comp in (32, 42):
                G.append(group("csa_tree", dict(N=n, WIDTH=w, SIGNED=sg, COMPRESSOR=comp),
                               "exhaustive", 0, pipes([(1, 1)])))
            G.append(group("adder_tree", dict(N=n, WIDTH=w, SIGNED=sg), "exhaustive", 0, pipes([(1, 1)])))
            for mx in (0, 1):
                G.append(group("min_max_tree", dict(N=n, WIDTH=w, SIGNED=sg, MAX=mx),
                               "exhaustive", 0, pipes([(1, 1)])))
    for i, (n, w, pp) in enumerate(multi_wide):
        nv = nmid if w in (53, 11, 7) else nrand
        for comp in (32, 42):
            sg = (i + (comp == 42)) % 2
            G.append(group("csa_tree", dict(N=n, WIDTH=w, SIGNED=sg, COMPRESSOR=comp), "random", nv, pipes([pp])))
        G.append(group("adder_tree", dict(N=n, WIDTH=w, SIGNED=i % 2), "random", nv, pipes([pp])))
        G.append(group("min_max_tree", dict(N=n, WIDTH=w, SIGNED=i % 2, MAX=(i // 2) % 2), "random", nv, pipes([pp])))
    if not quick:
        # the opposite signedness at 16 operands of 16 bits
        G.append(group("csa_tree", dict(N=16, WIDTH=16, SIGNED=1, COMPRESSOR=32), "random", nmid, pipes([(2, 1)])))
        G.append(group("csa_tree", dict(N=16, WIDTH=16, SIGNED=0, COMPRESSOR=42), "random", nmid, pipes([(1, 1)])))
        G.append(group("adder_tree", dict(N=16, WIDTH=16, SIGNED=1), "random", nmid, pipes([(1, 1)])))
        G.append(group("min_max_tree", dict(N=16, WIDTH=16, SIGNED=1, MAX=1), "random", nmid, pipes([(1, 1)])))

    # --- pipelined adder --------------------------------------------------
    for w in small:
        G.append(group("pipelined_adder", dict(WIDTH=w), "exhaustive", 0,
                       [dict(STAGES=s) for s in range(1, w + 1)]))
    pa_wide = [(16, [3]), (53, [7]), (64, [4])] if quick else \
              [(11, [4, 11]), (16, [1, 3]), (24, [2, 5]), (32, [4]), (48, [3]), (53, [2, 7]),
               (64, [1, 8]), (128, [4])]
    for w, st in pa_wide:
        G.append(group("pipelined_adder", dict(WIDTH=w), "random", nmid if w in (11, 53) else nrand,
                       [dict(STAGES=s) for s in st]))

    # --- pipelined multiplier ---------------------------------------------
    lats = [0, 2, 3] if quick else [0, 1, 2, 3, 4]
    for wa in small:
        for wb in small:
            for sg in (0, 1):
                v = [dict(MULT_LATENCY=l, USE_DSP=1) for l in lats]
                v.append(dict(MULT_LATENCY=2, USE_DSP=0))
                G.append(group("pipelined_multiplier", dict(WIDTH_A=wa, WIDTH_B=wb, SIGNED=sg),
                               "exhaustive", 0, v))
    pm_wide = [(16, 16, 3), (53, 53, 5), (64, 64, 4)] if quick else \
              [(11, 11, 1), (16, 16, 3), (24, 24, 2), (32, 32, 5), (48, 48, 4), (53, 53, 6),
               (64, 64, 3), (27, 18, 3), (17, 24, 0)]
    for wa, wb, lat in pm_wide:
        nv = nrand if (wa == wb and wa not in (11, 53)) else nmid
        for sg in (0, 1):
            G.append(group("pipelined_multiplier", dict(WIDTH_A=wa, WIDTH_B=wb, SIGNED=sg), "random", nv,
                           [dict(MULT_LATENCY=lat, USE_DSP=1 - sg if wa == 24 else 1)]))

    # --- round to nearest even --------------------------------------------
    for w in small:
        G.append(group("round_rne", dict(WIDTH=w), "exhaustive", 0, [dict(OUT_REG=0), dict(OUT_REG=1)]))
    rn_wide = [(16, [1]), (53, [1]), (64, [0])] if quick else \
              [(11, [1]), (16, [1]), (23, [0]), (24, [0, 1]), (32, [1]), (48, [1]), (52, [1]),
               (53, [1]), (64, [0])]
    for w, oregs in rn_wide:
        G.append(group("round_rne", dict(WIDTH=w), "random", nmid if w in (11, 23, 52, 53) else nrand,
                       [dict(OUT_REG=o) for o in oregs]))

    # --- the PPA configurations, exactly as listed ----------------------------
    if (ROOT / "ppa" / "configs.txt").exists():
        G += ppa_groups(2000 if quick else 20000)
    return G


def make_batches(groups, budget=150000, max_inst=48):
    """Pack the groups of one block into simulations of bounded size."""
    batches = []
    for block in BLOCKS:
        cur, cost, inst = [], 0, 0
        for g in (g for g in groups if g["block"] == block):
            c = g["nvec"] * len(g["variants"])
            if cur and (cost + c > budget or inst + len(g["variants"]) > max_inst):
                batches.append(dict(block=block, groups=cur))
                cur, cost, inst = [], 0, 0
            cur.append(g)
            cost += c
            inst += len(g["variants"])
        if cur:
            batches.append(dict(block=block, groups=cur))
    for i, b in enumerate(batches):
        b["id"] = f"b{i:03d}_{b['block']}"
        b["cost"] = sum(g["nvec"] * len(g["variants"]) for g in b["groups"])
    return batches


# ----------------------------------------------------------------------------
# Running one batch
# ----------------------------------------------------------------------------
def vparams(d):
    return ", ".join(f".{k}({v})" for k, v in d.items())


def describe(g, v):
    fp = " ".join(f"{k}={x}" for k, x in g["fp"].items())
    vp = " ".join(f"{k}={x}" for k, x in v.items())
    return f"{g['block']} {fp} {vp} [{g['kind']} {g['nvec']}]"


def run_batch(batch, base_seed=1, trace=None):
    """Generate vectors, build and run one simulation. Returns one record per
    testbench instance: (description, passed, vectors, log excerpt)."""
    BUILD.mkdir(parents=True, exist_ok=True)
    block, bid = batch["block"], batch["id"]
    lines, insts = [], []
    for gi, g in enumerate(batch["groups"]):
        fp = g["fp"]
        seed = zlib.crc32(repr((block, sorted(fp.items()), g["nvec"], base_seed)).encode())
        xs, ys = make_vectors(block, fp, g["kind"], g["nvec"], seed)
        inw, outw = widths(block, fp)
        fin, fexp = BUILD / f"{bid}_g{gi}.in.hex", BUILD / f"{bid}_g{gi}.exp.hex"
        hi, ho = (inw + 3) // 4, (outw + 3) // 4
        fin.write_text("\n".join(f"{x:0{hi}x}" for x in xs) + "\n")
        fexp.write_text("\n".join(f"{y:0{ho}x}" for y in ys) + "\n")
        for vi, v in enumerate(g["variants"]):
            tag = f"g{gi}v{vi}"
            hp = dict(LATENCY=latency(block, fp, v), NVEC=g["nvec"],
                      SEED=(seed + 7919 * vi) % 2147483647 + 1,
                      GAP_PCT=g["gap"], STALL_PCT=g["stall"], STANDALONE=0)
            extra = ""
            if trace:
                extra = f', .TRACE(1), .TRACE_FILE("{pathlib.Path(trace).as_posix()}")'
            lines.append(
                f'    tb_{block} #({vparams({**fp, **v, **hp})}, .TAG("{tag}"), '
                f'.IN_FILE("{fin.as_posix()}"), .EXP_FILE("{fexp.as_posix()}"){extra}) '
                f"u_{tag} (.done(done[{len(insts)}]));")
            insts.append((tag, g, v))
    top = BUILD / f"{bid}.v"
    top.write_text(
        "`timescale 1ns/1ps\nmodule top;\n"
        f"    wire [{len(insts) - 1}:0] done;\n" + "\n".join(lines) +
        "\n    initial begin\n        wait (&done);\n        $finish;\n    end\nendmodule\n")
    vvp = BUILD / f"{bid}.vvp"
    files = [str(ROOT / "rtl" / f) for f in COMMON_RTL + RTL_FILES[block]]
    files += [str(ROOT / "tb" / "tb_harness.v"), str(ROOT / "tb" / f"tb_{block}.v"), str(top)]
    c = subprocess.run(["iverilog", "-g2005", "-I", str(ROOT / "tb"), "-s", "top", "-o", str(vvp)] + files,
                       capture_output=True, text=True)
    if c.returncode != 0:
        return [(describe(g, v), False, 0, "compile error:\n" + c.stdout + c.stderr) for _, g, v in insts]
    r = subprocess.run(["vvp", "-n", str(vvp)], capture_output=True, text=True, cwd=ROOT)
    out = r.stdout + r.stderr
    res = {m.group(2): (m.group(1) == "PASS", int(m.group(3)))
           for m in re.finditer(r"RESULT (PASS|FAIL) (\S+) vectors=(\d+)", out)}
    records = []
    for tag, g, v in insts:
        ok, nv = res.get(tag, (False, 0))
        ok = ok and nv == g["nvec"]
        msg = "" if ok else "\n".join(l for l in out.splitlines() if tag + ":" in l or l.startswith("    ")
                                      or f" {tag} " in l)[:1500]
        records.append((describe(g, v), ok, nv if ok else 0, msg))
    if all(rec[1] for rec in records):
        for f in BUILD.glob(f"{bid}*"):
            f.unlink()
    return records


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--quick", action="store_true", help="short subset (under a minute)")
    ap.add_argument("-k", action="append", default=[], metavar="BLOCK", help="only this block (repeatable)")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2, help="parallel simulations")
    ap.add_argument("--seed", type=int, default=1, help="base seed of the random vectors")
    ap.add_argument("--list", action="store_true", help="print the plan and exit")
    ap.add_argument("-v", action="store_true", help="print every configuration")
    a = ap.parse_args()
    for k in a.k:
        if k not in BLOCKS:
            ap.error(f"unknown block {k}; choose from {', '.join(BLOCKS)}")

    groups = [g for g in build_plan(a.quick) if not a.k or g["block"] in a.k]
    batches = make_batches(groups)
    if a.list:
        for g in groups:
            for v in g["variants"]:
                print(describe(g, v) + (f"  ({g['note']})" if "note" in g else ""))
        ninst = sum(len(g["variants"]) for g in groups)
        nvec = sum(g["nvec"] * len(g["variants"]) for g in groups)
        print(f"{ninst} configurations, {nvec:,} vectors, {len(batches)} simulations")
        return 0

    t0 = time.time()
    stats = {b: [0, 0, 0, 0] for b in BLOCKS}       # configs, passed, vectors, exhaustive configs
    failures = []
    batches.sort(key=lambda b: -b["cost"])           # long simulations first
    with cf.ProcessPoolExecutor(max_workers=max(1, a.j)) as ex:
        futs = {ex.submit(run_batch, b, a.seed): b for b in batches}
        for fut in cf.as_completed(futs):
            b = futs[fut]
            for desc, ok, nv, msg in fut.result():
                s = stats[b["block"]]
                s[0] += 1
                s[1] += ok
                s[2] += nv
                s[3] += "[exhaustive" in desc
                if a.v or not ok:
                    print(f"[{'PASS' if ok else 'FAIL'}] {desc}")
                if not ok:
                    failures.append(desc)
                    print(msg)
    print(f"{'block':<22}{'configurations':>15}{'exhaustive':>12}{'passed':>9}{'vectors checked':>18}")
    tot = [0, 0, 0, 0]
    for blk in BLOCKS:
        s = stats[blk]
        if s[0]:
            print(f"{blk:<22}{s[0]:>15}{s[3]:>12}{s[1]:>9}{s[2]:>18,}")
        tot = [x + y for x, y in zip(tot, s)]
    print(f"{'total':<22}{tot[0]:>15}{tot[3]:>12}{tot[1]:>9}{tot[2]:>18,}")
    print(f"{tot[1]}/{tot[0]} configurations passed, {tot[2]:,} vectors checked, "
          f"{len(batches)} simulations, {time.time() - t0:.0f} s")
    if failures:
        print(f"{len(failures)} FAILED")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())

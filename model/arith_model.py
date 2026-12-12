"""Bit-exact golden models of the blocks in rtl/.

Every function takes and returns plain Python integers. Vectors are unsigned bit
patterns: a signed operand of W bits is passed as its two's complement pattern in
0 .. 2**W - 1. The `*_latency` functions give the number of enabled clock cycles
from an accepted input to its output, for the same parameters as the RTL.
"""
from __future__ import annotations


def clog2(n: int) -> int:
    """Same as Verilog $clog2: number of bits needed to count n items."""
    return (n - 1).bit_length() if n > 1 else 0


def mask(w: int) -> int:
    return (1 << w) - 1


def to_signed(x: int, w: int) -> int:
    """Read the W-bit pattern x as a two's complement number."""
    return x - (1 << w) if (x >> (w - 1)) & 1 else x


def bit_reverse(x: int, w: int) -> int:
    r = 0
    for i in range(w):
        r |= ((x >> i) & 1) << (w - 1 - i)
    return r


# ----------------------------------------------------------------------------
# Pipeline bookkeeping shared by the tree-shaped blocks
# ----------------------------------------------------------------------------
def tree_regs(levels: int, spr: int) -> int:
    """Registers inside a tree of `levels` levels: one after every `spr`-th level,
    except after the last level (that one is the output register)."""
    return (levels - 1) // spr if (spr > 0 and levels > 1) else 0


def stage_regs(stages: int, spr: int) -> int:
    """Registers inside a compressor tree of `stages` reduction stages: one after
    every `spr`-th stage, the last stage included (the final adder follows it)."""
    return stages // spr if spr > 0 else 0


# ----------------------------------------------------------------------------
# Bit-scan family: priority_encoder, onehot_to_bin, find_first_set, lzc, tzc
# ----------------------------------------------------------------------------
def idx_width(width: int) -> int:
    return max(1, clog2(width))


def priority_encoder(x: int, width: int, msb_first: int = 0):
    """(index, any). Index of the first set bit, 0 when no bit is set."""
    x &= mask(width)
    if x == 0:
        return 0, 0
    if msb_first:
        return x.bit_length() - 1, 1
    return (x & -x).bit_length() - 1, 1


def onehot_to_bin(x: int, width: int):
    """(bin, any). OR of the indices of all set bits: the index for one-hot input."""
    x &= mask(width)
    idx = 0
    for i in range(width):
        if (x >> i) & 1:
            idx |= i
    return idx, int(x != 0)


def find_first_set(x: int, width: int, msb_first: int = 0):
    """(index, onehot, any)."""
    idx, found = priority_encoder(x, width, msb_first)
    return idx, (1 << idx) if found else 0, found


def lzc(x: int, width: int):
    """(count, all_zero). Leading zeros, `width` when x is zero."""
    x &= mask(width)
    return width - x.bit_length(), int(x == 0)


def tzc(x: int, width: int):
    """(count, all_zero). Trailing zeros, `width` when x is zero."""
    x &= mask(width)
    if x == 0:
        return width, 1
    return (x & -x).bit_length() - 1, 0


def scan_latency(width: int, spr: int, out_reg: int) -> int:
    return tree_regs(clog2(width), spr) + (1 if out_reg else 0)


# ----------------------------------------------------------------------------
# Barrel shifter
# ----------------------------------------------------------------------------
def default_shift_w(width: int) -> int:
    return clog2(width) if width > 1 else 1


def barrel_shift(x: int, shamt: int, width: int, right: int, arith: int,
                 direction: int = 2, sticky: int = 1):
    """(data, sticky). `direction`: 0 left only, 1 right only, 2 selected by
    `right`. The sticky bit is the OR of every bit shifted out. Shift amounts of
    `width` or more shift everything out."""
    x &= mask(width)
    is_right = right if direction == 2 else direction
    s = min(shamt, width)
    if is_right:
        fill = arith & (x >> (width - 1)) & 1
        data = x >> s
        if fill:
            data |= mask(width) & ~mask(width - s)
        lost = x & mask(s)
    else:
        data = (x << s) & mask(width)
        lost = x >> (width - s)
    return data, int(bool(sticky) and lost != 0)


def barrel_latency(shift_w: int, spr: int, out_reg: int) -> int:
    return tree_regs(shift_w, spr) + (1 if out_reg else 0)


# ----------------------------------------------------------------------------
# Dadda column reduction (structure shared by popcount and csa_tree)
# ----------------------------------------------------------------------------
def dadda_stages(max_height: int) -> int:
    """Reduction stages needed to bring a bit heap of this height down to 2."""
    s, d = 0, 2
    while d < max_height:
        d = d * 3 // 2
        s += 1
    return s


def dadda_target(stages: int, stage: int) -> int:
    """Column height allowed after `stage` (1-based) of `stages`."""
    d = 2
    for _ in range(stages - stage):
        d = d * 3 // 2
    return d


def heap_heights(n: int, w: int, ow: int, signed: int):
    """Initial column heights of the bit heap for n operands of w bits."""
    h = []
    for c in range(ow):
        k = ((-n) >> (c - w + 1)) & 1 if (signed and c >= w - 1) else 0
        h.append((n if c < w else 0) + k)
    return h


def dadda_schedule(heights):
    """Per stage: (heights before, full adders per column, half adders per
    column). Ends with the final heights (all 2 or less). Same rule as
    rtl/dadda_tree.v. Raises if a column does not hold enough bits for its adders."""
    h = list(heights)
    stages = dadda_stages(max(h) if h else 0)
    plan = []
    for t in range(1, stages + 1):
        d = dadda_target(stages, t)
        nfa, nha, new = [], [], []
        cin = 0
        for c, hc in enumerate(h):
            he = hc + cin
            r = he - d if he > d else 0
            fa, ha = r // 2, r % 2
            if 3 * fa + 2 * ha > hc:
                raise ValueError(f"stage {t} column {c}: {fa} FA + {ha} HA need more than {hc} bits")
            nfa.append(fa)
            nha.append(ha)
            new.append(he - 2 * fa - ha)
            cin = fa + ha
        plan.append((h, nfa, nha))
        h = new
    if any(x > 2 for x in h):
        raise ValueError("reduction did not reach height 2")
    return plan, h


def dadda_reduce(columns):
    """Run the reduction on real bits. `columns[c]` is the list of bits of weight
    2**c. Returns (row0, row1) as integers; carries out of the top column are
    dropped, as in the RTL. Slot order matches rtl/dadda_tree.v."""
    cols = [list(c) for c in columns]
    plan, _ = dadda_schedule([len(c) for c in cols])
    ow = len(cols)
    for _, nfa, nha in plan:
        new = [[] for _ in range(ow)]
        carries = [[] for _ in range(ow + 1)]
        for c in range(ow):
            bits = cols[c]
            fa, ha = nfa[c], nha[c]
            sums = []
            for k in range(fa):
                a, b, ci = bits[3 * k:3 * k + 3]
                sums.append(a ^ b ^ ci)
                carries[c + 1].append((a & b) | (a & ci) | (b & ci))
            if ha:
                a, b = bits[3 * fa:3 * fa + 2]
                sums.append(a ^ b)
                carries[c + 1].append(a & b)
            new[c] = bits[3 * fa + 2 * ha:] + sums
        for c in range(ow):
            new[c] += carries[c]
        cols = new
    row0 = sum(c[0] << i for i, c in enumerate(cols) if len(c) > 0)
    row1 = sum(c[1] << i for i, c in enumerate(cols) if len(c) > 1)
    return row0, row1


def heap_columns(ops, w: int, ow: int, signed: int):
    """Bit heap of rtl/dadda_tree.v for the operand list `ops` (bit patterns)."""
    n = len(ops)
    cols = []
    for c in range(ow):
        col = []
        if c < w:
            for x in ops:
                b = (x >> c) & 1
                col.append(b ^ 1 if (signed and c == w - 1) else b)
        if signed and c >= w - 1 and ((-n) >> (c - w + 1)) & 1:
            col.append(1)
        cols.append(col)
    return cols


def adder_counts(heights):
    """(full adders, half adders) used by the whole reduction."""
    plan, _ = dadda_schedule(heights)
    return sum(sum(p[1]) for p in plan), sum(sum(p[2]) for p in plan)


# ----------------------------------------------------------------------------
# Population count
# ----------------------------------------------------------------------------
def popcount(x: int, width: int) -> int:
    return bin(x & mask(width)).count("1")


def popcount_latency(width: int, spr: int, out_reg: int) -> int:
    return stage_regs(dadda_stages(width), spr) + (1 if out_reg else 0)


# ----------------------------------------------------------------------------
# Multi-operand adders
# ----------------------------------------------------------------------------
def sum_width(n: int, w: int) -> int:
    return w + clog2(n)


def multi_add(ops, w: int, signed: int) -> int:
    """Sum of the operands as a bit pattern of sum_width(len(ops), w) bits."""
    ow = sum_width(len(ops), w)
    total = sum(to_signed(x, w) if signed else x for x in ops)
    return total & mask(ow)


def comp42_levels(n: int) -> int:
    """Levels of the row-wise 4:2 compressor tree for n operands."""
    lv = 0
    while n > 2:
        n = 2 * (n // 4) + (2 if n % 4 == 3 else n % 4)
        lv += 1
    return lv


def csa_stages(n: int, w: int, signed: int, compressor: int = 32) -> int:
    if compressor == 42:
        return comp42_levels(n)
    return dadda_stages(max(heap_heights(n, w, sum_width(n, w), signed)))


def csa_latency(n: int, w: int, signed: int, compressor: int, spr: int, out_reg: int) -> int:
    return stage_regs(csa_stages(n, w, signed, compressor), spr) + (1 if out_reg else 0)


def adder_tree_latency(n: int, spr: int, out_reg: int) -> int:
    return tree_regs(clog2(n), spr) + (1 if out_reg else 0)


# ----------------------------------------------------------------------------
# Pipelined adder and multiplier
# ----------------------------------------------------------------------------
def add(a: int, b: int, cin: int, width: int):
    """(sum, carry out)."""
    t = (a & mask(width)) + (b & mask(width)) + (cin & 1)
    return t & mask(width), t >> width


def segment_bounds(width: int, stages: int):
    """Bit ranges [lo, hi) of the carry-chain segments of pipelined_adder."""
    return [((k * width) // stages, ((k + 1) * width) // stages) for k in range(stages)]


def multiply(a: int, b: int, wa: int, wb: int, signed: int) -> int:
    """Product as a bit pattern of wa + wb bits."""
    if signed:
        a, b = to_signed(a, wa), to_signed(b, wb)
    return (a * b) & mask(wa + wb)


# ----------------------------------------------------------------------------
# Minimum / maximum tree
# ----------------------------------------------------------------------------
def min_max(ops, w: int, signed: int, find_max: int):
    """(value, index). Ties go to the lowest index."""
    key = [to_signed(x, w) if signed else x for x in ops]
    best = 0
    for i in range(1, len(ops)):
        if (key[i] > key[best]) if find_max else (key[i] < key[best]):
            best = i
    return ops[best], best


def min_max_latency(n: int, spr: int, out_reg: int) -> int:
    return tree_regs(clog2(n), spr) + (1 if out_reg else 0)


# ----------------------------------------------------------------------------
# Round to nearest, ties to even
# ----------------------------------------------------------------------------
def round_rne(x: int, guard: int, rnd: int, sticky: int, width: int):
    """(data, carry, inexact). x is the kept part; guard, round and sticky are the
    two bits below it and the OR of everything below those."""
    x &= mask(width)
    inc = guard & (rnd | sticky | (x & 1))
    t = x + inc
    return t & mask(width), t >> width, int(bool(guard | rnd | sticky))

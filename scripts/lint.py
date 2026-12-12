#!/usr/bin/env python3
"""Lint every block with Verilator (-Wall) over a set of parameter corners.

    python scripts/lint.py

Each block is linted with its default parameters, with corner values (minimum
sizes, non-power-of-two sizes, every mode), and with each configuration listed in
ppa/configs.txt. Exits non-zero on any warning or error.
"""
import os
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
RTL = sorted(str(p.relative_to(ROOT).as_posix()) for p in (ROOT / "rtl").glob("*.v"))

CASES = {
    "delay_line": [{}, {"WIDTH": 5, "DEPTH": 0}, {"WIDTH": 3, "DEPTH": 4}],
    "valid_pipe": [{}, {"DEPTH": 0}, {"DEPTH": 3}],
    "enc_tree": [{}, {"WIDTH": 1}, {"WIDTH": 11, "MSB_FIRST": 1, "STAGES_PER_REG": 1},
                 {"WIDTH": 53, "ONEHOT": 1, "STAGES_PER_REG": 2}],
    "priority_encoder": [{}, {"WIDTH": 1, "OUT_REG": 0}, {"WIDTH": 2}, {"WIDTH": 3, "MSB_FIRST": 1},
                         {"WIDTH": 53, "MSB_FIRST": 1, "STAGES_PER_REG": 2},
                         {"WIDTH": 64, "STAGES_PER_REG": 1}],
    "onehot_to_bin": [{}, {"WIDTH": 1, "OUT_REG": 0}, {"WIDTH": 24, "STAGES_PER_REG": 1}],
    "find_first_set": [{}, {"WIDTH": 1, "OUT_REG": 0}, {"WIDTH": 2, "MSB_FIRST": 1},
                       {"WIDTH": 53, "MSB_FIRST": 1, "STAGES_PER_REG": 2}],
    "lzc": [{}, {"WIDTH": 1, "OUT_REG": 0}, {"WIDTH": 2}, {"WIDTH": 7, "STAGES_PER_REG": 1},
            {"WIDTH": 53, "STAGES_PER_REG": 2}, {"WIDTH": 64, "STAGES_PER_REG": 3}],
    "tzc": [{}, {"WIDTH": 1, "OUT_REG": 0}, {"WIDTH": 11, "STAGES_PER_REG": 1}, {"WIDTH": 64}],
    "barrel_shifter": [{}, {"WIDTH": 1, "OUT_REG": 0}, {"WIDTH": 2, "DIR": 0},
                       {"WIDTH": 5, "DIR": 1, "STICKY": 0, "STAGES_PER_REG": 1},
                       {"WIDTH": 53, "SHIFT_W": 7, "STAGES_PER_REG": 2},
                       {"WIDTH": 64, "DIR": 0, "STICKY": 0, "STAGES_PER_REG": 3}],
    "dadda_tree": [{}, {"N": 1, "W": 1, "OW": 1}, {"N": 2, "W": 3, "OW": 4},
                   {"N": 7, "W": 5, "OW": 8, "SIGNED": 1, "STAGES_PER_REG": 1}],
    "comp42_tree": [{}, {"N": 1, "W": 1, "OW": 1}, {"N": 2, "W": 3, "OW": 4},
                    {"N": 7, "W": 5, "OW": 8, "SIGNED": 1, "STAGES_PER_REG": 1},
                    {"N": 9, "W": 4, "OW": 8}],
    "popcount": [{}, {"WIDTH": 1, "OUT_REG": 0}, {"WIDTH": 2}, {"WIDTH": 3}, {"WIDTH": 7},
                 {"WIDTH": 53, "STAGES_PER_REG": 2}, {"WIDTH": 64, "STAGES_PER_REG": 1}],
    "csa_tree": [{}, {"N": 1, "WIDTH": 1, "OUT_REG": 0}, {"N": 2, "WIDTH": 8, "SIGNED": 1},
                 {"N": 3, "WIDTH": 1, "SIGNED": 1}, {"N": 5, "WIDTH": 11, "SIGNED": 1, "STAGES_PER_REG": 1},
                 {"N": 7, "WIDTH": 24, "COMPRESSOR": 42, "SIGNED": 1, "STAGES_PER_REG": 1},
                 {"N": 16, "WIDTH": 16, "COMPRESSOR": 42}, {"N": 1, "WIDTH": 4, "COMPRESSOR": 42}],
    "adder_tree": [{}, {"N": 1, "WIDTH": 1, "OUT_REG": 0}, {"N": 2, "WIDTH": 8, "SIGNED": 1},
                   {"N": 5, "WIDTH": 11, "SIGNED": 1, "STAGES_PER_REG": 1},
                   {"N": 13, "WIDTH": 24, "STAGES_PER_REG": 2}],
    "pipelined_adder": [{}, {"WIDTH": 1, "STAGES": 1}, {"WIDTH": 5, "STAGES": 5},
                        {"WIDTH": 53, "STAGES": 3}, {"WIDTH": 64, "STAGES": 1}],
    "pipelined_multiplier": [{}, {"WIDTH_A": 1, "WIDTH_B": 1, "LATENCY": 0},
                             {"WIDTH_A": 8, "WIDTH_B": 3, "SIGNED": 0, "LATENCY": 1, "USE_DSP": 0},
                             {"WIDTH_A": 24, "WIDTH_B": 17, "SIGNED": 0, "LATENCY": 2},
                             {"WIDTH_A": 53, "WIDTH_B": 53, "SIGNED": 0, "LATENCY": 6, "USE_DSP": 0}],
    "min_max_tree": [{}, {"N": 1, "WIDTH": 1, "OUT_REG": 0}, {"N": 2, "WIDTH": 1, "SIGNED": 1},
                     {"N": 5, "WIDTH": 11, "SIGNED": 1, "MAX": 1, "STAGES_PER_REG": 1},
                     {"N": 13, "WIDTH": 24, "MAX": 1, "STAGES_PER_REG": 2}],
    "round_rne": [{}, {"WIDTH": 1, "OUT_REG": 0}, {"WIDTH": 53}],
}


def ppa_cases():
    for line in (ROOT / "ppa" / "configs.txt").read_text().splitlines():
        parts = line.split()
        if not parts or parts[0].startswith("#"):
            continue
        params = {}
        if len(parts) > 3 and parts[3] != "-":
            params = dict(kv.split("=") for kv in parts[3].split(","))
        yield parts[1], params


def find_verilator():
    """(executable, environment). On Windows the `verilator` launcher is a Perl
    script, so call the binary directly and tell it where its files are."""
    env = dict(os.environ)
    exe = shutil.which("verilator")
    if os.name == "nt":
        exe = shutil.which("verilator_bin") or exe
        if exe and "VERILATOR_ROOT" not in env:
            env["VERILATOR_ROOT"] = str(pathlib.Path(exe).resolve().parents[1] / "share" / "verilator")
    if not exe:
        sys.exit("verilator not found on PATH")
    return exe, env


def main():
    exe, env = find_verilator()
    cases = [(top, p) for top, plist in CASES.items() for p in plist]
    if (ROOT / "ppa" / "configs.txt").exists():
        cases += list(ppa_cases())
    bad = 0
    for top, params in cases:
        cmd = [exe, "--lint-only", "-Wall", "--top-module", top]
        cmd += [f"-G{k}={v}" for k, v in params.items()] + RTL
        r = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True, text=True)
        msg = "\n".join(l for l in (r.stdout + r.stderr).splitlines() if not l.startswith("- "))
        if r.returncode != 0 or msg.strip():
            bad += 1
            print(f"[FAIL] {top} {params}\n{msg}")
    print(f"lint: {len(cases) - bad}/{len(cases)} parameter sets clean ({len(CASES)} modules)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Source-bound CPU14 cache-bank admission and retained-request qualification.

The reusable executor only builds/runs RTL and checks receipts. The independent
cache transaction, address/port, value and generation oracles are SystemVerilog.
"""
import importlib.util
import itertools
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("cpu14_cache_executor", ROOT / "tools/cpu14-wave3.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
runner.BUILD = ROOT / "build/cpu14-banked-cache"
runner.MANIFEST = ROOT / "cores/cpu14/verification/banked-cache-sources.json"
runner.EVIDENCE = ROOT / "cores/cpu14/verification/evidence/banked-cache/report.json"
runner.DRIVER = Path(__file__).resolve()
original_lint = runner.lint_command
original_observations = runner.observations


def lint_command(profile, tool):
    # Standalone packages expose constants used only by a complete CPU. No DUT
    # signal/width/latch/multidriver warning is suppressed in this leaf gate.
    return original_lint(profile, tool) + ["-Wno-UNUSEDPARAM"]


def observations(text, run, tier):
    values = original_observations(text, run, tier)
    if run.get("fatal_id"):
        return values
    banks, ports = tier["parameters"]["DATA_BANKS"], tier["parameters"]["DATA_PORTS"]
    expected = set(itertools.product(range(banks), range(1 if banks == 1 else 2), range(2), range(3), range(2)))
    cells = set()
    for line in text.splitlines():
        if not line.startswith("CPU14_BANK_CELL "):
            continue
        match = re.fullmatch(r"CPU14_BANK_CELL bank=(\d+) relation=(\d+) kind=(\d+) outcome=(\d+) wait=(\d+) denied=(\d+) checks=(\d+)", line)
        runner.require(match is not None, "Malformed bank product witness")
        fields = tuple(map(int, match.groups()))
        cell = fields[:5]
        runner.require(cell in expected and cell not in cells and fields[6] > 0, "Duplicate or undeclared cache-bank witness")
        deny = int(cell[1] == 0 and cell[2] == 0 and cell[3] == 0 and ports == 1)
        runner.require(fields[5] == deny, "Bank witness contradicts address/port domain")
        cells.add(cell)
    runner.require(cells == expected, "Incomplete actual cache-bank interaction product")
    ordered_holds = set()
    for line in text.splitlines():
        if not line.startswith("CPU14_CACHE_ORDER_CELL "):
            continue
        match = re.fullmatch(r"CPU14_CACHE_ORDER_CELL hold=(\d+) writes=(\d+) reads=(\d+) hit=(\d+) checks=(\d+)", line)
        runner.require(match is not None, "Malformed pending-store ordering witness")
        hold, writes, reads, hit, checks = map(int, match.groups())
        runner.require(hold in (1, 8) and hold not in ordered_holds and
                       (writes, reads, hit) == (1, 2, 1) and checks > 0,
                       "Changed or duplicate pending-store ordering witness")
        ordered_holds.add(hold)
    runner.require(ordered_holds == {1, 8}, "Missing held-response store-before-read ordering case")
    runner.require("CPU14_CACHE_PASS " in text, "Inherited cache campaign did not finish")
    return values


runner.lint_command = lint_command
runner.observations = observations

if __name__ == "__main__":
    try:
        runner.main()
    except (runner.Failure, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print("FAIL CPU14 cache-bank qualification: " + str(error), flush=True)
        raise SystemExit(1)

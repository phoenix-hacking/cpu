#!/usr/bin/env python3
"""Execute the original coherent two-hart checks on the CPU15 policy core."""
import argparse
from collections import Counter
import importlib.util
import os
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
THIS = Path(__file__).resolve()
BASE = ROOT / "cores/cpu15/verification/inherited-platform"
spec = importlib.util.spec_from_file_location("inherited14", ROOT / "tools/cpu14-inherited.py")
native = importlib.util.module_from_spec(spec)
spec.loader.exec_module(native)
native.BUILD = ROOT / "build/cpu15-inherited-platform"
TIERS = ("smp", "soc")
OLD = "cores/cpu14/verification/inherited/adapters/cpu13_core.sv"


def inventory():
    inherited, original = native.manifest()
    # The production CPU15 dependency order is already exercised by the
    # published policy-core campaign. Reuse only its RTL source list here.
    qualified = native.read(ROOT / "cores/cpu15/verification/policy-uvm/sources.json")
    rtl = [p for p in qualified["builds"]["uvm-6"]["sources"]
           if p.startswith("cores/cpu15/rtl/") and "/rtl/" in p]
    if len(rtl) != len(set(rtl)) or not rtl[-1].endswith("/cpu15_policy_core.sv"):
        raise ValueError("Unexpected published policy-core dependency list")
    configs = {}
    for tier in TIERS:
        cfg = dict(inherited["tiers"][tier])
        paths = cfg["sources"].copy()
        index = paths.index(OLD)
        paths[index:index + 1] = [*rtl, native.rel(BASE / "cpu13_core.sv")]
        cfg["sources"] = paths
        cfg["mapped_actual_path"] = "cpu15_policy_core"
        cfg["mapping_runner_sha256"] = native.sha(THIS)
        cfg["profile_instances"] = 2
        configs[tier] = cfg
    runs = [r for r in inherited["runs"] + inherited["adapter_controls"] if r["tier"] in configs]
    groups = Counter((r["tier"], r["profile"], native.is_negative(r)) for r in runs)
    expected = {(t, p, b): (3 if b else 24) for t in TIERS for p in range(4) for b in (True, False)}
    if groups != expected or len({r["name"] for r in runs}) != 216:
        raise ValueError("Original two-hart tier/profile/outcome product changed")
    return dict(tiers=configs), original, runs


def validate_log(original, run, log, status, instances):
    observations = native.oracle.validate_log(original, run["origin_contract"], log, status)
    markers = re.findall(r"^CPU15_INHERITED_PLATFORM_PROFILE profile=([0-3]) width=(\d+) hart=(\d+)$", log, re.M)
    expected = [(str(run["profile"]), "6", str(h)) for h in range(2)]
    if sorted(markers) != expected or instances != 2:
        raise ValueError("Expected two distinct actual six-wide CPU15 policy harts")
    return observations


native.validate_log = validate_log


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("inventory", "run", "validate"))
    parser.add_argument("--tier", nargs="+", choices=TIERS)
    parser.add_argument("--profile", type=int, choices=range(4))
    parser.add_argument("--jobs", type=int, default=int(os.environ.get("JOBS", "2")))
    parser.add_argument("--verilator", default=str(ROOT / ".tools/python/verilator/bin/verilator"))
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("jobs must be positive")
    args.keep_generated = False
    data, original, runs = inventory()
    selected = [r for r in runs if (args.tier is None or r["tier"] in args.tier)
                and (args.profile is None or r["profile"] == args.profile)]
    if args.action == "inventory":
        for run in selected:
            print(run["name"], "exact-negative" if native.is_negative(run) else "positive")
        return
    builds = {}
    records = []
    for run in selected:
        tier = run["tier"]
        config = data["tiers"][tier]
        if tier not in builds:
            if args.action == "run":
                native.build(config, args)
            builds[tier] = native.check_build(config)
        if args.action == "run":
            native.run_one(data, original, run, config, builds[tier], resume=True)
        records.append(native.validate_one(data, original, run, config, builds[tier]))
    print(f"CPU15_INHERITED_PLATFORM_{args.action.upper()}_PASS"
          f" outcomes={len(records)} positives={sum(r['result'] == 'pass' for r in records)}"
          f" exact_negatives={sum(r['result'] == 'expected_failure' for r in records)}"
          " scope=two-hart-disabled-speculation stage_graduation=open")


if __name__ == "__main__":
    try:
        main()
    except (native.EvidenceError, ValueError, KeyError, OSError) as exc:
        sys.exit(f"CPU15_INHERITED_PLATFORM_REJECT: {exc}")

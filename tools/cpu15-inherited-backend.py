#!/usr/bin/env python3
"""Run or revalidate the original isolated backend fixtures on CPU15 policy RTL."""
import argparse
from collections import Counter
import importlib.util
import os
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
THIS = Path(__file__).resolve()
BASE = ROOT / "cores/cpu15/verification/inherited-backend"
spec = importlib.util.spec_from_file_location("inherited14", ROOT / "tools/cpu14-inherited.py")
native = importlib.util.module_from_spec(spec)
spec.loader.exec_module(native)
native.BUILD = ROOT / "build/cpu15-inherited-backend"
TIERS = ("backend-matrix", "fusion-backend", "unit")
NEW = (
    "integrated/cpu15_integration_pkg.sv",
    "cpu15_value_predictor.sv",
    "cpu15_value_tracker.sv",
    "runahead_integrated/cpu15_runahead_operand_fabric.sv",
    "policy_integrated/cpu15_policy_prediction_control.sv",
    "policy_integrated/cpu15_policy_backend.sv",
)
OLD = "cores/cpu14/verification/inherited/adapters/cpu13_backend.sv"


def inventory():
    source, original = native.manifest()
    configs = {}
    for tier in TIERS:
        config = dict(source["tiers"][tier])
        paths = config["sources"].copy()
        paths.remove("cores/cpu14/rtl/cpu14_qualified_backend.sv")
        index = paths.index(OLD)
        paths[index:index + 1] = [
            *(f"cores/cpu15/rtl/{name}" for name in NEW),
            native.rel(BASE / "cpu13_backend.sv"),
        ]
        config["sources"] = paths
        config["mapped_actual_path"] = "cpu15_policy_backend"
        config["mapping_runner_sha256"] = native.sha(THIS)
        config["profile_instances"] = 1
        configs[tier] = config
    runs = [r for r in source["runs"] if r["tier"] in configs]
    if len(runs) != 32 or len({r["name"] for r in runs}) != 32:
        raise ValueError("Wrong inventory of original backend contracts")
    groups = Counter((r["tier"], r["profile"], native.is_negative(r)) for r in runs)
    expected = {(t, p, False): 2 for t in TIERS for p in range(4)}
    expected.update({("unit", p, True): 2 for p in range(4)})
    if groups != expected:
        raise ValueError("Original backend tier/profile/outcome product changed")
    return dict(tiers=configs), original, runs


def validate_log(original, run, log, status, instances):
    observations = native.oracle.validate_log(original, run["origin_contract"], log, status)
    markers = re.findall(r"^CPU15_INHERITED_BACKEND_PROFILE profile=([0-3]) width=(\d+)$", log, re.M)
    if markers != [(str(run["profile"]), "4")] or instances != 1:
        raise ValueError("Missing or mismatched actual CPU15 backend observation")
    return observations


native.validate_log = validate_log


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("inventory", "run", "validate"))
    parser.add_argument("--tier", nargs="+", choices=TIERS)
    parser.add_argument("--jobs", type=int, default=int(os.environ.get("JOBS", "2")))
    parser.add_argument("--verilator", default=str(ROOT / ".tools/python/verilator/bin/verilator"))
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("jobs must be positive")
    args.keep_generated = False
    data, original, runs = inventory()
    selected = [r for r in runs if args.tier is None or r["tier"] in args.tier]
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
    print(f"CPU15_INHERITED_BACKEND_{args.action.upper()}_PASS"
          f" outcomes={len(records)} positives={sum(r['result'] == 'pass' for r in records)}"
          f" exact_negatives={sum(r['result'] == 'expected_failure' for r in records)}"
          " scope=backend-only stage_graduation=open")


if __name__ == "__main__":
    try:
        main()
    except (native.EvidenceError, ValueError, KeyError, OSError) as exc:
        sys.exit(f"CPU15_INHERITED_BACKEND_REJECT: {exc}")

#!/usr/bin/env python3
"""Qualify the native single-hart CPU14 fixtures against CPU15 policy RTL."""
import argparse
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
import importlib.util
import os
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
THIS = Path(__file__).resolve()
BASE = ROOT / "cores/cpu15/verification/inherited-core"


def import_tool(key, filename):
    spec = importlib.util.spec_from_file_location(key, ROOT / "tools" / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


native = import_tool("inherited14", "cpu14-inherited.py")
archive = import_tool("inherited_archive", "cpu15-inherited-evidence.py")
native.BUILD = ROOT / "build/cpu15-inherited-core"
OLD_ADAPTER = "cores/cpu14/verification/inherited/adapters/cpu13_core.sv"
NEW_ADAPTER = "cores/cpu15/verification/inherited-platform/cpu13_core.sv"
COUNTS = {"capacity": (8, 0), "context": (8, 4), "decode-ablation": (8, 4),
          "fast": (64, 0), "inherited": (64, 0),
          **{f"ablation-ftq{f}-pf{p}": (32, 0) for f in (2, 8) for p in (0, 1)}}
TIERS = tuple(COUNTS)


def inventory():
    before, original = native.manifest()
    qualified = native.read(ROOT / "cores/cpu15/verification/policy-uvm/sources.json")
    rtl = [p for p in qualified["builds"]["uvm-6"]["sources"] if p.startswith("cores/cpu15/rtl/")]
    if len(set(rtl)) != len(rtl) or not rtl[-1].endswith("/cpu15_policy_core.sv"):
        raise ValueError("Unexpected CPU15 policy RTL list")
    configs = {}
    for tier in TIERS:
        cfg = dict(native.normalized_config(before, tier))
        paths = cfg["sources"].copy()
        index = paths.index(OLD_ADAPTER)
        paths[index:index + 1] = [*rtl, NEW_ADAPTER]
        cfg.update(sources=paths, mapped_actual_path="cpu15_policy_core",
                   mapping_runner_sha256=native.sha(THIS), profile_instances=1)
        configs[tier] = cfg
    if configs["fast"] != configs["inherited"]:
        raise ValueError("Shared full-core binary has incompatible configurations")
    runs = [r for r in before["runs"] if r["tier"] in configs]
    actual = Counter((r["tier"], r["profile"], native.is_negative(r)) for r in runs)
    expected = {(t, p, b): count // 4
                for t, values in COUNTS.items()
                for b, count in ((False, values[0]), (True, values[1])) if count
                for p in range(4)}
    if actual != expected or len({r["name"] for r in runs}) != len(runs):
        raise ValueError("Native full-core requirement or profile inventory changed")
    return dict(tiers=configs), original, runs


def validate_log(original, run, log, status, instances):
    obs = native.oracle.validate_log(original, run["origin_contract"], log, status)
    markers = re.findall(r"^CPU15_INHERITED_PLATFORM_PROFILE profile=([0-3]) width=(\d+) hart=(\d+)$", log, re.M)
    if markers != [(str(run["profile"]), "6", "0")] or instances != 1:
        raise ValueError("Missing actual CPU15 policy-core profile witness")
    return obs


native.validate_log = validate_log
JOB = {}


def execute_one(run):
    d, o, builds = JOB["data"], JOB["original"], JOB["builds"]
    cfg = d["tiers"][run["tier"]]
    build = builds[cfg["build_group"]]
    native.run_one(d, o, run, cfg, build, resume=False)
    return native.validate_one(d, o, run, cfg, build)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("inventory", "build", "run", "validate", "publish", "validate-archive"))
    parser.add_argument("--tier", nargs="+", choices=TIERS)
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--workers", type=int, default=2)
    parser.add_argument("--verilator", default=str(ROOT / ".tools/python/verilator/bin/verilator"))
    args = parser.parse_args()
    if min(args.jobs, args.workers) < 1:
        parser.error("jobs and workers must be positive")
    args.keep_generated = False
    d, o, runs = inventory()
    tiers = args.tier or TIERS
    selected = [r for r in runs if r["tier"] in tiers]
    if args.action == "inventory":
        for t in tiers:
            print(t, *COUNTS[t])
        return
    if args.action in {"publish", "validate-archive"}:
        scope = sys.modules[__name__]
        for t in tiers:
            f = BASE / f"{t}-evidence.zip"
            if args.action == "publish":
                archive.publish(scope, t, f)
            else:
                archive.validate(scope, t, f)
        return
    builds = {}
    for t in tiers:
        cfg = d["tiers"][t]
        group = cfg["build_group"]
        if group not in builds:
            if args.action in {"run", "build"}:
                native.build(cfg, args)
            builds[group] = native.check_build(cfg)
    if args.action == "build":
        return
    missing, results = [], []
    for r in selected:
        cfg = d["tiers"][r["tier"]]
        record = native.BUILD / "results" / (r["name"] + ".log.run.json")
        if args.action == "run" and not record.is_file():
            missing.append(r)
        else:
            results.append(native.validate_one(d, o, r, cfg, builds[cfg["build_group"]]))
    if missing:
        print(f"CPU15_INHERITED_CORE reuse={len(results)} missing={len(missing)}", flush=True)
        JOB.update(data=d, original=o, builds=builds)
        with ProcessPoolExecutor(max_workers=args.workers) as pool:
            results.extend(pool.map(execute_one, missing))
    counts = Counter(r["result"] for r in results)
    print(f"CPU15_INHERITED_CORE_{args.action.upper()}_PASS outcomes={len(results)}"
          f" positive={counts['pass']} exact_negatives={counts['expected_failure']} stage_graduation=open")


if __name__ == "__main__":
    try:
        main()
    except (native.EvidenceError, ValueError, KeyError, OSError) as exc:
        sys.exit(f"CPU15_INHERITED_CORE_REJECT: {exc}")

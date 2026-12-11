#!/usr/bin/env python3
"""Execute the original inherited UVM contracts on CPU15 policy RTL."""
import argparse
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
import fnmatch
import importlib.util
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
THIS = Path(__file__).resolve()


def load(name, filename):
    spec = importlib.util.spec_from_file_location(name, ROOT / "tools" / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


native = load("inherited14", "cpu14-inherited.py")
recipe = load("recipe14", "cpu14-inherited-optimized.py")
native.BUILD = ROOT / "build/cpu15-inherited-uvm"
recipe.install(native)


def inventory():
    d, o = native.manifest()
    original_cfg = d["tiers"]["uvm"]
    policy_cfg = native.read(ROOT / "cores/cpu15/verification/policy-uvm/sources.json")
    rtl = [p for p in policy_cfg["builds"]["uvm-6"]["sources"] if p.startswith("cores/cpu15/rtl/")]
    if len(set(rtl)) != len(rtl) or not rtl[-1].endswith("/cpu15_policy_core.sv"):
        raise ValueError("Unexpected CPU15 policy RTL source order")
    cfg = recipe.configured(original_cfg)
    a = cfg["sources"].index("cores/cpu14/verification/inherited/adapters/cpu13_core.sv")
    cfg["sources"][a:a + 1] = [*rtl, "cores/cpu15/verification/inherited-platform/cpu13_core.sv"]
    cfg["mapped_actual_path"] = "cpu15_policy_core"
    cfg["mapping_runner_sha256"] = native.sha(THIS)
    runs = [r for r in d["runs"] + d["adapter_controls"] if r["tier"] == "uvm"]
    expected = {(p, n): 22 if n else 408 for p in range(4) for n in (False, True)}
    if Counter((r["profile"], native.is_negative(r)) for r in runs) != expected:
        raise ValueError("Inherited UVM outcome product changed")
    if len(runs) != len({r["name"] for r in runs}):
        raise ValueError("Inherited UVM outcome identity is not unique")
    return d, o, cfg, runs


def validate_log(original, run, log, status, instances):
    info = native.oracle.validate_log(original, run["origin_contract"], log, status)
    marker = re.findall(r"^CPU15_INHERITED_PLATFORM_PROFILE profile=([0-3]) width=(\d+) hart=(\d+)$", log, re.M)
    if marker != [(str(run["profile"]), "6", "0")] or instances != 1:
        raise ValueError("Original checks did not observe the declared CPU15 policy core")
    return info


native.validate_log = validate_log
JOB = {}


def execute_one(r):
    native.run_one(JOB["d"], JOB["o"], r, JOB["cfg"], JOB["build"], resume=False)
    return native.validate_one(JOB["d"], JOB["o"], r, JOB["cfg"], JOB["build"])


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=("inventory", "build", "run", "validate"))
    p.add_argument("--jobs", type=int, default=3)
    p.add_argument("--workers", type=int, default=2)
    p.add_argument("--name", action="append", default=[])
    p.add_argument("--profile", type=int, choices=range(4))
    p.add_argument("--verilator", default=str(ROOT / ".tools/python/verilator/bin/verilator"))
    p.add_argument("--uvm-home", default=str(ROOT / ".tools/uvm"))
    a = p.parse_args()
    if min(a.jobs, a.workers) < 1:
        p.error("jobs and workers must be positive")
    a.keep_generated = False
    d, o, cfg, runs = inventory()
    picked = [r for r in runs if (not a.name or any(fnmatch.fnmatchcase(r["name"], k) for k in a.name))
              and (a.profile is None or r["profile"] == a.profile)]
    if not picked:
        p.error("no declared outcome matches")
    if a.action == "inventory":
        for r in picked:
            print(r["name"], "exact-negative" if native.is_negative(r) else "positive")
        return
    if a.action in {"build", "run"}:
        native.build(cfg, a)
    build = native.check_build(cfg, a if a.action in {"build", "run"} else None)
    if a.action == "build":
        return
    if a.action == "run" and not Path(".tools/python/bin/z3").is_file():
        p.error("pinned Z3 is required for inherited UVM constraints")
    existing, missing = [], []
    for run in picked:
        path = native.BUILD / "results" / (run["name"] + ".log.run.json")
        if a.action == "run" and not path.is_file():
            missing.append(run)
        else:
            existing.append(native.validate_one(d, o, run, cfg, build))
    print(f"CPU15_INHERITED_UVM reuse={len(existing)} missing={len(missing)}", flush=True)
    if missing:
        JOB.update(d=d, o=o, cfg=cfg, build=build)
        with ProcessPoolExecutor(max_workers=a.workers) as pool:
            existing.extend(pool.map(execute_one, missing))
    counts = Counter(e["result"] for e in existing)
    print(f"CPU15_INHERITED_UVM_{a.action.upper()}_PASS outcomes={len(existing)} "
          f"positive={counts['pass']} exact_negatives={counts['expected_failure']} stage_graduation=open")


if __name__ == "__main__":
    try:
        main()
    except (native.EvidenceError, ValueError, OSError, KeyError) as exc:
        sys.exit(f"CPU15_INHERITED_UVM_REJECT: {exc}")

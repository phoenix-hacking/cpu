#!/usr/bin/env python3
"""Map the preserved wide-straddle UVM supplement to actual CPU15 policy RTL."""
import argparse
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
import importlib.util
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
THIS = Path(__file__).resolve()
BASE = ROOT / "cores/cpu15/verification/inherited-uvm-width"
spec = importlib.util.spec_from_file_location("uvm_policy", ROOT / "tools/cpu15-inherited-uvm.py")
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)
n = policy.native
n.BUILD = ROOT / "build/cpu15-inherited-uvm-width"
ORIGIN = ROOT / "cores/cpu14/verification/inherited/width/sources.json"
OLD_ADAPTER = "cores/cpu14/verification/inherited/adapters/cpu13_core.sv"
NEW_ADAPTER = "cores/cpu15/verification/inherited-platform/cpu13_core.sv"
JOB = {}


def inventory():
    prev = n.read(ORIGIN)
    o = n.read(n.ORIGIN)
    if prev["origin_sha256"] != n.sha(n.ORIGIN):
        raise ValueError("width fixture original instruction manifest changed")
    _, _, core, _ = policy.inventory()
    cfg = policy.recipe.configured(prev["tiers"]["uvm"])
    rtl = [p for p in core["sources"] if p.startswith("cores/cpu15/rtl/")]
    cfg["sources"] = cfg["sources"].copy()
    a = cfg["sources"].index(OLD_ADAPTER)
    cfg["sources"][a:a + 1] = [*rtl, NEW_ADAPTER]
    cfg["assets"] = list(dict.fromkeys([*cfg["assets"], n.rel(ORIGIN), n.rel(THIS)]))
    cfg["mapped_actual_path"] = "cpu15_policy_core"
    cfg["mapping_runner_sha256"] = n.sha(THIS)
    d = {**prev, "tiers": {"uvm": cfg}}
    runs = prev["runs"]
    expected = {(profile, bad): 2 for profile in range(4) for bad in (False, True)}
    if (len(runs) != 16 or len({r["name"] for r in runs}) != 16
            or Counter((r["profile"], n.is_negative(r)) for r in runs) != expected):
        raise ValueError("width outcome inventory changed")
    for r in runs:
        if not n.is_negative(r):
            exact = r["origin_contract"]["exact"]
            if exact["completed_cases"] != 2 or exact["compared_events"] != 196:
                raise ValueError("original two-by-98 architectural record contract changed")
    return d, o, cfg, runs


def execute_one(r):
    n.run_one(JOB["d"], JOB["o"], r, JOB["cfg"], JOB["build"], resume=False)
    return n.validate_one(JOB["d"], JOB["o"], r, JOB["cfg"], JOB["build"])


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=("inventory", "build", "run", "report"))
    p.add_argument("--jobs", type=int, default=2)
    p.add_argument("--workers", type=int, default=2)
    p.add_argument("--verilator", default=str(ROOT / ".tools/python/verilator/bin/verilator"))
    p.add_argument("--uvm-home", default=str(ROOT / ".tools/uvm"))
    a = p.parse_args()
    if min(a.jobs, a.workers) < 1:
        p.error("jobs and workers must be positive")
    a.keep_generated = False
    d, o, cfg, runs = inventory()
    if a.action == "inventory":
        for r in runs:
            print(r["name"], "exact-negative" if n.is_negative(r) else "positive")
        return
    if a.action in {"build", "run"}:
        n.build(cfg, a)
    build = n.check_build(cfg, a if a.action == "run" else None)
    if a.action == "build":
        return
    if a.action == "report":
        # The native report recomputes exact decoded coverage from every receipt.
        n.MANIFEST = ORIGIN
        info = n.report(d, o, runs, archive=False)
        for profile, groups in info["functional"].items():
            ordinary = groups["ordinary"]
            print(f"CPU15_WIDTH_COVERAGE profile={profile} ordinary={ordinary['hit']}/{ordinary['defined']}")
        return
    rows, pending = [], []
    for r in runs:
        p = n.BUILD / "results" / (r["name"] + ".log.run.json")
        if p.exists():
            rows.append(n.validate_one(d, o, r, cfg, build))
        else:
            pending.append(r)
    if pending:
        JOB.update(d=d, o=o, cfg=cfg, build=build)
        with ProcessPoolExecutor(max_workers=a.workers) as pool:
            rows.extend(pool.map(execute_one, pending))
    counts = Counter(r["result"] for r in rows)
    print(f"CPU15_WIDTH_RUN_PASS positive={counts['pass']} exact_negatives={counts['expected_failure']} stage_graduation=open")


if __name__ == "__main__":
    try:
        main()
    except (n.EvidenceError, ValueError, OSError, KeyError) as exc:
        sys.exit(f"CPU15_WIDTH_REJECT: {exc}")

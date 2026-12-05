#!/usr/bin/env python3
"""Capture checked regression evidence, including source and log hashes."""
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
destination = root / (sys.argv[1] if len(sys.argv) > 1 else "build/results/summary.json")
logdir = root / "build/results"
runs = []
verilator_versions = set()
uvm_versions = set()

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

for label in ("seed-1", "seed-42", "no-stalls", "long-delay"):
    path = logdir / f"fast-{label}.log"
    text = path.read_text()
    version = re.search(r"Verilator ([0-9]+\.[0-9]+)", text)
    if version:
        verilator_versions.add(version[1])
    m = re.search(r"PASS CPU01 tests=(\d+) compared_events=(\d+) base_operations=(\d+)/(\d+) illegal_encodings=(\d+) seed=(\d+) stalls=(\d+) max_delay=(\d+)", text)
    if not m or m[3] != m[4] or int(m[1]) == 0:
        raise SystemExit(f"Missing complete fast result: {path}")
    values = list(map(int, m.groups()))
    runs.append({"tier": "standalone", "configuration": label, "scenarios": values[0], "compared_retirements": values[1], "operations_hit": values[2], "operation_categories": values[3], "illegal_cases": values[4], "seed": values[5], "stalls": bool(values[6]), "max_delay": values[7], "result": "pass", "log_sha256": digest(path)})

for name in ("smoke", "random", "fault", "reset", "latency"):
    for seed in (1, 42):
        test = f"cpu01_{name}_test"
        path = logdir / f"{test}-seed-{seed}.log"
        text = path.read_text()
        version = re.search(r"Accellera:1800\.2:UVM:([0-9.]+)", text)
        if version:
            uvm_versions.add(version[1])
        version = re.search(r"Verilator ([0-9]+\.[0-9]+)", text)
        if version:
            verilator_versions.add(version[1])
        m = re.search(r"\[CPU01_CHECKED\].*completed_cases=(\d+) compared_retirements=(\d+) reset_epochs=(\d+)", text)
        if not m or int(m[1]) == 0 or not all(re.search(rf"^UVM_{severity}\s*:\s*0$", text, re.M) for severity in ("ERROR", "FATAL")):
            raise SystemExit(f"Missing clean UVM result: {path}")
        coverage = root / f"build/coverage/{test}-seed-{seed}.dat"
        if not coverage.is_file() or coverage.stat().st_size == 0:
            raise SystemExit(f"Missing successful coverage: {coverage}")
        runs.append({"tier": "uvm", "test": test, "seed": seed, "completed_programs": int(m[1]), "compared_retirements": int(m[2]), "reset_epochs": int(m[3]), "result": "pass", "log_sha256": digest(path)})

mutation = logdir / "cpu01_mutation_test-seed-1.log"
text = mutation.read_text()
if not re.search(r"UVM_FATAL.*\[CPU01_DIFF\]", text) or not re.search(r"^UVM_FATAL\s*:\s*1$", text, re.M):
    raise SystemExit("Missing expected checker mutation failure")
if list((root / "build/coverage").glob("*mutation*.dat")):
    raise SystemExit("Mutation coverage must be excluded")
runs.append({"tier": "checker_mutation", "test": "cpu01_mutation_test", "seed": 1, "result": "expected_failure_observed", "required_signature": "CPU01_DIFF", "log_sha256": digest(mutation)})

try:
    revision = subprocess.check_output(["git", "rev-parse", "--verify", "HEAD"], cwd=root, stderr=subprocess.DEVNULL, text=True).strip()
except subprocess.CalledProcessError:
    revision = None
files = sorted(p for directory in ("rtl", "tb", "verification/uvm") for p in (root / directory).rglob("*.sv"))
solver = shlex.split(os.environ.get("VERILATOR_SOLVER", str(root / ".tools/python/bin/z3")))[0]
try:
    solver_version = subprocess.check_output([solver, "--version"], text=True, timeout=10).strip()
except (OSError, subprocess.SubprocessError):
    solver_version = None
record = {"schema_version": 1, "cpu": "cpu01", "git_revision_at_execution_record": revision, "source_sha256": {str(p.relative_to(root)): digest(p) for p in files}, "toolchain": {"verilator_observed": sorted(verilator_versions), "uvm_observed": sorted(uvm_versions), "solver_observed": solver_version, "expected_baseline": {"verilator": "5.054", "uvm": "2020.3.2", "z3": "4.15.4"}}, "runs": runs, "verification_closure": "not_claimed", "limitations": "See docs/validation.md; future CPUs have no execution evidence."}
destination.parent.mkdir(parents=True, exist_ok=True)
destination.write_text(json.dumps(record, indent=2) + "\n")
print(f"Recorded {len(runs)} regression results in {destination.relative_to(root)}")

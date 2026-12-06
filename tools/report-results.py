#!/usr/bin/env python3
"""Capture checked regression evidence, including source and log hashes."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
from evidence import validate_run, _sources
from suite_log import validate_suite_log

root = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("destination", nargs="?")
parser.add_argument("--cpu", type=int, choices=(1, 2, 3, 4), default=1)
args = parser.parse_args()
if args.cpu >= 3:
    raise SystemExit(subprocess.call([sys.executable, str(root / "tools/report-cached-results.py"), *sys.argv[1:]]))
core = f"cpu{args.cpu:02d}"
prefix = core.upper()
build = root / ("build" if args.cpu == 1 else "build/cpu02")
destination = Path(args.destination) if args.destination else build / "results/summary.json"
if not destination.is_absolute():
    destination = root / destination
logdir = build / "results"
runs = []
verilator_versions = set()
uvm_versions = set()
functional_bins = {}
excluded_bins = {"ignore": {}, "illegal": {}}

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def versions(text):
    match = re.search(r"Verilator ([0-9]+\.[0-9]+)", text)
    if match:
        verilator_versions.add(match[1])
    match = re.search(r"Accellera:1800\.2:UVM:([0-9.]+)", text)
    if match:
        uvm_versions.add(match[1])

def counters(line):
    return {name: int(value) for name, value in re.findall(r"(\w+)=(\d+)(?![/\d])(?:\s|$)", line)}

def collect_functional_bins(path):
    # Verilator's textual coverage format separates key/value metadata with
    # control characters. Count only this environment's named covergroup bins;
    # library/testbench code coverage is not a processor coverage percentage.
    seen = set()
    for line in path.read_text().splitlines():
        if not line.startswith("C '"):
            continue
        key, value = line[3:].rsplit("' ", 1)
        fields = dict(part.split("\x02", 1) for part in key.split("\x01") if "\x02" in part)
        if fields.get("t") == "covergroup" and fields.get("f") == f"cores/{core}/verification/uvm/{core}_uvm_pkg.sv":
            name = fields["h"]
            count = int(value)
            kind = fields.get("Bt")
            if count < 0 or not name or name in seen:
                raise SystemExit(f"Invalid or duplicate functional coverage bin: {name}")
            seen.add(name)
            if kind not in (None, "ignore", "illegal"):
                raise SystemExit(f"Unknown functional coverage bin type {kind!r}: {name}")
            if kind == "illegal" and count:
                raise SystemExit(f"Positive coverage database hit an illegal bin: {name}")
            if kind is not None:
                if name in functional_bins or any(name in bins for other, bins in excluded_bins.items() if other != kind):
                    raise SystemExit(f"Coverage bin classification changed across positive databases: {name}")
                excluded_bins[kind][name] = excluded_bins[kind].get(name, 0) + count
                continue
            if any(name in bins for bins in excluded_bins.values()):
                raise SystemExit(f"Coverage bin classification changed across positive databases: {name}")
            functional_bins[name] = functional_bins.get(name, 0) + count

for label in ("seed-1", "seed-42", "no-stalls", "long-delay"):
    path = logdir / f"fast-{label}.log"
    text = path.read_text()
    validate_suite_log(core, "fast", text)
    provenance = validate_run(path, binary=build / f"fast/{core}_tb")
    if provenance.get("result") != "pass":
        raise SystemExit(f"Standalone provenance does not record a passing run: {path}")
    versions(text)
    m = re.search(rf"PASS {prefix} tests=(\d+) compared_events=(\d+) base_operations=(\d+)/(\d+) illegal_encodings=(\d+) seed=(\d+) stalls=(\d+) max_delay=(\d+)", text)
    if not m or m[3] != m[4] or int(m[1]) == 0:
        raise SystemExit(f"Missing complete fast result: {path}")
    values = list(map(int, m.groups()))
    run = {"tier": "standalone", "configuration": label, "scenarios": values[0],
           "compared_retirements": values[1], "operations_hit": values[2],
           "operation_categories": values[3], "illegal_cases": values[4],
           "seed": values[5], "stalls": bool(values[6]), "max_delay": values[7],
           "result": "pass", "log_sha256": digest(path),
           "run_provenance_sha256": digest(Path(str(path) + ".run.json")),
           "run_provenance": provenance}
    if args.cpu == 2:
        requirements = {name: int(count) for name, count in re.findall(r"^COVER (CPU02-V\d{3}) (\d+)$", text, re.M)}
        if len(requirements) != 12 or min(requirements.values()) <= 0:
            raise SystemExit(f"Missing CPU2 scenario coverage: {path}")
        mechanism = re.search(r"^COVER CPU02 mechanisms (.+)$", text, re.M)
        if not mechanism:
            raise SystemExit(f"Missing CPU2 mechanism coverage: {path}")
        observed = counters(mechanism[1])
        required = ("mem_forward", "wb_forward", "load_interlocks", "redirects",
                    "stale_fetches", "redirect_held_fetch", "pipeline_overlap",
                    "double_match_rs1", "double_match_rs2", "metamorphic_events",
                    "wb_operand_captures", "fetch_turnovers")
        if any(observed.get(name, 0) <= 0 for name in required):
            raise SystemExit(f"Vacuous CPU2 mechanism coverage: {path}")
        reset = re.search(r"reset_phases=(\d+)/(\d+)", mechanism[1])
        if not reset or reset[1] != reset[2]:
            raise SystemExit(f"Incomplete CPU2 reset phases: {path}")
        observed["reset_phases_hit"] = int(reset[1])
        observed["reset_phases_defined"] = int(reset[2])
        occupancy = re.search(r"occupied=([01]+)", mechanism[1])
        if occupancy:
            observed["stage_occupancy_mask"] = occupancy[1]
            observed.pop("occupied", None)
        run.update(requirements_exercised=requirements, mechanisms=observed)
    runs.append(run)

names = ["smoke", "random"] + (["hazard", "redirect"] if args.cpu == 2 else []) + ["fault", "reset", "latency"]
for name in names:
    for seed in (1, 42):
        test = f"{core}_{name}_test"
        path = logdir / f"{test}-seed-{seed}.log"
        text = path.read_text()
        versions(text)
        m = re.search(rf"\[{prefix}_CHECKED\].*completed_cases=(\d+) compared_retirements=(\d+) reset_epochs=(\d+)", text)
        if not m or int(m[1]) == 0 or not all(re.search(rf"^UVM_{severity}\s*:\s*0$", text, re.M) for severity in ("ERROR", "FATAL")):
            raise SystemExit(f"Missing clean UVM result: {path}")
        warnings = re.findall(r"^UVM_WARNING.*?\[([^\]]+)\]", text, re.M)
        if set(warnings) - {"NO_DPI_USED", "NO_VISIT_CHECK"}:
            raise SystemExit(f"Unexpected UVM warning: {path}")
        coverage = build / f"coverage/{test}-seed-{seed}.dat"
        if not coverage.is_file() or coverage.stat().st_size == 0:
            raise SystemExit(f"Missing successful coverage: {coverage}")
        provenance = validate_run(path, coverage=coverage, binary=build / f"uvm/{core}_uvm")
        if provenance.get("result") != "pass":
            raise SystemExit(f"UVM provenance does not record a passing run: {path}")
        collect_functional_bins(coverage)
        run = {"tier": "uvm", "test": test, "seed": seed,
               "completed_programs": int(m[1]), "compared_retirements": int(m[2]),
               "reset_epochs": int(m[3]), "result": "pass", "log_sha256": digest(path),
               "coverage_sha256": digest(coverage),
               "run_provenance_sha256": digest(Path(str(path) + ".run.json")),
               "run_provenance": provenance}
        pipeline = re.search(r"\[CPU02_PIPELINE\] (.+)", text)
        if pipeline:
            run["pipeline_observations"] = counters(pipeline[1])
        runs.append(run)

checker_mutations = [(f"{core}_mutation_test", f"{prefix}_DIFF")]
if args.cpu == 1:
    checker_mutations.append(("cpu01_duplicate_retirement_mutation_test", "CPU01_DUPLICATE_RETIRE"))
if args.cpu == 2:
    checker_mutations.append(("cpu02_fetch_identity_mutation_test", "CPU02_FETCH_OWNER"))
for name, signature in checker_mutations:
    mutation = logdir / f"{name}-seed-1.log"
    text = mutation.read_text()
    provenance = validate_run(mutation, binary=build / f"uvm/{core}_uvm")
    if provenance.get("result") != "expected_failure":
        raise SystemExit(f"Mutation provenance lacks the expected result: {mutation}")
    if (not re.search(rf"UVM_FATAL.*\[{signature}\]", text) or
        not re.search(r"^UVM_FATAL\s*:\s*1$", text, re.M) or
        not re.search(r"^UVM_ERROR\s*:\s*0$", text, re.M) or
        re.search(rf"\[{prefix}_CHECKED\].*completed_cases=", text)):
        raise SystemExit(f"Missing expected checker mutation failure: {name}")
    runs.append({"tier": "checker_mutation", "test": name, "seed": 1,
                 "result": "expected_failure_observed", "required_signature": signature,
                 "log_sha256": digest(mutation),
                 "run_provenance_sha256": digest(Path(str(mutation) + ".run.json")),
                 "run_provenance": provenance})
if list((build / "coverage").glob("*mutation*.dat")):
    raise SystemExit("Mutation coverage must be excluded")

selected = {path for tier in ("fast", "uvm") for path in _sources(args.cpu, tier)}
source_hashes = {path.relative_to(root).as_posix(): digest(path) for path in sorted(selected)}
if args.cpu == 2:
    mutation_path = build / "results/rtl-mutations.json"
    mutation_record = json.loads(mutation_path.read_text())
    if (mutation_record.get("status") != "passed" or mutation_record.get("mutations_detected") != 2 or
        not mutation_record.get("production_sources_unchanged")):
        raise SystemExit("Missing successful RTL mutation campaign")
    for name, value in mutation_record["source_sha256"].items():
        if source_hashes.get(name) != value:
            raise SystemExit(f"RTL mutation evidence is stale for {name}")
    runs.append({"tier": "rtl_mutation", "result": "expected_failures_observed",
                 "mutations_detected": 2, "mutations_attempted": 2,
                 "evidence_path": str(mutation_path.relative_to(root)),
                 "evidence_sha256": digest(mutation_path),
                 "cases": [{"id": case["id"], "status": case["status"],
                            "checker_marker": case.get("checker_marker")} for case in mutation_record["cases"]]})

try:
    revision = subprocess.check_output(["git", "rev-parse", "--verify", "HEAD"], cwd=root, stderr=subprocess.DEVNULL, text=True).strip()
    dirty = bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=root, text=True).strip())
except subprocess.CalledProcessError:
    revision, dirty = None, None
solver = shlex.split(os.environ.get("VERILATOR_SOLVER", str(root / ".tools/python/bin/z3")))[0]
try:
    solver_version = subprocess.check_output([solver, "--version"], text=True, timeout=10).strip()
except (OSError, subprocess.SubprocessError):
    solver_version = None
record = {"schema_version": 2, "cpu": core, "git_revision_at_execution_record": revision,
          "working_tree_has_uncommitted_changes": dirty,
          "source_sha256": source_hashes,
          "recording_files_sha256": {name: digest(root / name) for name in
                            ("Makefile", "tools/run-fast.sh", "tools/run-fast-regress.sh", "tools/run-uvm.sh", "tools/report-results.py", "tools/evidence.py", "tools/suite_log.py")},
          "build_manifests": {tier: json.loads((build / f"{tier}/{core}_{'tb' if tier == 'fast' else 'uvm'}.build.json").read_text()) for tier in ("fast", "uvm")},
          "toolchain": {"verilator_observed": sorted(verilator_versions), "uvm_observed": sorted(uvm_versions),
                        "solver_observed": solver_version,
                        "expected_baseline": {"verilator": "5.054", "uvm": "2020.3.2", "z3": "4.15.4"}},
          "functional_coverage": {"scope": f"Normal defined covergroup bins in cores/{core}/verification/uvm/{core}_uvm_pkg.sv only",
                                  "bin_policy": "Verilator Bt=ignore and Bt=illegal bins are excluded from goals and recorded separately; any hit illegal bin rejects the report",
                                  "successful_databases": 2 * len(names),
                                  "defined_bins": len(functional_bins),
                                  "hit_bins": sum(count > 0 for count in functional_bins.values()),
                                  "unhit_bins": sorted(name for name, count in functional_bins.items() if count == 0),
                                  "excluded_bins": {kind: {"defined_bins": len(bins),
                                                           "hit_bins": sum(count > 0 for count in bins.values()),
                                                           "bins": dict(sorted(bins.items()))}
                                                    for kind, bins in excluded_bins.items()}},
          "runs": runs, "verification_closure": "not_claimed",
          "limitations": f"See cores/{core}/validation.md. This report covers only this CPU and does not claim complete verification closure."}
destination.parent.mkdir(parents=True, exist_ok=True)
destination.write_text(json.dumps(record, indent=2) + "\n")
print(f"Recorded {len(runs)} regression results in {destination.relative_to(root) if destination.is_relative_to(root) else destination}")

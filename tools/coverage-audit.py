#!/usr/bin/env python3
"""Audit stage-specific requirements without mistaking a test pass for closure.

Simulation and formal evidence remain source-bound. An open requirement may
cite planned or historical work; a checked requirement must cite validated
current evidence. This is release bookkeeping, not a hardware reference model.
"""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys
from evidence import ROOT, EvidenceError, validate_run

STATUSES = {"open", "checked", "not_applicable"}
KINDS = {"run", "assertion", "formal", "coverage", "source"}


def safe_path(value: object) -> Path:
    if not isinstance(value, str) or not value or Path(value).is_absolute():
        raise EvidenceError("evidence paths must be nonempty repository-relative paths")
    result = (ROOT / value).resolve()
    if not result.is_relative_to(ROOT):
        raise EvidenceError("evidence path escapes repository")
    return result


def validate_stage_run(cpu: int, log: Path) -> dict:
    if cpu != 13:
        return validate_run(log)
    from cpu13_evidence import EvidenceError as CPU13EvidenceError, validate_run as validate_cpu13_run
    try:
        return validate_cpu13_run(log)
    except CPU13EvidenceError as exc:
        raise EvidenceError(str(exc)) from exc


def validate_checked(row: dict, cpu: int) -> None:
    if row["open"]:
        raise EvidenceError(f"{row['id']}: a checked requirement still lists open work")
    evidence = row["evidence"]
    # Source-only evidence is sufficient for an explicitly documentary gate,
    # but never for a behavior, coverpoint, proof, or checker-negative claim.
    documentary = bool(row.get("documentary", False))
    if documentary and "-G" not in row["id"]:
        raise EvidenceError(f"{row['id']}: a mandatory behavioral scenario cannot be documentary")
    executable = False
    for item in evidence:
        path = safe_path(item["path"])
        if not path.is_file():
            raise EvidenceError(f"{row['id']}: missing checked evidence {item['path']}")
        if item["kind"] == "run":
            if not str(path).endswith(".log.run.json"):
                raise EvidenceError(f"{row['id']}: run evidence must name a provenance sidecar")
            log = Path(str(path)[:-len(".run.json")])
            recorded = validate_stage_run(cpu, log)
            required = item.get("result", "pass")
            if recorded["result"] != required:
                raise EvidenceError(f"{row['id']}: expected {required}, found {recorded['result']}")
            executable = True
        elif item["kind"] in {"formal", "coverage", "assertion"}:
            # No arbitrary .log is accepted as proof/coverage closure. A
            # checked row must specify exact content and measured obligations.
            record = json.loads(path.read_text())
            if record.get("status") != "pass" or not record.get("source_hashes"):
                raise EvidenceError(f"{row['id']}: missing passing source-bound {item['kind']} evidence")
            for source, expected in record["source_hashes"].items():
                if hashlib.sha256(safe_path(source).read_bytes()).hexdigest() != expected:
                    raise EvidenceError(f"{row['id']}: stale {item['kind']} evidence for {source}")
            if item["kind"] == "coverage" and (record.get("unhit") or not record.get("defined", 0)):
                raise EvidenceError(f"{row['id']}: coverage is empty or has unhit obligations")
            executable = True
    if not documentary and not executable:
        raise EvidenceError(f"{row['id']}: source mapping cannot establish behavioral closure")
    interactions = row["required_interactions"]
    measured = row.get("interaction_evidence", [])
    if interactions and not documentary:
        if {x.get("interaction") for x in measured} != set(interactions):
            raise EvidenceError(f"{row['id']}: every mandatory interaction needs explicit measured evidence")
        for item in measured:
            if not item.get("required_cells") or set(item["required_cells"]) != set(item.get("hit_cells", [])):
                raise EvidenceError(f"{row['id']}: incomplete mandatory interaction cells")
            # The cell counts must be in executed, source-bound records, not
            # self-certified in the requirements document.
            path = safe_path(item.get("path"))
            record = json.loads(path.read_text())
            if record.get("status") != "pass" or not record.get("source_hashes"):
                raise EvidenceError(f"{row['id']}: interaction evidence is not source-bound")
            for source, expected in record["source_hashes"].items():
                if hashlib.sha256(safe_path(source).read_bytes()).hexdigest() != expected:
                    raise EvidenceError(f"{row['id']}: stale interaction source {source}")
            observed = record.get("cells", {})
            if any(observed.get(cell, 0) <= 0 for cell in item["required_cells"]):
                raise EvidenceError(f"{row['id']}: mandatory interaction has an unobserved cell")


def audit(cpu: int, strict_evidence: bool) -> dict:
    root = ROOT / f"cores/cpu{cpu:02d}"
    plan = (root / "verification.md").read_text()
    expected = re.findall(r"^\| (CPU\d{2}-V\d{3}) \|", plan, re.M)
    original_interactions = {}
    for line in plan.splitlines():
        if re.match(r"^\| CPU[0-9]+-V[0-9]+ \|", line):
            cells = [cell.strip() for cell in line.strip("|").split("|")]
            if len(cells) != 4:
                raise EvidenceError(f"CPU{cpu}: cannot parse mandatory interaction row")
            original_interactions[cells[0]] = cells[3]
    ledger = root / ("sync/requirements.json" if 24 <= cpu <= 26 else "verification/requirements.json")
    data = json.loads(ledger.read_text())
    if 24 <= cpu <= 26:
        historical = json.loads((root / "verification/requirements.json").read_text())
        if (data["requirements"][:-1] != historical["requirements"][:-1] or
                data["requirements"][-1]["id"] != f"CPU{cpu}-G001"):
            raise EvidenceError(f"CPU{cpu}: parallel scenario history changed")
    if data.get("schema_version") != 1 or data.get("cpu") != cpu:
        raise EvidenceError(f"CPU{cpu}: unsupported requirements schema")
    rows = data.get("requirements", [])
    ids = [r.get("id") for r in rows]
    if len(ids) != len(set(ids)) or any(not re.fullmatch(rf"CPU{cpu:02d}-[VG][0-9]{{3}}", x or "") for x in ids):
        raise EvidenceError(f"CPU{cpu}: duplicate or malformed requirement IDs")
    actual = [x for x in ids if "-V" in x]
    if actual != expected:
        raise EvidenceError(f"CPU{cpu}: original mandatory scenario IDs changed or disappeared")
    for row in rows:
        if row.get("status") not in STATUSES or not isinstance(row.get("title"), str) or not row["title"]:
            raise EvidenceError(f"{row.get('id')}: missing title or invalid status")
        for key in ("evidence", "required_interactions", "open"):
            if not isinstance(row.get(key), list):
                raise EvidenceError(f"{row['id']}: {key} must be a list")
        if row["id"] in original_interactions and original_interactions[row["id"]] not in row["required_interactions"]:
            raise EvidenceError(f"{row['id']}: original mandatory cross was changed or split into separate dimensions")
        for item in row["evidence"]:
            if item.get("kind") not in KINDS or not item.get("detail"):
                raise EvidenceError(f"{row['id']}: incomplete evidence mapping")
            safe_path(item.get("path"))
        if row["status"] == "open" and not row["open"]:
            raise EvidenceError(f"{row['id']}: open status must explain the remaining work")
        if row["status"] == "not_applicable":
            if not row.get("inapplicability_reason") or not row.get("evidence"):
                raise EvidenceError(f"{row['id']}: exclusion requires a reason and supporting evidence")
            if not row.get("underlying_behavior_evidence"):
                raise EvidenceError(f"{row['id']}: exclusion must map verification of underlying behavior")
        if row["status"] == "checked" and strict_evidence:
            validate_checked(row, cpu)
    counts = Counter(row["status"] for row in rows)
    return {"cpu": cpu, "mandatory_scenarios": len(expected), "requirements": len(rows),
            "checked": counts["checked"], "open": counts["open"], "not_applicable": counts["not_applicable"],
            "graduated": counts["open"] == 0,
            "requirements_sha256": hashlib.sha256(ledger.read_bytes()).hexdigest(),
            "plan_sha256": hashlib.sha256((root / "verification.md").read_bytes()).hexdigest(), "open_ids": [r["id"] for r in rows if r["status"] == "open"]}


def check_bin_closure(cpu: int) -> None:
    if 24 <= cpu <= 27:
        # A later platform requires the complete preceding evidence chain.
        if not audit(cpu - 1, True)["graduated"]:
            raise EvidenceError(f"CPU{cpu}: prerequisite has open requirements")
        check_bin_closure(cpu - 1)
        stage = ROOT / f"cores/cpu{cpu}"
        subprocess.run([sys.executable, "verification/report.py"], cwd=stage, check=True)
        if cpu != 27:
            subprocess.run([sys.executable, "sync/report.py", "--parent"], cwd=stage, check=True)
        return
    if cpu == 23:
        subprocess.run(["make", "--no-print-directory", "report", "CPU=22"], cwd=ROOT, check=True)
        subprocess.run([sys.executable, "verification/report.py"], cwd=ROOT/"cores/cpu23", check=True)
        return
    if cpu == 22:
        subprocess.run(["make", "--no-print-directory", "report", "CPU=21"], cwd=ROOT, check=True)
        subprocess.run([sys.executable, "verification/report.py"], cwd=ROOT/"cores/cpu22", check=True)
        return
    if cpu == 21:
        subprocess.run(["make", "--no-print-directory", "report", "CPU=20"], cwd=ROOT, check=True)
        stage = ROOT / "cores/cpu21"
        subprocess.run(["make", "--no-print-directory", "-f", "graduation/tests.mk", "check"],
                       cwd=stage, check=True)
        subprocess.run([sys.executable, "graduation/verify.py", "upstream",
                        ROOT / "cores/cpu20"], cwd=stage, check=True)
        return
    if cpu == 20:
        # Keep both stages independently buildable. At repository level,
        # require the original mesh evidence and compare the common profiles.
        subprocess.run(["make", "--no-print-directory", "report", "CPU=19"], cwd=ROOT, check=True)
        stage = ROOT / "cores/cpu20"
        subprocess.run(["make", "--no-print-directory", "-f", "graduation/tests.mk", "check"],
                       cwd=stage, check=True)
        subprocess.run([sys.executable, "graduation/verify.py", "upstream",
                        ROOT / "cores/cpu19/verification/graduation.json"], cwd=stage, check=True)
        return
    if cpu == 19:
        subprocess.run(["make", "--no-print-directory", "-C", "cores/cpu19", "check"],
                       cwd=ROOT, check=True)
        return
    if cpu == 18:
        # The local archive is standalone. Graduation also requires the
        # preserved inherited platform and workload evidence to validate.
        subprocess.run(["make", "--no-print-directory", "-C", "cores/cpu18", "check"],
                       cwd=ROOT, check=True)
        subprocess.run(["make", "--no-print-directory", "report", "CPU=17"], cwd=ROOT, check=True)
        return
    if cpu == 17:
        # Reconstruct both sets of finite obligations and recheck the
        # source-bound inherited, workload, mutation and kernel reports.
        subprocess.run([sys.executable, "cores/cpu17/verification/kernel/validate.py", "check"],
                       cwd=ROOT, check=True)
        return
    if cpu == 14:
        # CPU14's complete native and inherited databases are archived with
        # their receipts. A clean checkout must not require old build paths.
        spec = importlib.util.spec_from_file_location('finish_cpu14_archive', ROOT / 'tools/finish-cpu14.py')
        finish = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(finish)
        finish.check()
        return
    directory = ROOT / ("build" if cpu == 1 else f"build/cpu{cpu:02d}")
    record = json.loads((directory / "results/summary.json").read_text())
    coverage = record.get("functional_coverage", {})
    ordinary = coverage.get("ordinary", {"defined": coverage.get("defined_bins"),
                                         "hit": coverage.get("hit_bins"), "unhit": coverage.get("unhit_bins")})
    legacy_illegal = coverage.get("excluded_bins", {}).get("illegal", {})
    illegal = coverage.get("illegal", {"hit": legacy_illegal.get("hit_bins", 0)})
    if not ordinary.get("defined") or ordinary.get("hit") != ordinary["defined"] or ordinary.get("unhit"):
        raise EvidenceError(f"CPU{cpu}: defined ordinary functional bins are not closed")
    if illegal.get("hit", 0):
        raise EvidenceError(f"CPU{cpu}: illegal functional coverage was observed")
    sources = record.get("source_hashes", record.get("source_sha256", {}))
    if not sources:
        raise EvidenceError(f"CPU{cpu}: functional summary is not source-bound")
    for source, expected in sources.items():
        if hashlib.sha256(safe_path(source).read_bytes()).hexdigest() != expected:
            raise EvidenceError(f"CPU{cpu}: stale functional evidence for {source}")
    for run in record.get("runs", []):
        log = safe_path(run.get("log", run.get("run_provenance", {}).get("log")))
        validate_stage_run(cpu, log)
    if not record.get("runs"):
        raise EvidenceError(f"CPU{cpu}: empty executed campaign")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cpu", type=int, choices=range(1, 29), action="append")
    parser.add_argument("--require-closed", action="store_true", help="fail unless every selected requirement is closed")
    parser.add_argument("--validate-evidence", action="store_true", help="validate current source-bound checked evidence")
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    try:
        rows = [audit(cpu, args.validate_evidence or args.require_closed) for cpu in (args.cpu or range(1, 29))]
        summary = {"schema_version": 1, "status": "closed" if all(r["graduated"] for r in rows) else "open",
                   "scope": "all unique stage requirements, not percentage of CPU correctness", "cpus": rows}
        for row in rows:
            print(f"CPU{row['cpu']:02d}: {row['checked']} checked, {row['open']} open, {row['not_applicable']} inapplicable; {row['mandatory_scenarios']} mandatory scenarios")
        if args.json:
            args.json.parent.mkdir(parents=True, exist_ok=True)
            args.json.write_text(json.dumps(summary, indent=2) + "\n")
        if args.require_closed and summary["status"] == "closed":
            for row in rows:
                check_bin_closure(row["cpu"])
                if row['cpu'] in (11, 12):
                    # A stored passing JSON and edited status are insufficient:
                    # re-read raw canonical logs/coverage, finite witnesses,
                    # checker controls and the stage's proof/measurement gates.
                    spec = importlib.util.spec_from_file_location('finish_stage', ROOT/'tools/finish-stage.py')
                    finish = importlib.util.module_from_spec(spec)
                    spec.loader.exec_module(finish)
                    finish.check(row['cpu'])
        if args.require_closed and summary["status"] != "closed":
            print("FAIL: graduation blocked by explicitly open requirements", file=sys.stderr)
            return 1
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())

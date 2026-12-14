#!/usr/bin/env python3
"""Qualify CPU06-G007 after every original prerequisite, including real Linux.

This tool never edits a ledger or the published G008 proof archive. `record`
produces a proposed G007 row for the release owner. The separate publication
gate validates earlier archives in their exact historical input views.
"""
from __future__ import annotations
import argparse
import copy
import hashlib
import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SELF = Path(__file__).resolve()
OUT = ROOT / "cores/cpu06/verification/backlog6"
LEDGER = ROOT / "cores/cpu06/verification/requirements.json"
BASE = "a0ab21965a275f0f7c52c412d30eff3dbf0d109b"


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


formal = module("cpu06_b6_formal", "tools/cpu06-backlog5-formal.py")
boot = module("cpu06_b6_boot", "tools/cpu05-10-backlog6-boot.py")
audit = module("cpu06_b6_audit", "tools/coverage-audit.py")


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def fingerprint(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def read(path):
    return json.loads(Path(path).read_text())


def write(path, value):
    Path(path).write_text(json.dumps(value, sort_keys=True, indent=2) + "\n")


def rel(path):
    return str(Path(path).relative_to(ROOT))


def snapshot():
    proof = formal.check(quiet=True)
    os_record = boot.check(6, quiet=True)
    rows = read(LEDGER)["requirements"]
    os_row = read(boot.location(6) / "proposed-rows.json")[0]
    current_os = next(row for row in rows if row["id"] == "CPU06-G009")
    if any(current_os[key] != os_row[key] for key in ("id", "title", "required_interactions")):
        raise ValueError("Original external qualification obligation changed")
    if current_os["status"] not in ("open", "checked") or (current_os["status"] == "checked" and current_os != os_row):
        raise ValueError("Different CPU6 OS closure was registered")
    projected = [os_row if row["id"] == "CPU06-G009" else row for row in rows]
    sources = {SELF, boot.SELF, ROOT / "tools/coverage-audit.py", ROOT / "tools/cpu06-backlog5-formal.py",
               ROOT / "cores/cpu06/verification/backlog5/formal-results.json", boot.location(6) / "results.json",
               boot.location(6) / "proposed-rows.json", OUT / "README.md", ROOT / "cores/cpu06/verification.md",
               ROOT / "cores/cpu06/verification/contract.md", ROOT / "docs/assessment.md"}
    prerequisites = {}
    cells = {}
    for row in projected:
        if row["id"] == "CPU06-G007":
            continue
        if row["status"] != "checked":
            raise ValueError("Unclosed original CPU6 prerequisite: " + row["id"])
        audit.validate_checked(row, 6)
        paths = sorted({item["path"] for item in row["evidence"]} |
                       {item["path"] for item in row.get("interaction_evidence", [])})
        sources.update(ROOT / path for path in paths)
        measured = sum(len(item["required_cells"]) for item in row.get("interaction_evidence", []))
        prerequisites[row["id"]] = {"contract_fingerprint": fingerprint(row), "evidence": paths,
                                     "measured_cells": measured, "documentary": bool(row.get("documentary"))}
        cells["prerequisite/" + row["id"]] = max(1, measured)
    if len(prerequisites) != 20 or len([name for name in prerequisites if "-V" in name]) != 12:
        raise ValueError("Original CPU6 prerequisite inventory changed")
    g008 = next(row for row in projected if row["id"] == "CPU06-G008")
    expected_proof = "cores/cpu06/verification/backlog5/formal-results.json"
    if not any(item["path"] == expected_proof and item["kind"] == "formal" for item in g008["evidence"]):
        raise ValueError("Published G008 proof binding changed")
    cells.update({"reduced-formal/" + key: value for key, value in proof["cells"].items()})
    cells.update({"external-integration/" + key: value for key, value in os_record["cells"].items()})
    contracts = {row["id"]: {key: row[key] for key in ("id", "title", "required_interactions")}
                 for row in projected if row["id"] in ("CPU06-G007", "CPU06-G008", "CPU06-G009")}
    return {"schema_version": 1, "cpu": 6, "status": "pass", "baseline_commit": BASE,
            "requirements_closed": ["CPU06-G007"], "original_contracts": contracts,
            "source_hashes": {rel(path): sha(path) for path in sorted(sources)},
            "prerequisites": prerequisites, "cells": dict(sorted(cells.items())), "defined": len(cells), "unhit": [],
            "scope": "All twelve original CPU6 scenarios and eight other gates remain required, unchanged and independently source-bound. "
                     "Reuses executed inherited per-hart checks, stable/transient protocol coverage, real encoded litmus programs, remote "
                     "TLB/instruction synchronization, reset/quiesce/pressure campaigns, early-ownership/stale-data checker negatives and "
                     "failure/repair records. The immutable G008 archive adds actual reduced two-cache/two-line MSI induction, reachability "
                     "and bounded-fair progress proofs. The separately validated external OpenSBI/Linux userspace SMP workload is mandatory "
                     "integration evidence. Reused counts are prerequisite obligations, not new test executions; no general weak-memory, "
                     "coherent-DMA, unbounded-environment liveness or physical implementation signoff claim."}


def proposed_row(row, record):
    proposed = copy.deepcopy(row)
    path = rel(OUT / "qualification.json")
    cells = sorted(record["cells"])
    proposed.update(status="checked", open=[], inapplicability_reason=None,
                    evidence=[{"kind": "coverage", "path": path, "detail": record["scope"]}],
                    interaction_evidence=[{"interaction": text, "path": path,
                                           "required_cells": cells, "hit_cells": cells} for text in row["required_interactions"]])
    proposed.pop("documentary", None)
    return proposed


def check(record=None, quiet=False):
    result = read(OUT / "qualification.json") if record is None else record
    if result != snapshot():
        raise ValueError("Stale or incomplete original CPU6 graduation qualification")
    rows = read(LEDGER)["requirements"]
    row = next(row for row in rows if row["id"] == "CPU06-G007")
    if row != proposed_row(row, result):
        raise ValueError("G007 ledger has not registered the complete graduation evidence")
    if next(row for row in rows if row["id"] == "CPU06-G009") != read(boot.location(6) / "proposed-rows.json")[0]:
        raise ValueError("G009 ledger has not registered the actual external Linux evidence")
    for row in rows:
        audit.validate_checked(row, 6)
    if not quiet:
        print("PASS CPU06-G007: original 12 scenarios, all prerequisite gates, immutable reduced MSI proof, and completed external SMP Linux")
    return result


def record():
    result = snapshot()
    write(OUT / "qualification.json", result)
    row = next(row for row in read(LEDGER)["requirements"] if row["id"] == "CPU06-G007")
    proposal = proposed_row(row, result)
    audit.validate_checked(proposal, 6)
    write(OUT / "proposed-rows.json", [proposal])
    print("PASS CPU06-G007 proposed; repository owner may register this exact row")


def self_test():
    result = check(quiet=True)
    variants = []
    for key, value in (("status", "open"), ("requirements_closed", []), ("source_hashes", {}),
                       ("prerequisites", {}), ("cells", {}), ("defined", 0), ("unhit", ["missing"]),
                       ("original_contracts", {}), ("baseline_commit", "wrong")):
        changed = copy.deepcopy(result)
        changed[key] = value
        variants.append(changed)
    for changed in variants:
        try:
            check(changed, quiet=True)
        except (ValueError, KeyError, TypeError):
            continue
        raise ValueError("Damaged CPU6 graduation evidence accepted")
    print(f"PASS CPU06 graduation damaged-evidence controls={len(variants)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("record", "check", "self-test"))
    action = parser.parse_args().action
    {"record": record, "check": check, "self-test": self_test}[action]()

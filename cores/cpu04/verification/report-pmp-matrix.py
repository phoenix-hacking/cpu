#!/usr/bin/env python3
"""Extract source-bound CPU4 PMP permission/privilege/boundary interactions."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import EvidenceError, validate_run  # noqa: E402

MODES = ("TOR", "NA4", "NAPOT")
BOUNDARIES = ("before", "low_straddle", "start_at_low", "end_at_high", "high_straddle", "after")
PERMISSIONS = (0, 1, 3, 4, 5, 7)
WIDTHS = (1, 2, 4, 16)


def cell_name(mode, permission, lock, privilege, access, width, boundary):
    return (f"mode={MODES[mode]}:permissions={permission}:lock={lock}:"
            f"privilege={('U', 'M')[privilege]}:access={('R', 'W', 'X')[access]}:"
            f"bytes={width}:boundary={BOUNDARIES[boundary]}")


def expected_cells() -> dict[str, int]:
    return {
        cell_name(mode, permission, lock, privilege, access, width, boundary):
        2 if boundary == 5 and mode != 0 else 3
        for mode in range(3) for permission in PERMISSIONS for lock in range(2)
        for privilege in range(2) for access in range(3) for width in WIDTHS
        for boundary in range(6) if not (width == 1 and boundary in (1, 4))
    }


def parse_cells(text: str) -> tuple[dict[str, int], dict[str, int]]:
    expected, cells, allowed = expected_cells(), {}, {}
    for line in text.splitlines():
        if not line.startswith("CPU04_PMP_EDGE"):
            continue
        match = re.fullmatch(r"CPU04_PMP_EDGE mode=([0-2]) permission=([013457]) lock=([01]) privilege=([01]) access=([0-2]) bytes=(1|2|4|16) boundary=([0-5]) hits=([0-9]+) allowed=([0-9]+)", line)
        if match is None:
            raise EvidenceError("malformed PMP boundary observation")
        *dimensions, count, permitted = map(int, match.groups())
        key = cell_name(*dimensions)
        if key in cells or key not in expected or count != expected[key] or not 0 <= permitted <= count:
            raise EvidenceError(f"duplicate, impossible or incomplete PMP cell: {key}")
        cells[key], allowed[key] = count, permitted
    if set(cells) != set(expected) or len(cells) != 4752 or sum(cells.values()) != 13680:
        raise EvidenceError("PMP matrix is missing legal permission/width/edge cells")
    if re.findall(r"^CPU04_PMP_MATRIX PASS cells=(\d+) edge_checks=(\d+) guards=(\d+)$", text, re.M) != [("4752", "13680", "4")]:
        raise EvidenceError("missing unique PMP matrix/nonvacuity summary")
    unit = re.findall(r"^PASS CPU04_UNIT checks=(\d+)$", text, re.M)
    if len(unit) != 1 or int(unit[0]) < 14138:
        raise EvidenceError("existing CSR/fabric/peripheral checks or PMP guards were lost")
    return cells, allowed


def priority_cell_name(first, matches, lock, privilege, access, permission):
    return (f"priority:first={first}:matches={matches}:lock={lock}:"
            f"privilege={('U', 'M')[privilege]}:access={('R', 'W', 'X')[access]}:first_allows={permission}")


def expected_priority_cells() -> set[str]:
    cells = {priority_cell_name(first, matches, lock, privilege, access, permission)
             for first in range(16) for matches in range(1, 17-first)
             for lock in range(2) for privilege in range(2) for access in range(3)
             for permission in range(2)}
    cells |= {f"lockwrite:mode={MODES[mode]}:entry={entry}:lock={lock}"
              for mode in range(3) for entry in range(16) for lock in range(2)}
    return cells


def parse_priority_cells(text: str) -> dict[str, int]:
    cells = {}
    for line in text.splitlines():
        if line.startswith("CPU04_PMP_PRIORITY "):
            match = re.fullmatch(r"CPU04_PMP_PRIORITY first=([0-9]+) match_count=([0-9]+) lock=([01]) privilege=([01]) access=([0-2]) permission=([01]) hits=1", line)
            if not match:
                raise EvidenceError("malformed PMP priority observation")
            values = tuple(map(int, match.groups()))
            key = priority_cell_name(*values)
        elif line.startswith("CPU04_PMP_LOCKWRITE "):
            match = re.fullmatch(r"CPU04_PMP_LOCKWRITE mode=([0-2]) entry=([0-9]+) lock=([01]) predecessor_checked=([01]) hits=1", line)
            if not match:
                raise EvidenceError("malformed PMP CSR lock observation")
            mode, entry, lock, predecessor = map(int, match.groups())
            if predecessor != int(entry != 0):
                raise EvidenceError("PMP CSR predecessor write was not checked")
            key = f"lockwrite:mode={MODES[mode]}:entry={entry}:lock={lock}"
        else:
            continue
        if key in cells:
            raise EvidenceError("duplicate PMP priority/CSR cell")
        cells[key] = 1
    if set(cells) != expected_priority_cells() or len(cells) != 3360:
        raise EvidenceError("missing or impossible PMP priority/CSR product cell")
    if re.findall(r"^CPU04_PMP_PRIORITY_MATRIX PASS cells=(\d+)$", text, re.M) != ["3264"]:
        raise EvidenceError("missing unique PMP priority matrix summary")
    if re.findall(r"^CPU04_PMP_LOCKWRITE_MATRIX PASS cells=(\d+)$", text, re.M) != ["96"]:
        raise EvidenceError("missing unique PMP CSR lock matrix summary")
    unit = re.findall(r"^PASS CPU04_UNIT checks=(\d+)$", text, re.M)
    if len(unit) != 1 or int(unit[0]) < 18249:
        raise EvidenceError("PMP priority/CSR checks or inherited unit checks were lost")
    return cells


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--close-requirement", "--close-requirements", action="store_true")
    args = parser.parse_args()
    try:
        unit_text = (ROOT / "build/cpu04/results/unit.log").read_text()
        boundary_cells, allowed = parse_cells(unit_text)
        priority_cells = parse_priority_cells(unit_text)
        cells = {**boundary_cells, **priority_cells}
        paths = [("unit.log", "unit")]
        paths += [(f"fast-{name}.log", "fast") for name in ("seed-1", "seed-42", "no-stalls", "long-delay")]
        paths += [(f"cpu04_{test}_test-seed-{seed}.log", "uvm") for test in ("pmp", "csr") for seed in (1, 42)]
        hashes, runs = {}, []
        for filename, tier in paths:
            log = ROOT / "build/cpu04/results" / filename
            run = validate_run(log)
            if (run["cpu"], run["tier"], run["result"]) != (4, tier, "pass"):
                raise EvidenceError("PMP matrix requires positive current CPU4 unit/core/UVM runs")
            build = json.loads((ROOT / run["build_manifest"]).read_text())
            for path, value in {**build["inputs"]["source_hashes"], **run["runner_hashes"]}.items():
                if path in hashes and hashes[path] != value:
                    raise EvidenceError("PMP matrix campaign mixed source snapshots")
                hashes[path] = value
            sidecar = Path(str(log) + ".run.json")
            runs.append({"log": str(log.relative_to(ROOT)), "log_sha256": digest(log),
                         "run_provenance": str(sidecar.relative_to(ROOT)), "run_provenance_sha256": digest(sidecar),
                         "build_fingerprint": run["build_fingerprint"], "tier": tier})
        for path in (Path(__file__).resolve(), ROOT / "cores/cpu04/verification.md",
                     ROOT / "cores/cpu04/verification/pmp-matrix.md"):
            hashes[str(path.relative_to(ROOT))] = digest(path)
        record = {
            "schema_version": 1, "cpu": 4, "status": "pass", "defined": 8112, "hit": 8112,
            "unhit": [], "source_hashes": hashes, "cells": cells, "allowed": allowed, "runs": runs,
            "scope": "CPU04-V004: 4752 legal TOR/NA4/NAPOT permission/lock/M-U/R-W-X/width/boundary cells, 13680 actual RTL comparisons and four invalid/OFF guards. CPU04-V005: 3264 first-matching-entry/multiplicity/lock/origin/access/permission cells and 96 actual CSR lock-write cells over all 16 entries and three address modes.",
            "count_semantics": "Each hit is one separately checked actual-PMP evaluation. Permission prediction uses explicit unencoded byte intervals and a bytewise containment oracle. UVM and whole-core runs separately check retirement, traps, denied side effects and CSR state.",
            "excluded_cells": [
                "One-byte accesses cannot straddle a byte boundary.",
                "CSR WARL rejects W=1,R=0 permission encodings; that WARL behavior remains checked by the existing unit baseline.",
                "A start address2**32 cannot be represented by the architectural32-bit address port. The high-end NA4/NAPOT after case is omitted; nearby starts that wrap are checked and denied.",
                "S-mode is not part of the CPU4 M/U contract.",
            ],
            "reproduce": "make regress CPU=4 JOBS=1 && python3 cores/cpu04/verification/report-pmp-matrix.py --close-requirement",
        }
        target = ROOT / "cores/cpu04/verification/evidence/pmp-matrix.json"
        target.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
        if args.close_requirement:
            path = ROOT / "cores/cpu04/verification/requirements.json"
            ledger = json.loads(path.read_text())
            for row in ledger["requirements"]:
                selected = {"CPU04-V004": boundary_cells, "CPU04-V005": priority_cells}.get(row["id"])
                if selected is None:
                    continue
                row["evidence"] = [
                    {"kind": "run", "path": item["run_provenance"], "result": "pass",
                     "detail": "Current source-bound actual-PMP unit, protected-core or UVM permission/trap/side-effect campaign."}
                    for item in runs
                ] + [{"kind": "coverage", "path": str(target.relative_to(ROOT)),
                      "detail": "Every legal cell in the declared boundary or priority/lock product has a positive independently checked count; unreachable combinations are explicit."}]
                row["interaction_evidence"] = [
                    {"interaction": interaction, "required_cells": sorted(selected), "hit_cells": sorted(selected),
                     "path": str(target.relative_to(ROOT))} for interaction in row["required_interactions"]]
                row["status"], row["open"] = "checked", []
            path.write_text(json.dumps(ledger, indent=2) + "\n")
        print("PASS CPU4 PMP matrices: 4752 boundary +3264 priority +96 CSR-lock cells; 9 canonical runs")
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError, StopIteration) as error:
        print(f"FAIL CPU4 PMP matrix: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

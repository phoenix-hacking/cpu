#!/usr/bin/env python3
"""Revalidate and extract CPU5-7 finite contract matrices from executed runs.

This tool never simulates a DUT or manufactures a coverage sample. The SV
benches mark unique cells only after independent checks and reject missing
cells. We require their exact measured counts, canonical commands, unchanged
build inputs, binary/log hashes, and expected checker-negative signatures.
"""
from __future__ import annotations

import argparse
import hashlib
from itertools import product
import json
from math import prod
from pathlib import Path
import re
import sys

import advanced
from evidence import ROOT, EvidenceError, check_build, validate_run


MATRICES = {
    5: {
        "name": "amo_operand_lane_residency",
        "axes": {"operation": 9, "lane_width": 3, "old_value_class": 5,
                 "operand_class": 5, "observed_hit_miss": 2},
        "field": "amo_cross_cells", "runs": ("l2",),
        "source": "cores/cpu05/tb/cpu05_l2_unit_tb.sv",
        "scope": "Five width-specific value representatives: zero, one, signed maximum, "
                 "signed minimum and all ones. Three lane modes: W-low, W-high and D. "
                 "Serialized L2 interface; no exhaustive 64-bit operand or RVWMO proof.",
    },
    6: {
        "name": "lrsc_owner_lane_interference",
        "axes": {"owner": 2, "lane_width": 3, "interference_case": 10},
        "field": "lrsc_cross_cells",
        "runs": ("unit-seed-1-delay-7", "unit-seed-42-delay-31", "unit-seed-257-delay-0"),
        "source": "cores/cpu06/tb/cpu06_unit_tb.sv",
        "scope": "SC outcomes and fresh retry success after interference ceases. "
                 "Finite fair memory/snoop service; no progress claim under unbounded interference.",
    },
    7: {
        "name": "pairing_priority",
        "axes": {"older_template": 32, "younger_template": 32, "alias_relation": 8,
                 "lane_valid_mask": 4, "fault_mask": 4, "resource_available": 2},
        "field": "pairing_cross_cells", "runs": ("unit",),
        "source": "cores/cpu07/tb/cpu07_unit_tb.sv",
        "scope": "Pairing unit ports: 30 simple ALU templates and representative serial load/jump. "
                 "Unit fault/resource inputs are not synthesized integrated coverage hits. "
                 "Overlapping pipelines and unsupported mixed-unit pairs remain separate.",
    },
}
INHERITED_RUNS = (
    "inherited-seed-1-delay-0", "inherited-seed-1-delay-7", "inherited-seed-42-delay-7",
    "inherited-seed-20261205-delay-31", "inherited-single-no-prediction", "inherited-bimodal",
)
INHERITED_NEGATIVE = "inherited-final-cache-mutation"


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def required_names(cpu: int) -> tuple[str, ...]:
    names = MATRICES[cpu]["runs"]
    return names + INHERITED_RUNS + (INHERITED_NEGATIVE,) if cpu == 7 else names


def parse_cells(cpu: int, text: str) -> dict:
    """Extract unique post-check cell observations, never infer hits from totals."""
    if cpu == 5:
        prefix = "CPU05_AMO_CELL"
        pattern = r"CPU05_AMO_CELL op=(\d+) lane=(\d+) old=(\d+) operand=(\d+) miss=(\d+)"
        shape = (9, 3, 5, 5, 2)
    elif cpu == 6:
        prefix = "CPU06_LRSC_CELL"
        pattern = r"CPU06_LRSC_CELL owner=(\d+) lane=(\d+) interference=(\d+) retry=1"
        shape = (2, 3, 10)
    else:
        prefix = "CPU07_PAIR_CELLS"
        pattern = r"CPU07_PAIR_CELLS older=(\d+) younger=(\d+) checked=([0-9a-fA-F]{64})"
        shape = (32, 32)
    expected = set(product(*(range(size) for size in shape)))
    observed = {}
    masks = {}
    for line in text.splitlines():
        if not line.startswith(prefix):
            continue
        match = re.fullmatch(pattern, line)
        if not match:
            raise EvidenceError("malformed observed matrix cell")
        if cpu == 7:
            key = tuple(int(value) for value in match.groups()[:2])
            bits = int(match.group(3), 16)
            # Each bit is one checked relation/valid/fault/resource cell.
            # Require every bit, including high bits that a truncated mask loses.
            if bits != (1 << 256) - 1:
                raise EvidenceError("pairing group contains an unobserved cell")
            masks[key] = match.group(3).lower()
        else:
            key = tuple(int(value) for value in match.groups())
        if key not in expected or key in observed:
            raise EvidenceError("unexpected or duplicate observed matrix cell")
        observed[key] = 256 if cpu == 7 else 1
    if set(observed) != expected:
        raise EvidenceError("observed matrix cells do not cover the declared Cartesian product")
    cells = {"/".join(map(str, key)): count for key, count in sorted(observed.items())}
    return {"cells": cells, "observed_cells": sum(cells.values()),
            "packed_masks": {"/".join(map(str, key)): value for key, value in sorted(masks.items())}}


def verify_observations(cpu: int, rows: list[dict]) -> dict:
    """Check measured cardinality and nonvacuity independently of report IO."""
    names = [row.get("name") for row in rows]
    if len(names) != len(set(names)) or set(names) != set(required_names(cpu)):
        raise EvidenceError("missing, duplicate, or unexpected matrix run")
    by_name = {row["name"]: row for row in rows}
    spec = MATRICES[cpu]
    goal = prod(spec["axes"].values())
    for name in spec["runs"]:
        row = by_name[name]
        values = row["observations"]
        if row["result"] != "pass" or values.get(spec["field"]) != goal:
            raise EvidenceError(f"{name}: finite matrix is incomplete or not a positive run")
        if cpu == 5 and (values.get("amo", 0) < 1368 or values.get("transactions", 0) < 4815):
            raise EvidenceError("AMO cross did not execute its independent transaction checks")
        if cpu == 6 and values.get("lrsc_retry_successes") != goal:
            raise EvidenceError("LR/SC retry progress witnesses are incomplete")
        if cpu == 7 and values.get("pairing_checks") != 381452:
            raise EvidenceError("pairing matrix did not retain the original independent sweep")
    result = {"name": spec["name"], "axes": spec["axes"], "defined_cells": goal,
              "checked_cells_per_run": {name: by_name[name]["observations"][spec["field"]]
                                        for name in spec["runs"]},
              "scope": spec["scope"]}
    if cpu == 7:
        required = {"tests": 23, "case_mask": 8388607, "rounding_mask": 31,
                    "fault_mask": 63, "trap_events": 23, "final_register_checks": 1472}
        for name in INHERITED_RUNS:
            row = by_name[name]
            values = row["observations"]
            if row["result"] != "pass" or any(values.get(k) != v for k, v in required.items()):
                raise EvidenceError(f"{name}: inherited corpus or final-state checks incomplete")
            if values.get("fp_events", 0) < 100 or any(values.get(k, 0) <= 0 for k in
                    ("compressed_events", "atomic_events", "final_cache_bytes")):
                raise EvidenceError(f"{name}: inherited checker is vacuous")
        negative = by_name[INHERITED_NEGATIVE]
        if negative["result"] != "expected_failure" or negative["observations"] != {
                "expected_fatal": "CPU07_INHERITED_FINAL_CACHE", "fatal_records": 1}:
            raise EvidenceError("inherited dirty-byte negative lacks its exact checker rejection")
        result["inherited_final_state"] = {
            "positive_configurations": len(INHERITED_RUNS),
            "required_per_configuration": required,
            "negative": INHERITED_NEGATIVE,
            "expected_fatal": "CPU07_INHERITED_FINAL_CACHE",
        }
    return result


def extract(cpu: int) -> dict:
    data = advanced.read_manifest(cpu)
    rows, source_hashes, measured = [], {}, {}
    for name in required_names(cpu):
        matches = [r for r in data["runs"] if r["name"] == name]
        if len(matches) != 1:
            raise EvidenceError(f"{name}: canonical manifest must declare exactly one run")
        run = matches[0]
        binary = advanced.binary_path(cpu, run["tier"], data["tiers"][run["tier"]])
        command, coverage = advanced.run_command(data, run, binary)
        log = ROOT / f"build/cpu{cpu:02d}/results/{name}.log"
        record = validate_run(log, coverage=coverage, binary=binary)
        expected = "expected_failure" if run.get("fatal_id") or run.get("standalone_fatal") else "pass"
        if record["command"] != command or record["result"] != expected:
            raise EvidenceError(f"{name}: command or result differs from canonical manifest")
        values = advanced.validate_log(data, run, log.read_text())
        if name in MATRICES[cpu]["runs"]:
            measured[name] = parse_cells(cpu, log.read_text())
            if measured[name]["observed_cells"] != values.get(MATRICES[cpu]["field"]):
                raise EvidenceError("observed cells and completion count disagree")
        built = check_build(binary)
        source_hashes.update(built["inputs"]["source_hashes"])
        rows.append({"name": name, "result": expected, "observations": values,
                     "command": command, "log": advanced.relative(log),
                     "log_sha256": digest(log),
                     "provenance_sha256": digest(Path(str(log) + ".run.json")),
                     "binary_sha256": record["binary_sha256"],
                     "build_fingerprint": record["build_fingerprint"]})
    matrix = verify_observations(cpu, rows)
    for path in (Path(__file__).resolve(), ROOT / "tools/evidence.py", ROOT / "tools/advanced.py"):
        source_hashes[advanced.relative(path)] = digest(path)
    cells = {f"{name}/{cell}": count for name, observation in measured.items()
             for cell, count in observation["cells"].items()}
    return {"schema_version": 1, "cpu": cpu, "status": "pass",
            "evidence_type": "checked_finite_contract_matrix", "defined": len(cells), "unhit": [],
            "cells": cells, "measured": measured,
            "verification_closure": "not_claimed", "matrix": matrix, "runs": rows,
            "source_hashes": dict(sorted(source_hashes.items())),
            "reproduce": f"python3 tools/cpu05_07_matrix_report.py --cpu {cpu}"}


def cpu5_interaction(report: dict, interaction: str) -> dict:
    # Required identities come from the declared axes, hits from parsed records.
    required = ["l2/" + "/".join(map(str, cell)) for cell in
                product(*(range(size) for size in MATRICES[5]["axes"].values()))]
    return {"interaction": interaction,
            "path": "cores/cpu05/verification/evidence/contract-matrices.json",
            "required_cells": sorted(required),
            "hit_cells": sorted(cell for cell, count in report["cells"].items() if count > 0)}


def bind_cpu5_requirement(report: dict, check: bool) -> None:
    path = ROOT / "cores/cpu05/verification/requirements.json"
    ledger = json.loads(path.read_text())
    matches = [row for row in ledger["requirements"] if row["id"] == "CPU05-V004"]
    if len(matches) != 1 or len(matches[0]["required_interactions"]) != 1:
        raise EvidenceError("CPU05-V004 original required interaction is missing or ambiguous")
    row = matches[0]
    measurement = cpu5_interaction(report, row["required_interactions"][0])
    evidence = {"kind": "coverage", "path": measurement["path"],
                "detail": "Generated from the exact 1,350 observed AMO op/lane/old/operand/residency "
                          "cell identities after independent checks. Revalidate with "
                          "python3 tools/cpu05_07_matrix_report.py --cpu 5 --check. "
                          "This finite category cross covers the declared serialized L2 contract."}
    if check:
        if row["status"] != "checked" or row["open"] or row.get("interaction_evidence") != [measurement] or evidence not in row["evidence"]:
            raise EvidenceError("CPU05-V004 is not bound to the current generated matrix")
    else:
        row.update(status="checked", open=[], interaction_evidence=[measurement])
        row["evidence"] = [entry for entry in row["evidence"] if entry["path"] != measurement["path"]] + [evidence]
        path.write_text(json.dumps(ledger, indent=2) + "\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cpu", type=int, choices=(5, 6, 7), required=True)
    parser.add_argument("--check", action="store_true", help="revalidate and compare the retained report; do not write")
    args = parser.parse_args()
    output = ROOT / f"cores/cpu{args.cpu:02d}/verification/evidence/contract-matrices.json"
    try:
        report = extract(args.cpu)
        if args.check:
            if json.loads(output.read_text()) != report:
                raise EvidenceError("retained matrix report differs from current validated evidence")
        else:
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
        if args.cpu == 5:
            bind_cpu5_requirement(report, args.check)
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(f"FAIL CPU{args.cpu} matrix evidence: {error}", file=sys.stderr)
        return 1
    print(f"PASS CPU{args.cpu} matrix: {report['matrix']['defined_cells']} cells in "
          f"{len(MATRICES[args.cpu]['runs'])} source-bound run(s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

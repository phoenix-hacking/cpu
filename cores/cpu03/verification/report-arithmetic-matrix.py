#!/usr/bin/env python3
"""Revalidate executed CPU3 multiply/divide interaction cells and their oracles."""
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


def expected_cells() -> set[str]:
    mul = {f"mul:op={op}:lhs_sign={a}:rhs_sign={b}:high_nonzero={hi}"
           for op in range(4) for a in range(2) for b in range(2) for hi in range(2)
           if not (op >= 2 and a == b == 1 and hi == 0)}
    div = {
        f"div:op={op}:exception={exception}:result_msb={sign}"
        for op, pairs in {
            4: ((0, 1), (1, 1), (2, 0), (2, 1)),
            5: ((0, 1), (2, 0), (2, 1)),
            6: ((0, 0), (0, 1), (1, 0), (2, 0), (2, 1)),
            7: ((0, 0), (0, 1), (2, 0), (2, 1)),
        }.items() for exception, sign in pairs
    }
    return mul | div


def parse_cells(text: str) -> dict[str, int]:
    cells = {}
    for line in text.splitlines():
        if not line.startswith("CPU03_ARITH_CELL"):
            continue
        mul = re.fullmatch(r"CPU03_ARITH_CELL kind=mul op=([0-3]) lhs_sign=([01]) rhs_sign=([01]) high_nonzero=([01]) hits=([0-9]+)", line)
        div = re.fullmatch(r"CPU03_ARITH_CELL kind=div op=([4-7]) exception=([0-2]) result_msb=([01]) hits=([0-9]+)", line)
        if mul:
            op, a, b, high, count = map(int, mul.groups())
            key = f"mul:op={op}:lhs_sign={a}:rhs_sign={b}:high_nonzero={high}"
        elif div:
            op, exception, sign, count = map(int, div.groups())
            key = f"div:op={op}:exception={exception}:result_msb={sign}"
        else:
            raise EvidenceError("malformed CPU3 arithmetic cell")
        if key in cells or count <= 0:
            raise EvidenceError(f"duplicate or empty CPU3 arithmetic cell: {key}")
        cells[key] = count
    if set(cells) != expected_cells():
        raise EvidenceError("CPU3 arithmetic cell inventory is missing or contains impossible cells")
    if re.findall(r"^CPU03_ARITH_MATRIX PASS cells=(\d+)$", text, re.M) != ["46"]:
        raise EvidenceError("missing unique CPU3 arithmetic matrix summary")
    totals = re.findall(r"^CPU03_UNIT_M PASS operations=(\d+) aborts=(\d+) resets=(\d+)$", text, re.M)
    if len(totals) != 1 or tuple(map(int, totals[0])) != (1456, 40, 8):
        raise EvidenceError("CPU3 arithmetic baseline changed without updating the matrix contract")
    if sum(cells.values()) != 1456:
        raise EvidenceError("CPU3 arithmetic cell total differs from independently checked operations")
    for op in range(8):
        prefix = f"{'mul' if op < 4 else 'div'}:op={op}:"
        if sum(count for key, count in cells.items() if key.startswith(prefix)) != 182:
            raise EvidenceError(f"CPU3 arithmetic operation {op} has incomplete corner/abort/reset reuse coverage")
    return cells


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--close-requirements", action="store_true")
    args = parser.parse_args()
    try:
        cells = parse_cells((ROOT / "build/cpu03/results/unit.log").read_text())
        paths = [("unit.log", "unit")]
        paths += [(f"fast-{name}.log", "fast") for name in ("seed-1", "seed-42", "no-stalls", "long-delay")]
        paths += [(f"cpu03_muldiv_test-seed-{seed}.log", "uvm") for seed in (1, 42)]
        hashes, runs = {}, []
        for filename, tier in paths:
            log = ROOT / "build/cpu03/results" / filename
            run = validate_run(log)
            if (run["cpu"], run["tier"], run["result"]) != (3, tier, "pass"):
                raise EvidenceError("arithmetic cells require positive current CPU3 runs")
            build = json.loads((ROOT / run["build_manifest"]).read_text())
            for path, value in {**build["inputs"]["source_hashes"], **run["runner_hashes"]}.items():
                if path in hashes and hashes[path] != value:
                    raise EvidenceError("arithmetic campaign mixed different source snapshots")
                hashes[path] = value
            sidecar = Path(str(log) + ".run.json")
            runs.append({"log": str(log.relative_to(ROOT)), "log_sha256": digest(log),
                         "run_provenance": str(sidecar.relative_to(ROOT)), "run_provenance_sha256": digest(sidecar),
                         "build_fingerprint": run["build_fingerprint"], "tier": tier})
        for path in (Path(__file__).resolve(), ROOT / "cores/cpu03/verification.md",
                     ROOT / "cores/cpu03/verification/arithmetic-matrix.md"):
            hashes[str(path.relative_to(ROOT))] = digest(path)
        record = {
            "schema_version": 1, "cpu": 3, "status": "pass", "defined": 46, "hit": 46, "unhit": [],
            "source_hashes": hashes, "cells": cells, "runs": runs,
            "scope": "CPU03-V001 multiply kind by operand-sign pair by high-half-nonzero; CPU03-V002 divide/remainder kind by zero/signed-overflow/ordinary by result MSB. Actual iterative RTL checked independently before sampling every cell. Whole-core canonical runs and both UVM arithmetic seeds independently compare retirement.",
            "count_semantics": "Each count is one completed, independently checked iterative-unit request; total1456. Multiply high-half uses the operation's signedness, with signed operands for the sign-insensitive MUL low-half instruction. Unsigned result sign means bit31, not a negative mathematical value.",
            "excluded_cells": {
                "multiply": "MULHSU with both encoded MSBs set has a negative nonzero full product; MULHU with both MSBs set has product>=2**62. Neither can have a zero high half.",
                "division": "DIV/DIVU by zero return all ones. Only signed DIV/REM have a signed overflow case; overflow returns 0x80000000/0 respectively. No other cross cells are excluded.",
            },
            "reproduce": "make regress CPU=3 JOBS=1 && python3 cores/cpu03/verification/report-arithmetic-matrix.py --close-requirements",
        }
        target = ROOT / "cores/cpu03/verification/evidence/arithmetic-matrix.json"
        target.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
        if args.close_requirements:
            path = ROOT / "cores/cpu03/verification/requirements.json"
            ledger = json.loads(path.read_text())
            for row in ledger["requirements"]:
                prefix = {"CPU03-V001": "mul:", "CPU03-V002": "div:"}.get(row["id"])
                if prefix is None:
                    continue
                selected = sorted(key for key in cells if key.startswith(prefix))
                row["evidence"] = [
                    {"kind": "run", "path": item["run_provenance"], "result": "pass",
                     "detail": "Current canonical unit, whole-core or UVM arithmetic campaign with independent result/retirement checking."}
                    for item in runs
                ] + [{"kind": "coverage", "path": str(target.relative_to(ROOT)),
                      "detail": "Measured complete legal arithmetic interaction product, including positive counts, explicit impossible cells and raw run identities."}]
                row["interaction_evidence"] = [
                    {"interaction": interaction, "required_cells": selected, "hit_cells": selected,
                     "path": str(target.relative_to(ROOT))} for interaction in row["required_interactions"]]
                row["status"], row["open"] = "checked", []
            path.write_text(json.dumps(ledger, indent=2) + "\n")
        print("PASS CPU3 arithmetic matrix: 30 multiply +16 divide cells,1456 comparisons,7 current canonical runs")
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError) as error:
        print(f"FAIL CPU3 arithmetic matrix: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

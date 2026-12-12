#!/usr/bin/env python3
"""Validate executed CPU2 dependency cells and reset GPR witnesses.

These finite witnesses supplement the original requirement ledger. They do not
infer an unobserved forwarding-stage, stall-vector or reset-coincidence cross.
"""
from __future__ import annotations

import argparse
import hashlib
import itertools
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import EvidenceError, validate_run  # noqa: E402
from suite_log import validate_suite_log  # noqa: E402

OPERATIONS = ("ADD", "SUB", "SLL", "SLT", "SLTU", "XOR", "SRL", "SRA", "OR", "AND")
ALIASES = ("distinct", "producer", "other_source")
PRESSURES = ("flowing", "older_delayed_load")
FORWARDING = ("retained", "writeback", "memory")
PHASES = ("instruction_request_held", "instruction_response_pending", "decode_occupied",
          "execute_occupied", "memory_occupied", "writeback_occupied", "data_request_held",
          "data_response_pending", "fetch_buffer_occupied", "redirect")
CANONICAL = {
    "seed-1": ["+SEED=1"],
    "seed-42": ["+SEED=42"],
    "no-stalls": ["+SEED=1", "+NO_STALLS"],
    "long-delay": ["+SEED=20261205", "+MAX_DELAY=31"],
}


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def dependency_label(values: tuple[int, int, int, int, int]) -> str:
    distance, source, operation, alias, pressure = values
    return (f"distance={distance}:source=rs{source+1}:operation={OPERATIONS[operation]}:"
            f"destination={ALIASES[alias]}:pressure={PRESSURES[pressure]}")


def extract(text: str) -> dict:
    expected = set(itertools.product(range(1, 5), range(2), range(10), range(3), range(2)))
    dependency = {}
    resets = {}
    for line in text.splitlines():
        if line.startswith("COVER CPU02_DEPENDENCY "):
            match = re.fullmatch(
                r"COVER CPU02_DEPENDENCY distance=(\d+) source=(\d+) operation=(\d+) "
                r"alias=(\d+) pressure=(\d+) forwarding=(\d+) execute=(\d+) retirement=(\d+)", line)
            if not match:
                raise EvidenceError("malformed CPU2 dependency witness")
            values = tuple(map(int, match.groups()))
            key = values[:5]
            if key not in expected or key in dependency or values[5] > 2 or values[6:] != (1, 1):
                raise EvidenceError("missing, duplicate, invalid or non-executed CPU2 dependency cell")
            dependency[key] = FORWARDING[values[5]]
        elif line.startswith("COVER CPU02_RESET "):
            match = re.fullmatch(
                r"COVER CPU02_RESET phase=(\d+) epoch=(before|after) zero_mask=fffffffe "
                r"dirty_mask=fffffffe (?:occupied=([01]{5}) redirect=([01]) ipending=([01]) "
                r"dpending=([01])|retired=(\d+))", line)
            if not match:
                raise EvidenceError("CPU2 reset witness must check zero and distinct dirty values for all 31 GPRs")
            phase, epoch = int(match[1]), match[2]
            key = (phase, epoch)
            if phase not in range(10) or key in resets:
                raise EvidenceError("duplicate or out-of-range CPU2 reset phase")
            if epoch == "before":
                if match[3] is None:
                    raise EvidenceError("CPU2 reset antecedent lacks actual occupancy/ownership")
                occupied = int(match[3], 2)
                # Exact stage predicates chosen by the bench, independently
                # checked again rather than inferred from the phase label.
                required_stage = {2: 1, 3: 2, 4: 3, 5: 4, 8: 0}.get(phase)
                if required_stage is not None and not (occupied & (1 << required_stage)):
                    raise EvidenceError("CPU2 reset did not occupy its requested pipeline stage")
                if (phase == 1 and match[5] != "1") or (phase == 7 and match[6] != "1"):
                    raise EvidenceError("CPU2 pending-response reset has no accepted owner")
                if phase == 9 and match[4] != "1":
                    raise EvidenceError("CPU2 redirect reset has no redirect antecedent")
                resets[key] = {"stage_valid": match[3], "redirect": int(match[4]),
                               "instruction_pending": int(match[5]), "data_pending": int(match[6])}
            else:
                if match[7] != "64":
                    raise EvidenceError("CPU2 restart lacks the complete 64-instruction checked program")
                resets[key] = {"retired": 64}
    if set(dependency) != expected:
        raise EvidenceError(f"incomplete CPU2 dependency product: {len(dependency)}/480")
    if set(resets) != set(itertools.product(range(10), ("before", "after"))):
        raise EvidenceError(f"incomplete CPU2 reset epochs: {len(resets)}/20")
    return {
        "dependency": {dependency_label(key): dependency[key] for key in sorted(dependency)},
        "reset": {f"{PHASES[key[0]]}:epoch={key[1]}": resets[key] for key in sorted(resets)},
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", action="store_true", help="record partial witnesses without closing broader requirements")
    args = parser.parse_args()
    try:
        sources, runs, cells = {}, [], {}
        for label, arguments in CANONICAL.items():
            log = ROOT / f"build/cpu02/results/fast-{label}.log"
            run = validate_run(log)
            if (run["cpu"], run["tier"], run["result"]) != (2, "fast", "pass"):
                raise EvidenceError("requires positive CPU2 standalone provenance")
            if run["command"] != ["build/cpu02/fast/cpu02_tb", *arguments]:
                raise EvidenceError(f"{log.name}: wrong canonical invocation")
            text = log.read_text()
            validate_suite_log("cpu02", "fast", text)
            measured = extract(text)
            for matrix, values in measured.items():
                for cell in values:
                    name = f"{matrix}:{cell}"
                    cells[name] = cells.get(name, 0) + 1
            build = json.loads((ROOT / run["build_manifest"]).read_text())
            for name, value in {**build["inputs"]["source_hashes"], **run["runner_hashes"]}.items():
                if name in sources and sources[name] != value:
                    raise EvidenceError("CPU2 canonical runs have mixed source identities")
                sources[name] = value
            sidecar = Path(str(log) + ".run.json")
            runs.append({"configuration": label, "command": run["command"],
                         "log": str(log.relative_to(ROOT)), "log_sha256": digest(log),
                         "run_provenance": str(sidecar.relative_to(ROOT)),
                         "run_provenance_sha256": digest(sidecar),
                         "build_fingerprint": run["build_fingerprint"], "observations": measured})
        for name in ("cores/cpu02/verification/report-interactions.py", "cores/cpu02/verification/tests.md"):
            sources[name] = digest(ROOT / name)
        record = {"schema_version": 1, "cpu": 2, "status": "pass", "source_hashes": sources,
                  "defined": len(cells), "hit": len(cells), "unhit": [], "cells": cells, "runs": runs,
                  "scope": "480 executed ALU/source/distance/destination-alias/older-memory-pressure cells and 20 reset antecedent/restart epochs, each in four canonical configurations. All 31 GPRs are checked zero and distinct dirty in every reset epoch. The observed forwarding source and occupied stage mask are retained; unexecuted forwarding-stage, stall-vector and reset-coincidence products remain open.",
                  "count_semantics": "A positive count is one independently checked finite-cell witness per canonical configuration; it is not an arbitrary-program correctness percentage.",
                  "reproduce": "make fast-regress CPU=2 JOBS=1 && python3 cores/cpu02/verification/report-interactions.py"}
        output = ROOT / "cores/cpu02/verification/evidence/interactions.json"
        output.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
        if args.bind:
            path = ROOT / "cores/cpu02/verification/requirements.json"
            ledger = json.loads(path.read_text())
            for row in ledger["requirements"]:
                if row["id"] in ("CPU02-V001", "CPU02-V012"):
                    row["partial_interaction_evidence"] = [{"path": str(output.relative_to(ROOT)),
                        "matrices": ["dependency" if row["id"].endswith("001") else "reset"],
                        "detail": record["scope"]}]
            path.write_text(json.dumps(ledger, indent=2) + "\n")
        print(f"PASS CPU2 interaction witnesses: {len(cells)}/500 finite cells, four source-bound canonical runs")
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError) as error:
        print(f"FAIL CPU2 interaction witnesses: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

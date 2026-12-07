#!/usr/bin/env python3
"""Extract bounded CPU12 unit witnesses from current canonical, source-bound runs.

This report never promotes a curriculum requirement to checked. A complete
bounded submatrix or marginal is not the full cross in verification.md.
"""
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

SCRIPT = Path(__file__).resolve()
OUTPUT = ROOT / "cores/cpu12/verification/evidence/unit-interactions.json"
SPECS = {
    "aligner": ("wide", "wide-directed", "CPU12_ALIGNER_PASS", []),
    "predictor": ("predictor", "predictor-directed", "CPU12_PREDICTOR_PASS", []),
    "normal": ("frontend", "frontend-directed", "CPU12_FRONTEND_PASS", []),
    "tiny": ("unit-small", "frontend-small-directed", "CPU12_FRONTEND_PASS", []),
    "normal_override": ("frontend", "frontend-overrides", "CPU12_FRONTEND_PASS", ["+OVERRIDE"]),
    "tiny_override": ("unit-small", "frontend-small-overrides", "CPU12_FRONTEND_PASS", ["+OVERRIDE"]),
}
CONFIGURATIONS = {
    "normal": {"ftq_entries": 8, "backing_latency": 4},
    "tiny": {"ftq_entries": 2, "backing_latency": 8},
}


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path: Path) -> str:
    return str(path.relative_to(ROOT))


def summary(text: str, marker: str) -> dict[str, int]:
    lines = re.findall(r"^" + re.escape(marker) + r"\b(.*)$", text, re.M)
    if len(lines) != 1:
        raise EvidenceError(f"expected exactly one {marker} summary")
    result = {}
    for item in lines[0].split():
        match = re.fullmatch(r"([a-z][a-z0-9_]*)=(0x[0-9a-fA-F]+|[0-9]+)", item)
        if not match or match[1] in result:
            raise EvidenceError(f"malformed or duplicate summary field: {item}")
        result[match[1]] = int(match[2], 16 if match[2].startswith("0x") else 10)
    if not result:
        raise EvidenceError(f"empty {marker} summary")
    return result


def measured_mask(metrics: dict[str, int], field: str, labels: list[str]) -> dict:
    if field not in metrics:
        raise EvidenceError(f"missing measured field {field}")
    value = metrics[field]
    limit = (1 << len(labels)) - 1
    if value < 0 or value > limit:
        raise EvidenceError(f"out-of-range {field}: {value}")
    cells = {label: int(bool(value & (1 << bit))) for bit, label in enumerate(labels)}
    if value != limit:
        raise EvidenceError(f"passing unit left {field} cells unhit: {[k for k,v in cells.items() if not v]}")
    return {"field": field, "mask": hex(value), "defined": len(cells),
            "hit": sum(cells.values()), "unhit": [], "cells": cells,
            "count_semantics": "one observed witness per set bit; not execution frequency"}


def positive(metrics: dict[str, int], *names: str) -> None:
    for name in names:
        if metrics.get(name, 0) <= 0:
            raise EvidenceError(f"missing nonvacuity witness {name}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--no-attach", action="store_true", help="write the measured record without updating requirements links")
    args = parser.parse_args()
    try:
        manifest_path = ROOT / "cores/cpu12/verification/sources.json"
        manifest = json.loads(manifest_path.read_text())
        selected = {(row["tier"], row["name"]): row for row in manifest["runs"]}
        expected_parameters = {"frontend": {}, "unit-small": {"FTQ": 2, "BACKING": 8}}
        for tier, parameters in expected_parameters.items():
            if manifest["tiers"][tier].get("parameters", {}) != parameters:
                raise EvidenceError(f"{tier}: configuration differs from this report's declared matrix")
        bench = (ROOT / "cores/cpu12/tb/cpu12_frontend_tb.sv").read_text()
        defaults = re.search(r"module\s+cpu12_frontend_tb\s*#\(parameter\s+int\s+FTQ\s*=\s*(\d+)\s*,\s*BACKING\s*=\s*(\d+)\s*\)", bench)
        if defaults is None or tuple(map(int, defaults.groups())) != (8, 4):
            raise EvidenceError("normal frontend defaults changed; review the declared configuration matrix")
        source_hashes: dict[str, str] = {}
        runs: dict[str, dict] = {}
        metrics: dict[str, dict[str, int]] = {}
        for key, (tier, name, marker, arguments) in SPECS.items():
            configured = selected.get((tier, name))
            if configured is None or configured.get("args", []) != arguments:
                raise EvidenceError(f"canonical run {tier}/{name} missing or its command changed")
            log = ROOT / f"build/cpu12/results/{name}.log"
            run = validate_run(log)
            if run["cpu"] != 12 or run["tier"] != tier or run["result"] != "pass":
                raise EvidenceError(f"{name}: requires positive CPU12 {tier} provenance")
            if any(argument not in run["command"] for argument in arguments) or (not arguments and "+OVERRIDE" in run["command"]):
                raise EvidenceError(f"{name}: provenance command is for the wrong campaign")
            metrics[key] = summary(log.read_text(), marker)
            build_path = ROOT / run["build_manifest"]
            build = json.loads(build_path.read_text())
            for path, checksum in build["inputs"]["source_hashes"].items():
                if path in source_hashes and source_hashes[path] != checksum:
                    raise EvidenceError(f"inconsistent current-source snapshots: {path}")
                source_hashes[path] = checksum
            sidecar = Path(str(log) + ".run.json")
            runs[key] = {
                "tier": tier, "campaign": name, "marker": marker,
                "log": relative(log), "log_sha256": digest(log),
                "run_provenance": relative(sidecar), "run_provenance_sha256": digest(sidecar),
                "build_manifest": relative(build_path), "build_manifest_sha256": digest(build_path),
                "input_fingerprint": run["input_fingerprint"], "build_fingerprint": run["build_fingerprint"],
                "binary_sha256": run["binary_sha256"], "runner_hashes": run["runner_hashes"],
                "command": run["command"], "metrics": metrics[key],
            }
        matrices: dict[str, dict] = {}
        matrices["aligner_offset_length"] = measured_mask(metrics["aligner"], "layout_mask", [
            f"offset_halfwords={offset}:length_mask={pattern:04b}"
            for offset in range(8) for pattern in range(16)])
        matrices["aligner_offset_length"].update({"kind": "joint_cells", "runs": ["aligner"],
            "scope": "Eight starting offsets by sixteen four-lane 16/32-bit length patterns (bit n marks a 32-bit instruction in lane n); branch placement/outcome is not part of this submatrix."})
        ras_actions = ("none", "pop", "push", "pop_push")
        matrices["ras_action_depth"] = measured_mask(metrics["predictor"], "ras_cross_mask", [
            f"action={action}:depth={depth}" for action in ras_actions for depth in range(9)])
        matrices["ras_action_depth"].update({"kind": "joint_cells", "runs": ["predictor"],
            "scope": "Four RISC-V RAS hint actions by depths zero through eight; checkpoint age and recovery cause are separate obligations."})
        for matrix, field, labels, description in (
            ("provider_states", "provider_mask", [f"provider={n}" for n in range(4)], "Base plus three geometric-history providers."),
            ("tagged_counter_states", "counter_mask", [f"counter={n}" for n in range(-4, 4)], "All signed three-bit tagged direction counter states."),
        ):
            matrices[matrix] = measured_mask(metrics["predictor"], field, labels)
            matrices[matrix].update({"kind": "marginal_states", "runs": ["predictor"],
                "scope": description + " No joint provider/tag/usefulness/allocation coverage is inferred by this subset report."})
        positive(metrics["predictor"], "backing_context", "saved_context", "metadata", "ras", "indirect")
        epoch_labels = ("held_response_scenario_completed", "response_edge_scenario_completed",
                        "context_code_change_scenario_completed", "stale_refill_observed")
        for configuration in CONFIGURATIONS:
            observed = metrics[configuration]
            positive(observed, "ownership_checks", "four_wide_dispatch", "four_wide_retire", "stale_refills", "stale_predictions", "prefetches")
            for suffix, field, labels, kind, scope in (
                ("accepted_prefix", "prefix_mask", [f"accepted={n}" for n in range(5)], "marginal_states", "Observed accepted dispatch prefixes; no dependency/resource/fault product is inferred."),
                ("epoch_scenarios", "epoch_mask", list(epoch_labels), "scenario_completion_witnesses", "Three executed checked synchronization scenarios plus an observed stale response; individual response-phase collision counts are not reported by this mask."),
                ("lookahead_degree", "degree_mask", [f"degree={n}" for n in range(5)], "marginal_states", "Observed bounded lookahead values; pressure/confidence/utility joint cells remain separate."),
            ):
                name = f"{configuration}_{suffix}"
                matrices[name] = measured_mask(observed, field, labels)
                matrices[name].update({"kind": kind, "runs": [configuration], "configuration": CONFIGURATIONS[configuration], "scope": scope})
        cells = {}
        for configuration in CONFIGURATIONS:
            key = configuration + "_override"
            positive(metrics[key], "accepted", "beneficial", "harmful", "recoveries", "ownership_checks")
            for outcome in ("beneficial", "harmful"):
                cells[f"configuration={configuration}:outcome={outcome}"] = metrics[key][outcome]
        matrices["backing_target_override"] = {"kind": "joint_cells", "runs": ["normal_override", "tiny_override"],
            "configurations": CONFIGURATIONS, "defined": 4, "hit": sum(v > 0 for v in cells.values()), "unhit": [], "cells": cells,
            "count_semantics": "independently classified retired target outcomes",
            "scope": "Two declared coupled FTQ/latency configurations by beneficial/harmful target change; not an independent FTQ-depth by latency sweep or the full younger-depth/reuse product."}
        flat = {f"{name}/{cell}": count for name, matrix in matrices.items() for cell, count in matrix["cells"].items()}
        for path in (SCRIPT, ROOT / "tools/evidence.py", ROOT / "cores/cpu12/verification.md",
                     *(ROOT / "cores/cpu12/verification" / filename for filename in ("interface.md", "events.md", "unit-oracles.md", "contract.md"))):
            source_hashes[relative(path)] = digest(path)
        record = {"schema_version": 1, "cpu": 12, "status": "pass", "partial_only": True,
            "full_requirement_closure": False,
            "scope": "Measured bounded subproducts, marginals and scenario witnesses; this subset report does not establish larger mandatory curriculum interaction products.",
            "defined": len(flat), "hit": sum(value > 0 for value in flat.values()), "unhit": [cell for cell, value in flat.items() if value <= 0],
            "source_hashes": source_hashes, "script_identity": {"path": relative(SCRIPT), "sha256": digest(SCRIPT)},
            "cells": flat, "matrices": matrices, "runs": runs,
            "reproduce": "python3 cores/cpu12/verification/report-unit-interactions.py"}
        for output in (OUTPUT, ROOT / "build/cpu12/results/unit-interactions.json"):
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
        if not args.no_attach:
            path = ROOT / "cores/cpu12/verification/requirements.json"
            requirements = json.loads(path.read_text())
            mapping = {
                "CPU12-V001": ["normal_accepted_prefix", "tiny_accepted_prefix"],
                "CPU12-V002": ["aligner_offset_length"],
                "CPU12-V003": ["backing_target_override"],
                "CPU12-V004": ["provider_states", "tagged_counter_states"],
                "CPU12-V007": ["ras_action_depth"],
                "CPU12-V011": ["normal_epoch_scenarios", "tiny_epoch_scenarios"],
                "CPU12-V012": ["normal_accepted_prefix", "tiny_accepted_prefix"],
                "CPU12-V013": ["normal_lookahead_degree", "tiny_lookahead_degree"],
            }
            for row in requirements["requirements"]:
                names = mapping.get(row["id"])
                if names is None:
                    continue
                entries = [entry for entry in row.get("partial_interaction_evidence", []) if entry.get("path") != relative(OUTPUT)]
                entries.append({"path": relative(OUTPUT), "full_requirement_closure": False,
                    "original_required_interactions": row["required_interactions"], "matrices": names,
                    "measured_cells": sum(matrices[name]["hit"] for name in names),
                    "scope": "Only the named measured subproducts/marginals/scenario witnesses. Remaining dimensions of the original full products are not inferred."})
                row["partial_interaction_evidence"] = entries
            path.write_text(json.dumps(requirements, indent=2) + "\n")
        print(f"PASS CPU12 partial unit interactions: {record['hit']}/{record['defined']} declared witnesses in {len(matrices)} bounded sets; {len(runs)} validated current-source canonical runs; full requirement closure unchanged")
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError) as error:
        print(f"FAIL CPU12 partial unit interactions: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

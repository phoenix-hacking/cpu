#!/usr/bin/env python3
"""Verify the bounded CPU11 final-CSR experiment and its checker sensitivity.

All processor and checker semantics remain in SystemVerilog. This utility
validates the eight existing fast/inherited runs, executes a focused positive
control and observation negative with the same fast binary, and records their
exact provenance.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))
from advanced import binary_path, read_manifest, run_command, run_one, validate_log  # noqa: E402
from evidence import EvidenceError, validate_run  # noqa: E402


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    try:
        manifest = read_manifest(11)
        runs = [run for run in manifest["runs"] if run["tier"] in {"fast", "inherited"}]
        if len(runs) != 8 or any(run.get("fatal_id") or run.get("standalone_fatal") for run in runs):
            raise EvidenceError("review the bounded experiment if the canonical campaign changes")
        control = {"tier": "fast", "name": "csr-state-control",
                   "args": ["+PROFILE=5", "+SEED=1", "+MAX_DELAY=7"],
                   "exact": {"stage": 11, "tests": 1, "csr_checks": 1},
                   "minimum": {"events": 1, "store_checks": 0, "policy_comparisons": 0}}
        binary = binary_path(11, "fast", manifest["tiers"]["fast"])
        run_one(manifest, control, binary)
        runs.append(control)
        records, sources = [], {}
        for run in runs:
            binary = binary_path(11, run["tier"], manifest["tiers"][run["tier"]])
            log = ROOT / f"build/cpu11/results/{run['name']}.log"
            command, coverage = run_command(manifest, run, binary)
            provenance = validate_run(log, coverage=coverage, binary=binary)
            if provenance["result"] != "pass" or provenance["command"] != command:
                raise EvidenceError(f"{run['name']}: requires its exact canonical positive run")
            observations = validate_log(manifest, run, log.read_text())
            expected_cases = 1 if run["name"] == control["name"] else (75 if run["tier"] == "fast" else 23)
            if observations.get("csr_checks") != expected_cases or observations.get("tests") != expected_cases:
                raise EvidenceError(f"{run['name']}: every actual completed program must check DUT CSRs")
            build = json.loads((ROOT / provenance["build_manifest"]).read_text())
            for path, value in {**build["inputs"]["source_hashes"], **provenance["runner_hashes"]}.items():
                if path in sources and sources[path] != value:
                    raise EvidenceError("the campaigns use inconsistent source snapshots")
                sources[path] = value
            sidecar = Path(str(log) + ".run.json")
            records.append({"name": run["name"], "tier": run["tier"], "command": command,
                            "observations": observations, "log": str(log.relative_to(ROOT)),
                            "log_sha256": digest(log), "run_provenance": str(sidecar.relative_to(ROOT)),
                            "run_provenance_sha256": digest(sidecar),
                            "build_fingerprint": provenance["build_fingerprint"],
                            "binary_sha256": provenance["binary_sha256"]})

        negative = {"tier": "fast", "name": "csr-state-negative",
                    "args": [*control["args"], "+CSR_NEGATIVE"],
                    "standalone_fatal": "CPU11_FULLCORE_CSR"}
        binary = binary_path(11, "fast", manifest["tiers"]["fast"])
        run_one(manifest, negative, binary)
        log = ROOT / "build/cpu11/results/csr-state-negative.log"
        provenance = validate_run(log, binary=binary)
        command, _ = run_command(manifest, negative, binary)
        if provenance["result"] != "expected_failure" or provenance["command"] != command:
            raise EvidenceError("CSR negative must be the exact same-binary observation experiment")
        validate_log(manifest, negative, log.read_text())
        if provenance["binary_sha256"] != next(row["binary_sha256"] for row in records if row["tier"] == "fast"):
            raise EvidenceError("negative and positive control use different binaries")
        script = Path(__file__).resolve()
        sources[str(script.relative_to(ROOT))] = digest(script)
        record = {
            "schema_version": 1, "cpu": 11, "status": "pass", "source_hashes": sources,
            "scope": "Actual exposed DUT CSR state equals the independent architectural model at each completed CPU11 program boundary; only mcycle is normalized.",
            "checked_programs": sum(row["observations"]["csr_checks"] for row in records),
            "architectural_events": sum(row["observations"]["events"] for row in records),
            "positive_runs": records,
            "negative": {"name": negative["name"], "fatal": negative["standalone_fatal"],
                         "corruption": "Flip one minstret bit in the actual sampled observation; do not change DUT or reference state.",
                         "command": command, "log": str(log.relative_to(ROOT)), "log_sha256": digest(log),
                         "run_provenance": str(log.relative_to(ROOT)) + ".run.json",
                         "run_provenance_sha256": digest(Path(str(log) + ".run.json")),
                         "build_fingerprint": provenance["build_fingerprint"],
                         "binary_sha256": provenance["binary_sha256"]},
            "limitations": ["Boundary comparisons do not prove every intermediate CSR transition.",
                            "Physical-clock mcycle equality is excluded; minstret and all other exposed fields are compared.",
                            "This bounded experiment does not close the complete CPU11 curriculum interaction products, formal properties or OS qualification."]}
        output = ROOT / "cores/cpu11/verification/evidence/csr-state.json"
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
        print(f"PASS CPU11 final CSR experiment: {record['checked_programs']} programs, "
              f"{record['architectural_events']} architectural events, eight canonical positives, "
              "one focused positive control and one exact same-binary negative")
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError) as error:
        print(f"FAIL CPU11 final CSR experiment: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

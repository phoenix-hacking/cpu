#!/usr/bin/env python3
"""Require CPU2's dirty-to-zero restart checks to reject a retained x31.

The production RTL is never rewritten. A passing source-bound canonical
baseline is mandatory, followed by a successfully compiled isolated mutant and
exactly the expected architectural-checker failure at the first restarted epoch.
"""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import re
import resource
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))
from evidence import EvidenceError, _sources, validate_run  # noqa: E402
from suite_log import validate_suite_log  # noqa: E402

ANCHOR = "for (int r = 0; r < 32; r++) gpr_q[r] <= 32'b0;"
MUTANT = "for (int r = 0; r < 31; r++) gpr_q[r] <= 32'b0; // INTENTIONAL: x31 survives reset"


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(command: list[str], log: Path, timeout: int) -> tuple[int, str]:
    def no_core() -> None:
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with log.open("w") as output:
        output.write("COMMAND " + json.dumps(command) + "\n")
        output.flush()
        result = subprocess.run(command, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT,
                                timeout=timeout, check=False, preexec_fn=no_core)
    return result.returncode, log.read_text()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verilator", default=str(ROOT / ".tools/python/verilator/bin/verilator"))
    parser.add_argument("--jobs", type=int, default=1)
    args = parser.parse_args()
    try:
        baseline = ROOT / "build/cpu02/results/fast-no-stalls.log"
        provenance = validate_run(baseline)
        if ((provenance["cpu"], provenance["tier"], provenance["result"]) != (2, "fast", "pass") or
                provenance["command"] != ["build/cpu02/fast/cpu02_tb", "+SEED=1", "+NO_STALLS"]):
            raise EvidenceError("reset mutation requires the passing current canonical unstalled baseline")
        validate_suite_log("cpu02", "fast", baseline.read_text())
        if "COVER CPU02_RESET phase=0 epoch=after zero_mask=fffffffe dirty_mask=fffffffe retired=64" not in baseline.read_text():
            raise EvidenceError("positive baseline did not execute the repaired reset check")
        source_paths = _sources(2, "fast")
        sources = {str(path.relative_to(ROOT)): digest(path) for path in source_paths}
        sources[str(Path(__file__).resolve().relative_to(ROOT))] = digest(Path(__file__).resolve())
        sources.update(provenance["runner_hashes"])
        original_path = ROOT / "cores/cpu02/rtl/cpu02_core.sv"
        original = original_path.read_text()
        if original.count(ANCHOR) != 1:
            raise EvidenceError("reset assignment changed; review the mutation anchor")
        directory = ROOT / "build/cpu02/reset-mutation"
        directory.mkdir(parents=True, exist_ok=True)
        mutated = directory / "cpu02_core.sv"
        mutated.write_text(original.replace(ANCHOR, MUTANT))
        obj = directory / "obj"
        compile_sources = [str(mutated if path == original_path else path) for path in source_paths]
        command = [args.verilator, "--binary", "--timing", "--assert", "--trace", "-Wall",
                   "-j", str(args.jobs), "--top-module", "cpu02_tb", "--Mdir", str(obj),
                   "-o", "cpu02_tb", *compile_sources]
        build_log = directory / "build.log"
        code, _ = run(command, build_log, 600)
        if code != 0:
            raise EvidenceError("reset mutant failed compilation; this is not checker detection")
        binary = obj / "cpu02_tb"
        run_command = [str(binary), "+SEED=1", "+NO_STALLS"]
        run_log = directory / "run.log"
        code, text = run(run_command, run_log, 120)
        fatals = re.findall(r"^\[[0-9]+\] %Fatal: ([^\n]+)$", text, re.M)
        errors = re.findall(r"^%Error: ([^\n]+)$", text, re.M)
        location = re.match(r"([^:]+):([0-9]+):", fatals[0]) if len(fatals) == 1 else None
        if (code != 1 or len(fatals) != 1 or "Architectural retirement mismatch" not in fatals[0] or
                not location or len(errors) != 1 or
                not errors[0].endswith(f"{location[1]}:{location[2]}: Verilog $stop") or
                "Mismatch test=restart_after_reset_phase_0" not in text or
                "PASS CPU02 tests=" in text):
            raise EvidenceError("reset mutant was not rejected by the intended first-restart architectural checker")
        for name, value in sources.items():
            if digest(ROOT / name) != value:
                raise EvidenceError(f"source changed during reset mutation: {name}")
        files = {str(path.relative_to(ROOT)): digest(path)
                 for path in (baseline, Path(str(baseline) + ".run.json"),
                              mutated, binary, build_log, run_log)}
        record = {"schema_version": 1, "cpu": 2, "status": "pass", "source_hashes": sources,
                  "files_sha256": files, "build_command": command, "run_command": run_command,
                  "baseline_build_fingerprint": provenance["build_fingerprint"],
                  "baseline": str(baseline.relative_to(ROOT)), "build_exit_code": 0,
                  "mutant_exit_code": code, "expected_failure": "Architectural retirement mismatch",
                  "required_case": "restart_after_reset_phase_0", "fatal_records": 1,
                  "description": "Stop resetting x31 in an isolated production-RTL copy. The current independent retirement oracle must reject a stale value when the restarted program reads x31 before overwriting it.",
                  "production_sources_unchanged": True,
                  "reproduce": "python3 cores/cpu02/verification/check-reset-mutation.py"}
        (ROOT / "cores/cpu02/verification/evidence/reset-mutation.json").write_text(
            json.dumps(record, indent=2, sort_keys=True) + "\n")
        # Only generated intermediates from this completed isolated build are
        # discarded. The executable, mutant RTL, commands and logs are retained.
        for path in obj.iterdir():
            if path.is_file() and path != binary:
                path.unlink()
        print("PASS CPU2 retained-x31 RTL mutation: exact architectural rejection at first restarted epoch; production unchanged")
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"FAIL CPU2 reset mutation: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

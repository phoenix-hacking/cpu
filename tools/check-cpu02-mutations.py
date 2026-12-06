#!/usr/bin/env python3
"""Build a clean CPU2 and two deliberately broken, isolated RTL copies.

A mutation is detected only when compilation succeeds and the independent SV
checker rejects execution with a specific architectural/side-effect diagnostic.
Compiler errors, tool errors, watchdogs, and missing coverage are not detections.
Production RTL is never rewritten. No Python CPU/reference model is involved.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys

from suite_log import validate_suite_log

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    "cores/cpu01/rtl/cpu01_pkg.sv", "cores/cpu02/rtl/cpu02_pkg.sv", "shared/rtl/rv32i_decode.sv",
    "shared/rtl/rv32i_alu.sv", "cores/cpu02/rtl/cpu02_core.sv", "cores/cpu01/tb/cpu01_ref_pkg.sv",
    "cores/cpu02/tb/cpu02_tb.sv",
]
MUTATIONS = [
    {
        "id": "forwarding_priority",
        "requirement": "CPU02-V002",
        "description": "Give an older WB rs1 producer priority over a younger matching MEM producer.",
        "before": "      // MUTATION ANCHOR: younger MEM must override an older matching WB.\n"
                  "      if (mem_q.valid && mem_q.trace.rd_we && mem_q.trace.rd_addr == ex_q.dec.rs1) begin",
        "after": "      // INTENTIONAL MUTATION: an older WB match incorrectly defeats MEM.\n"
                 "      if (mem_q.valid && mem_q.trace.rd_we && mem_q.trace.rd_addr == ex_q.dec.rs1 &&\n"
                 "          !(wb_forwardable && wb_q.trace.rd_addr == ex_q.dec.rs1)) begin",
        "markers": ["Architectural retirement mismatch"],
    },
    {
        "id": "kill_versus_stall",
        "requirement": "CPU02-V005/CPU02-V007/CPU02-V008",
        "description": "Incorrectly gate IF/ID kill by ID readiness, allowing a stalled wrong path to survive.",
        "before": "      // MUTATION ANCHOR: kill has priority over every IF/ID stall or transfer.\n"
                  "      if (flush_front) begin",
        "after": "      // INTENTIONAL MUTATION: ID backpressure incorrectly suppresses kill.\n"
                 "      if (flush_front && id_ready) begin",
        "markers": [
            "Architectural retirement mismatch",
            "Unexpected data request (possibly wrong path)",
            "Data request violates independently planned program order",
        ],
    },
]


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run_logged(command: list[str], log: Path, timeout: int) -> tuple[int, str]:
    def no_core() -> None:
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with log.open("w") as stream:
        stream.write("COMMAND " + json.dumps(command) + "\n")
        stream.flush()
        try:
            process = subprocess.run(command, cwd=ROOT, stdout=stream,
                                     stderr=subprocess.STDOUT, timeout=timeout,
                                     check=False, preexec_fn=no_core)
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError(f"Command timed out; this is not a detected mutation: {log}") from exc
    return process.returncode, log.read_text(errors="replace")


def main() -> int:
    default_tool = ROOT / ".tools/python/verilator/bin/verilator"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verilator", default=os.environ.get("VERILATOR") or
                        (str(default_tool) if default_tool.is_file() else "verilator"))
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--output", default="build/cpu02/results/rtl-mutations.json")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    executable = shutil.which(args.verilator)
    if executable is None:
        parser.error(f"Verilator not found: {args.verilator}")
    version = subprocess.run([executable, "--version"], cwd=ROOT, check=True,
                             capture_output=True, text=True).stdout.strip()
    before_hashes = {name: digest(ROOT / name) for name in SOURCES}
    original = (ROOT / "cores/cpu02/rtl/cpu02_core.sv").read_text()
    output = Path(args.output)
    if not output.is_absolute():
        output = ROOT / output
    output.parent.mkdir(parents=True, exist_ok=True)
    report = {
        "schema_version": 1,
        "cpu": "CPU02",
        "status": "running",
        "timestamp_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "verilator": version,
        "seed": args.seed,
        "source_sha256": before_hashes,
        "runner_sha256": {name: digest(ROOT / name) for name in
                          ("tools/check-cpu02-mutations.py", "tools/suite_log.py")},
        "semantics": "SV DUT and unchanged independent SV reference; Python orchestrates isolated builds only",
        "cases": [],
    }
    output.write_text(json.dumps(report, indent=2) + "\n")
    try:
        for mutation in [None, *MUTATIONS]:
            name = mutation["id"] if mutation else "baseline"
            directory = ROOT / "build/cpu02/mutations" / name
            directory.mkdir(parents=True, exist_ok=True)
            core_file = ROOT / "cores/cpu02/rtl/cpu02_core.sv"
            if mutation:
                if original.count(mutation["before"]) != 1:
                    raise RuntimeError(f"Mutation anchor changed for {name}; review the RTL before updating it")
                core_file = directory / "cpu02_core.sv"
                core_file.write_text(original.replace(mutation["before"], mutation["after"], 1))
            source_paths = [str(core_file) if source == "cores/cpu02/rtl/cpu02_core.sv" else str(ROOT / source)
                            for source in SOURCES]
            build_command = [executable, "--binary", "--timing", "--assert", "--trace",
                             "-Wall", "-j", str(args.jobs), "--top-module", "cpu02_tb",
                             "--Mdir", str(directory / "obj"), "-o", "cpu02_tb", *source_paths]
            build_log = directory / "build.log"
            build_code, _ = run_logged(build_command, build_log, timeout=600)
            if build_code != 0:
                raise RuntimeError(f"Build failed for {name}; no mutation credit. See {build_log}")
            run_command = [str(directory / "obj/cpu02_tb"), f"+SEED={args.seed}", "+NO_STALLS"]
            run_log = directory / "run.log"
            run_code, run_text = run_logged(run_command, run_log, timeout=120)
            result = {
                "id": name,
                "build_exit_code": build_code,
                "run_exit_code": run_code,
                "build_log": str(build_log.relative_to(ROOT)),
                "run_log": str(run_log.relative_to(ROOT)),
                "build_command": build_command,
                "run_command": run_command,
                "binary": str((directory / "obj/cpu02_tb").relative_to(ROOT)),
                "binary_sha256": digest(directory / "obj/cpu02_tb"),
                "build_log_sha256": digest(build_log),
                "run_log_sha256": digest(run_log),
                "compiled_core": str(core_file.relative_to(ROOT)),
                "compiled_core_sha256": digest(core_file),
            }
            if mutation is None:
                validate_suite_log("cpu02", "fast", run_text)
                summary = re.search(r"^PASS CPU02 tests=.*$", run_text, re.MULTILINE)
                if run_code != 0 or summary is None:
                    raise RuntimeError(f"Unmodified CPU2 failed; mutations cannot establish checker quality. See {run_log}")
                result.update(status="passed", summary=summary.group(0))
                print(result["summary"], flush=True)
            else:
                fatals = re.findall(r"^\[[0-9]+\] %Fatal: ([^\n]+)$", run_text, re.M)
                errors = re.findall(r"^%Error: ([^\n]+)$", run_text, re.M)
                marker = next((item for item in mutation["markers"]
                               if len(fatals) == 1 and item in fatals[0]), None)
                location = re.match(r"([^:]+):([0-9]+):", fatals[0]) if len(fatals) == 1 else None
                if (run_code != 1 or marker is None or "PASS CPU02 tests=" in run_text or
                        not location or len(errors) != 1 or
                        not errors[0].endswith(f"{location[1]}:{location[2]}: Verilog $stop")):
                    raise RuntimeError(f"Mutation {name} was not rejected by its intended checker. See {run_log}")
                diagnostic = next(line for line in run_text.splitlines() if marker in line)
                result.update(status="detected", requirement=mutation["requirement"],
                              description=mutation["description"], checker_marker=marker,
                              diagnostic=diagnostic, fatal_records=1)
                print(f"PASS CPU02 RTL mutation {name}: {marker}", flush=True)
            report["cases"].append(result)
            output.write_text(json.dumps(report, indent=2) + "\n")
        after_hashes = {name: digest(ROOT / name) for name in SOURCES}
        if after_hashes != before_hashes:
            raise RuntimeError("Production sources changed during the campaign; rerun for one coherent source snapshot")
        report.update(status="passed", production_sources_unchanged=True,
                      mutations_detected=2, mutations_attempted=2)
    except (RuntimeError, ValueError, OSError, subprocess.SubprocessError) as exc:
        report.update(status="failed", failure=str(exc),
                      production_sources_unchanged=all(digest(ROOT / name) == value
                                                       for name, value in before_hashes.items()))
        output.write_text(json.dumps(report, indent=2) + "\n")
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    output.write_text(json.dumps(report, indent=2) + "\n")
    print(f"PASS CPU02 RTL mutations=2/2 baseline=passed production_sources_unchanged=true report={output.relative_to(ROOT) if output.is_relative_to(ROOT) else output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

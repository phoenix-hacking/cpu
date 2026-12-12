#!/usr/bin/env python3
"""Record provenance-checked CPU3/CPU4 regression evidence without claiming closure."""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
from typing import Any

from evidence import EvidenceError, ROOT, _sources, check_build, validate_run
from suite_log import SuiteLogError, validate_suite_log


POSITIVE_TESTS = {
    3: ("smoke", "random", "muldiv", "compressed", "cache", "selfmod", "fault", "reset", "latency"),
    4: ("smoke", "csr", "pmp", "interrupt", "debug", "reset"),
}
CHECKER_NEGATIVES = {
    3: (("mutation", "CPU03_DIFF"), ("stale_refill_mutation", "CPU03_REFILL_OWNER")),
    4: (("mutation", "CPU04_DIFF"), ("denied_store_mutation", "CPU04_DENIED_STORE"),
        ("duplicate_mmio_mutation", "CPU04_MMIO_OWNER")),
}
FAST_CONFIGURATIONS = {
    "seed-1": {"seed": 1, "stalls": 1},
    "seed-42": {"seed": 42, "stalls": 1},
    "no-stalls": {"seed": 1, "stalls": 0},
    "long-delay": {"seed": 20261205, "stalls": 1, "max_delay": 31},
}
ALLOWED_WARNINGS = {"NO_DPI_USED", "NO_VISIT_CHECK"}
SOC_CONFIGURATIONS = ((1, 7), (37, 31), (257, 0))


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def path_name(path: Path) -> str:
    return path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else str(path)


def one_marker(text: str, marker: str, body_pattern: str) -> dict[str, int]:
    # UVM's final ID histogram also contains [MARKER]; only an actual UVM_INFO
    # record constitutes evidence, never that histogram or a loose substring.
    lines = [line for line in text.splitlines()
             if line.startswith("UVM_INFO ") and f"[{marker}] " in line]
    if len(lines) != 1:
        raise SuiteLogError(f"expected one UVM {marker} observation, found {len(lines)}")
    body = lines[0].split(f"[{marker}] ", 1)[1]
    match = re.fullmatch(body_pattern, body)
    if not match:
        raise SuiteLogError(f"malformed UVM {marker} observation")
    return {name: int(value) for name, value in match.groupdict().items()}


def report_count(text: str, severity: str, expected: int) -> None:
    counts = re.findall(rf"^UVM_{severity}\s*:\s*([0-9]+)\s*$", text, re.M)
    if counts != [str(expected)]:
        raise SuiteLogError(f"expected one UVM_{severity} count of {expected}, got {counts}")


def check_warnings(text: str) -> None:
    warnings = re.findall(r"^UVM_WARNING[^\n]*?\[([^\]]+)\]", text, re.M)
    unexpected = set(warnings) - ALLOWED_WARNINGS
    if unexpected:
        raise SuiteLogError("unexpected UVM warnings: " + ", ".join(sorted(unexpected)))
    counts = re.findall(r"^UVM_WARNING\s*:\s*([0-9]+)\s*$", text, re.M)
    if len(counts) != 1 or int(counts[0]) != len(warnings):
        raise SuiteLogError("UVM warning summary disagrees with its emitted warnings")


def validate_uvm_positive(core: str, name: str, text: str) -> dict[str, Any]:
    if re.search(r"%Error:|%Fatal:", text):
        raise SuiteLogError("positive UVM run contains a simulator failure")
    report_count(text, "ERROR", 0)
    report_count(text, "FATAL", 0)
    if re.search(r"^UVM_(?:ERROR|FATAL)[^\n]*\[", text, re.M):
        raise SuiteLogError("positive UVM log emitted an error/fatal record despite its summary")
    check_warnings(text)
    prefix = core.upper()
    values = one_marker(text, f"{prefix}_CHECKED",
        r"completed_cases=(?P<completed_cases>[0-9]+) epochs=(?P<epochs>[0-9]+) "
        r"compared_events=(?P<compared_events>[0-9]+) "
        r"base_operations=(?P<base_operations_hit>[0-9]+)/(?P<base_operations_defined>[0-9]+) "
        r"m_operations=(?P<m_operations_hit>[0-9]+)/(?P<m_operations_defined>[0-9]+) "
        r"compressed_families=(?P<compressed_families_hit>[0-9]+)/(?P<compressed_families_defined>[0-9]+)")
    if (values["completed_cases"] <= 0 or values["epochs"] < values["completed_cases"] or
            values["compared_events"] < values["completed_cases"]):
        raise SuiteLogError("UVM completed-program/epoch/comparison counts are vacuous")
    for category, defined in (("base_operations", 40), ("m_operations", 8), ("compressed_families", 26)):
        if values[f"{category}_defined"] != defined or not 0 <= values[f"{category}_hit"] <= defined:
            raise SuiteLogError(f"invalid UVM {category} counts")
    if values["base_operations_hit"] == 0:
        raise SuiteLogError("UVM program campaign exercised no base instruction")
    if core == "cpu03" and name == "muldiv" and values["m_operations_hit"] != 8:
        raise SuiteLogError("multiply/divide UVM campaign missed an M operation")
    if core == "cpu03" and name == "compressed" and values["compressed_families_hit"] == 0:
        raise SuiteLogError("compressed UVM campaign exercised no compressed instruction")
    if name == "reset" and values["epochs"] <= values["completed_cases"]:
        raise SuiteLogError("reset UVM campaign did not create a canceled epoch")
    result: dict[str, Any] = {"summary": values}
    ownership = one_marker(text, f"{prefix}_OWNERSHIP",
        r"cache_installs=(?P<cache_installs>[0-9]+) writeback_words=(?P<writeback_words>[0-9]+) "
        r"uncached_write_words=(?P<uncached_write_words>[0-9]+)")
    if ownership["cache_installs"] <= 0:
        raise SuiteLogError("UVM campaign installed no cache line")
    result["ownership"] = ownership
    if core == "cpu04":
        privileged = one_marker(text, "CPU04_PRIVILEGED",
            r"state_comparisons=(?P<state_comparisons>[0-9]+) interrupt_events=(?P<interrupt_events>[0-9]+) "
            r"trap_events=(?P<trap_events>[0-9]+)")
        if privileged["state_comparisons"] < values["compared_events"]:
            raise SuiteLogError("CPU4 lacks independent state comparisons for its retirement events")
        if name == "interrupt" and privileged["interrupt_events"] <= 0:
            raise SuiteLogError("CPU4 interrupt campaign took no interrupt")
        if name == "pmp" and privileged["trap_events"] <= 0:
            raise SuiteLogError("CPU4 PMP campaign reported no protection trap")
        result["privileged"] = privileged
    return result


def validate_checker_negative(core: str, signature: str, text: str) -> dict[str, Any]:
    report_count(text, "ERROR", 0)
    report_count(text, "FATAL", 1)
    check_warnings(text)
    if re.search(r"^UVM_ERROR[^\n]*\[", text, re.M):
        raise SuiteLogError("checker negative emitted an unrelated UVM error")
    fatal_records = list(re.finditer(r"^UVM_FATAL[^\n]*?\[([^\]]+)\][^\n]*", text, re.M))
    fatal_ids = [match[1] for match in fatal_records]
    if not fatal_ids or set(fatal_ids) != {signature}:
        raise SuiteLogError(f"checker negative did not fail exclusively at {signature}: {fatal_ids}")
    times = [re.search(r" @ ([0-9]+):", match[0]) for match in fatal_records]
    if any(value is None for value in times) or len({value[1] for value in times if value is not None}) != 1:
        raise SuiteLogError("checker fatal records lack one common simulation timestamp")
    if len(fatal_records) > 1:
        # Verilator --binary defers $finish until the current procedure returns.
        # A byte-lane checker may consequently print more instances of the same
        # fatal after UVM already emitted its one-fatal report and called finish.
        # Accept only that observed same-time continuation, never an additional
        # checker, another simulation time, or multiple pre-finish failures.
        finish = re.search(r"^-[^\n]*: Verilog \$finish\s*$", text, re.M)
        if (finish is None or fatal_records[0].start() >= finish.start() or
                any(match.start() <= finish.end() for match in fatal_records[1:])):
            raise SuiteLogError("repeated checker fatals are not a same-time deferred-$finish continuation")
    if re.search(rf"^UVM_INFO[^\n]*\[{core.upper()}_CHECKED\]", text, re.M):
        raise SuiteLogError("checker negative also reported a completed positive campaign")
    return {"fatal_records": len(fatal_records), "deferred_finish_repeats": len(fatal_records) - 1,
            "normalization_reason": ("Verilator deferred $finish until the current checker procedure returned; "
                                     "later records repeat the exact checker ID at the same simulation time"
                                     if len(fatal_records) > 1 else None)}


def collect_bins(path: Path, sources: set[str], *,
                 excluded: dict[str, Counter[str]] | None = None) -> dict[str, int]:
    bins: dict[str, int] = {}
    seen: set[str] = set()
    for line in path.read_text().splitlines():
        if not line.startswith("C '"):
            continue
        try:
            key, count_text = line[3:].rsplit("' ", 1)
            count = int(count_text)
            fields = dict(part.split("\x02", 1) for part in key.split("\x01") if "\x02" in part)
        except (ValueError, TypeError) as exc:
            raise SuiteLogError(f"malformed coverage record in {path_name(path)}") from exc
        if fields.get("t") != "covergroup":
            continue
        filename = fields.get("f", "")
        source = Path(filename)
        if source.is_absolute() and source.is_relative_to(ROOT):
            filename = source.relative_to(ROOT).as_posix()
        if filename not in sources:
            continue
        if count < 0 or not fields.get("h"):
            raise SuiteLogError("invalid functional coverage bin metadata")
        name = filename + "::" + fields["h"]
        if name in seen:
            raise SuiteLogError(f"duplicate functional bin in one coverage database: {name}")
        seen.add(name)
        kind = fields.get("Bt")
        if kind not in (None, "ignore", "illegal"):
            raise SuiteLogError(f"unknown functional bin type {kind!r}: {name}")
        if kind == "illegal" and count:
            raise SuiteLogError(f"positive coverage database hit an illegal bin: {name}")
        if kind is not None:
            if excluded is not None:
                excluded.setdefault(kind, Counter())[name] += count
            continue
        bins[name] = count
    if not bins:
        raise SuiteLogError(f"no selected environment covergroup bins in {path_name(path)}")
    return bins


def excluded_bin_record(excluded: dict[str, Counter[str]], source: str | None = None) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for kind in ("ignore", "illegal"):
        selected = {name: count for name, count in excluded.get(kind, {}).items()
                    if source is None or name.startswith(source + "::")}
        result[kind] = {"defined_bins": len(selected), "hit_bins": sum(count > 0 for count in selected.values()),
                        "bins": dict(sorted(selected.items()))}
    return result


def checked_provenance(path: Path, binary: Path, result: str, *, coverage: Path | None = None) -> dict[str, Any]:
    record = validate_run(path, binary=binary, coverage=coverage)
    if record["result"] != result:
        raise EvidenceError(f"{path_name(path)} does not record {result}")
    return record


def run_metadata(path: Path, provenance: dict[str, Any]) -> dict[str, Any]:
    return {"log": path_name(path), "log_sha256": digest(path),
            "run_provenance_sha256": digest(Path(str(path) + ".run.json")),
            "run_provenance": provenance}


def check_command(record: dict[str, Any], required: tuple[str, ...]) -> None:
    command = record["command"]
    for argument in required:
        if command.count(argument) != 1:
            raise EvidenceError(f"run command lacks exactly one required argument {argument}")


def make_record(cpu: int) -> dict[str, Any]:
    core = f"cpu{cpu:02d}"
    build = ROOT / "build" / core
    logdir = build / "results"
    tiers = ("fast", "unit", "uvm") + (("soc",) if cpu == 4 else ())
    binaries = {tier: build / tier / f"{core}_{'uvm' if tier == 'uvm' else 'tb' if tier == 'fast' else tier + '_tb'}"
                for tier in tiers}
    build_manifests = {tier: check_build(binary) for tier, binary in binaries.items()}
    runs: list[dict[str, Any]] = []
    verilator_versions: set[str] = set()
    uvm_versions: set[str] = set()

    def versions(text: str) -> None:
        verilator_versions.update(re.findall(r"Verilator ([0-9]+\.[0-9]+)", text))
        uvm_versions.update(re.findall(r"Accellera:1800\.2:UVM:([0-9.]+)", text))

    for label, configuration in FAST_CONFIGURATIONS.items():
        path = logdir / f"fast-{label}.log"
        text = path.read_text()
        observation = validate_suite_log(core, "fast", text)
        if any(observation["summary"].get(key) != value for key, value in configuration.items()):
            raise SuiteLogError(f"standalone log has the wrong {label} configuration")
        provenance = checked_provenance(path, binaries["fast"], "pass")
        check_command(provenance, (f"+SEED={configuration['seed']}",))
        if label == "no-stalls":
            check_command(provenance, ("+NO_STALLS",))
        elif "+NO_STALLS" in provenance["command"]:
            raise EvidenceError("random-stall configuration was run with +NO_STALLS")
        if label == "long-delay":
            check_command(provenance, ("+MAX_DELAY=31",))
        versions(text)
        runs.append({"tier": "standalone", "configuration": label, "result": "pass",
                     **observation, **run_metadata(path, provenance)})

    workload_runs = [("unit", "unit.log", None)]
    if cpu == 4:
        workload_runs.extend(("soc", f"soc-seed-{seed}-delay-{delay}.log", (seed, delay))
                             for seed, delay in SOC_CONFIGURATIONS)
    for tier, filename, configuration in workload_runs:
        path = logdir / filename
        text = path.read_text()
        observation = validate_suite_log(core, tier, text)
        provenance = checked_provenance(path, binaries[tier], "pass")
        if tier == "soc" and any(argument.startswith("+FIRMWARE=") for argument in provenance["command"]):
            raise EvidenceError("SoC firmware override is not part of the declared build inputs")
        if configuration is not None:
            seed, delay = configuration
            if observation["summary"]["seed"] != seed:
                raise SuiteLogError(f"SoC log {filename} reported the wrong seed")
            check_command(provenance, (f"+SEED={seed}", f"+MAX_DELAY={delay}"))
            observation["configuration"] = {"seed": seed, "max_delay": delay}
        versions(text)
        runs.append({"tier": tier, "result": "pass", **observation, **run_metadata(path, provenance)})

    coverage_sources = {f"cores/cpu{cpu:02d}/verification/uvm/cpu03_uvm_pkg.sv"}
    if cpu == 4:
        coverage_sources.add("cores/cpu04/verification/uvm/cpu04_uvm_pkg.sv")
    functional_bins: Counter[str] = Counter()
    excluded_bins: dict[str, Counter[str]] = {}
    selected_databases: set[Path] = set()
    for name in POSITIVE_TESTS[cpu]:
        for seed in (1, 42):
            test = f"{core}_{name}_test"
            path = logdir / f"{test}-seed-{seed}.log"
            coverage = build / "coverage" / f"{test}-seed-{seed}.dat"
            text = path.read_text()
            observation = validate_uvm_positive(core, name, text)
            provenance = checked_provenance(path, binaries["uvm"], "pass", coverage=coverage)
            check_command(provenance, (f"+UVM_TESTNAME={test}", f"+verilator+seed+{seed}",
                                      f"+verilator+coverage+file+{path_name(coverage)}"))
            functional_bins.update(collect_bins(coverage, coverage_sources, excluded=excluded_bins))
            selected_databases.add(coverage)
            versions(text)
            runs.append({"tier": "uvm", "test": test, "seed": seed, "result": "pass",
                         **observation, "coverage": path_name(coverage), "coverage_sha256": digest(coverage),
                         **run_metadata(path, provenance)})

    for name, signature in CHECKER_NEGATIVES[cpu]:
        test = f"{core}_{name}_test"
        path = logdir / f"{test}-seed-1.log"
        text = path.read_text()
        negative_observation = validate_checker_negative(core, signature, text)
        provenance = checked_provenance(path, binaries["uvm"], "expected_failure")
        check_command(provenance, (f"+UVM_TESTNAME={test}", "+verilator+seed+1"))
        if provenance.get("coverage") is not None:
            raise EvidenceError("checker negative contributed coverage")
        runs.append({"tier": "checker_mutation", "test": test, "seed": 1,
                     "result": "expected_failure_observed", "required_signature": signature,
                     **negative_observation,
                     **run_metadata(path, provenance)})
    present_databases = set((build / "coverage").rglob("*.dat"))
    if any("mutation" in path.name.lower() for path in present_databases):
        raise EvidenceError("checker-negative coverage must be excluded")
    if present_databases != selected_databases:
        raise EvidenceError("coverage directory does not exactly match the required positive campaign")
    excluded_names = [set(excluded_bins.get(kind, {})) for kind in ("ignore", "illegal")]
    if (set(functional_bins) & (excluded_names[0] | excluded_names[1]) or
            excluded_names[0] & excluded_names[1]):
        raise SuiteLogError("coverage bin classification differs across positive databases")
    per_source: dict[str, Any] = {}
    for source in sorted(coverage_sources):
        selected = {name: count for name, count in functional_bins.items() if name.startswith(source + "::")}
        if not selected:
            raise SuiteLogError(f"functional coverage omitted required environment {source}")
        per_source[source] = {"defined_bins": len(selected), "hit_bins": sum(count > 0 for count in selected.values()),
                              "unhit_bins": sorted(name for name, count in selected.items() if count == 0),
                              "excluded_bins": excluded_bin_record(excluded_bins, source)}
    selected_sources = sorted({path for tier in tiers for path in _sources(cpu, tier)})
    source_hashes = {path_name(path): digest(path) for path in selected_sources}
    for tier, manifest in build_manifests.items():
        if manifest["inputs"]["cpu"] != cpu or manifest["inputs"]["tier"] != tier:
            raise EvidenceError("build manifest CPU/tier mismatch")
        if any(source_hashes.get(name) != value for name, value in manifest["inputs"]["source_hashes"].items()):
            raise EvidenceError("build manifest source hashes differ from the recorded source union")
    try:
        revision = subprocess.check_output(["git", "rev-parse", "--verify", "HEAD"], cwd=ROOT,
                                           stderr=subprocess.DEVNULL, text=True).strip()
        dirty = bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT, text=True).strip())
    except subprocess.CalledProcessError:
        revision, dirty = None, None
    solver = shlex.split(os.environ.get("VERILATOR_SOLVER", str(ROOT / ".tools/python/bin/z3")))[0]
    try:
        solver_version = subprocess.check_output([solver, "--version"], text=True, timeout=10).strip()
    except (OSError, subprocess.SubprocessError):
        solver_version = None
    recorder_files = ("Makefile", "tools/evidence.py", "tools/suite_log.py", "tools/run-fast.sh",
                      "tools/run-fast-regress.sh", "tools/run-unit.sh", "tools/run-uvm.sh",
                      "tools/report-results.py", "tools/report-cached-results.py", ".github/workflows/verify.yml")
    return {
        "schema_version": 3, "cpu": core, "git_revision_at_execution_record": revision,
        "working_tree_has_uncommitted_changes": dirty, "source_sha256": source_hashes,
        "recording_files_sha256": {name: digest(ROOT / name) for name in recorder_files},
        "build_manifests": build_manifests,
        "toolchain": {"verilator_observed": sorted(verilator_versions), "uvm_observed": sorted(uvm_versions),
                      "solver_observed": solver_version,
                      "expected_baseline": {"verilator": "5.054", "uvm": "2020.3.2", "z3": "4.15.4"}},
        "functional_coverage": {
            "scope": "Normal defined covergroup bins from the listed environment sources; not a processor correctness percentage",
            "bin_policy": "Verilator Bt=ignore and Bt=illegal bins are excluded from goals and recorded separately; any hit illegal bin rejects the report",
            "sources": sorted(coverage_sources), "per_source": per_source,
            "successful_databases": len(selected_databases), "defined_bins": len(functional_bins),
            "hit_bins": sum(count > 0 for count in functional_bins.values()),
            "unhit_bins": sorted(name for name, count in functional_bins.items() if count == 0),
            "excluded_bins": excluded_bin_record(excluded_bins),
        },
        "runs": runs, "verification_closure": "not_claimed",
        "limitations": [
            f"See cores/{core}/validation.md and cores/{core}/verification/contract.md for the implemented contract and remaining gates.",
            "Scenario hits and defined covergroup bins are execution evidence; they do not establish exhaustive verification or architectural certification.",
            "Checker negatives test the named checking path. They are not measured RTL mutation coverage or a formal proof.",
            "Functional, code and assertion coverage have different denominators; no combined processor coverage percentage is claimed.",
            "This record does not establish synthesis timing, power, area, physical-design closure or third-party RISC-V compliance.",
            "CPU5 through CPU28 remain curriculum-defined stages without implementation evidence in this report.",
        ],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", nargs="?", type=Path)
    parser.add_argument("--cpu", type=int, choices=(3, 4), required=True)
    args = parser.parse_args()
    destination = args.destination or ROOT / "build" / f"cpu{args.cpu:02d}" / "results/summary.json"
    if not destination.is_absolute():
        destination = ROOT / destination
    try:
        record = make_record(args.cpu)
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(json.dumps(record, indent=2) + "\n")
    except (EvidenceError, SuiteLogError, OSError, ValueError) as exc:
        print(f"FAIL: cached-core report: {exc}", file=sys.stderr)
        return 1
    print(f"Recorded {len(record['runs'])} checked regression results in {path_name(destination)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

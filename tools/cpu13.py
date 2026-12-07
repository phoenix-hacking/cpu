#!/usr/bin/env python3
"""Build and validate the CPU13 SV/UVM campaigns declared in sources.json.

This file orchestrates tools, checks evidence and summarizes coverage. It is
not a processor, memory-consistency or floating-point reference model.
"""
from __future__ import annotations

import argparse
from collections import Counter
from datetime import datetime, timezone
import hashlib
import gzip
import tempfile
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys

from cpu13_evidence import (EvidenceError, ROOT, _sources, _stored_path, _tool_info, begin_build, check_build,
                      check_coverage, finish_build, record_run, validate_run)

THIS = Path(__file__).resolve()
ALLOWED_WARNINGS = {"NO_DPI_USED", "NO_VISIT_CHECK"}
STAGED_PROFILE = "cpu13-staged-split500-groups16-o0-gc10-32768-v1"


def generation_options(cpu: int) -> list[str]:
    # Release Verilator's elaborated model before starting the C++ compiler.
    # These host options do not remove assertions, timing or coverage.
    return (["--cc", "--exe", "--main", "--output-split-cfuncs", "500"]
            if cpu == 13 else ["--binary"])


def staged_link_command(directory: Path, top: str, jobs: int) -> list[str]:
    if jobs < 1 or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", top):
        raise EvidenceError("invalid staged build top or job count")
    return ["make", "-C", str(directory), "-f", f"V{top}.mk", "-j", str(jobs),
            "OPT_FAST=-O0", "OPT_SLOW=-O0",
            "CXXFLAGS=--param=ggc-min-expand=10 --param=ggc-min-heapsize=32768"]


def relative(path: Path) -> str:
    return path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else str(path)


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_manifest(cpu: int) -> dict:
    path = ROOT / f"cores/cpu{cpu:02d}/verification/sources.json"
    contents = path.read_bytes()
    data = json.loads(contents)
    data["_manifest_sha256"] = hashlib.sha256(contents).hexdigest()
    if data.get("cpu") != cpu or data.get("schema_version") != 1:
        raise EvidenceError("unsupported or mismatched advanced CPU manifest")
    names = [run["name"] for run in data["runs"]]
    if len(set(names)) != len(names) or any(not re.fullmatch(r"[A-Za-z0-9_-]+", n) for n in names):
        raise EvidenceError("run names must be unique safe filenames")
    return data


def check_manifest(data: dict) -> Path:
    path = ROOT / f"cores/cpu{data['cpu']:02d}/verification/sources.json"
    if digest(path) != data["_manifest_sha256"]:
        raise EvidenceError("CPU manifest changed during the command; restart with one consistent manifest")
    return path


def binary_path(cpu: int, tier: str, config: dict) -> Path:
    return ROOT / f"build/cpu{cpu:02d}" / tier / config["binary"]


def execute(command: list[str], log: Path, timeout: int = 1800) -> int:
    log.parent.mkdir(parents=True, exist_ok=True)
    # A deliberately detected simulator fatal must not leave a multi-GB core.
    def no_core() -> None:
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with log.open("w") as stream:
        result = subprocess.run(command, cwd=ROOT, text=True, stdout=stream,
                                stderr=subprocess.STDOUT, timeout=timeout, preexec_fn=no_core)
    return result.returncode


def tail(path: Path, count: int = 70) -> str:
    return "\n".join(path.read_text(errors="replace").splitlines()[-count:])


def lint(data: dict, verilator: str) -> None:
    log = ROOT / f"build/cpu{data['cpu']:02d}/lint.log"
    command = [verilator, "--lint-only", "--assert", "-Wall", "--top-module", data["lint_top"], *data["rtl"]]
    if execute(command, log):
        raise EvidenceError("strict RTL lint failed:\n" + tail(log))
    print(f"PASS CPU{data['cpu']} strict RTL lint", flush=True)


def build(data: dict, tier: str, args: argparse.Namespace) -> Path:
    manifest_path = check_manifest(data)
    config = data["tiers"][tier]
    binary = binary_path(data["cpu"], tier, config)
    try:
        cached = check_build(binary)
        requested_uvm = _stored_path(Path(args.uvm_home)) if tier == "uvm" else None
        if (cached["inputs"]["tool"] == _tool_info(args.verilator) and
                cached["inputs"]["uvm_home"] == requested_uvm):
            return binary
    except EvidenceError:
        pass
    mdir = binary.parent
    temporary_root = os.environ.get("CPU_BUILD_TMPDIR")
    temporary = None
    if temporary_root and not mdir.is_symlink():
        temporary = Path(temporary_root).resolve() / f"cpu-curriculum-{os.getpid()}-{data['cpu']}-{tier}"
        temporary.mkdir(parents=True, exist_ok=False)
        # Only this build's disposable directory is replaced. Validated logs,
        # other CPU builds and user directories are never removed here.
        if mdir.exists():
            shutil.rmtree(mdir)
        mdir.parent.mkdir(parents=True, exist_ok=True)
        mdir.symlink_to(temporary, target_is_directory=True)
    mdir.mkdir(parents=True, exist_ok=True)
    uvm_home = Path(args.uvm_home).absolute() if tier == "uvm" else None
    begin_build(data["cpu"], tier, binary, args.verilator, uvm_home)
    captured = json.loads(Path(str(binary) + ".inputs.json").read_text())
    if captured["inputs"]["source_hashes"].get(relative(manifest_path)) != data["_manifest_sha256"]:
        raise EvidenceError("build input snapshot does not match the manifest used for the compiler command")
    command = [args.verilator, *generation_options(data["cpu"]), "--timing", "--assert", "-j", str(args.jobs)]
    if tier == "uvm":
        command += ["--coverage", "--trace", "--output-groups", "64", "--output-groups-size", "33554432",
                    "-MAKEFLAGS", "OPT_FAST=-O0 OPT_SLOW=-O0", "-Wno-fatal", "-Wno-lint", "-Wno-style",
                    "-Wno-TIMESCALEMOD", "+define+UVM_NO_DPI", f"+incdir+{uvm_home}/src", f"{uvm_home}/src/uvm_pkg.sv"]
    else:
        # DUT lint is strict and separate. These two suppressions apply only to
        # deliberately unused fields in the larger verification packages.
        command += ["--output-groups", "16", "--output-groups-size", "8388608", "-Wall", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM", "-Wno-PINCONNECTEMPTY"]
    parameters = config.get("parameters", {})
    if any(not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key) or not isinstance(value, int)
           for key, value in parameters.items()):
        raise EvidenceError("top-level parameters must be named integer constants")
    command += [f"-G{key}={value}" for key, value in parameters.items()]
    command += [*config["sources"], "--top-module", config["top"], "--Mdir", relative(mdir), "-o", binary.name]
    log = mdir.parent / f"{tier}-build.log"
    print(f"BUILD CPU{data['cpu']} {tier}", flush=True)
    status = execute(command, log, 3600)
    if status:
        raise EvidenceError(f"CPU{data['cpu']} {tier} build failed ({status}):\n" + tail(log))
    if data["cpu"] == 13:
        makefile = mdir / f"V{config['top']}.mk"
        if not makefile.is_file():
            raise EvidenceError("native generation did not produce its declared makefile")
        link = staged_link_command(mdir, config["top"], args.jobs)
        link_log = mdir.parent / f"{tier}-link.log"
        status = execute(link, link_log, 7200)
        with log.open("a") as stream:
            stream.write("\nHOST_PROFILE " + STAGED_PROFILE + "\n")
            stream.write("GENERATION_COMMAND " + json.dumps(command) + "\n")
            stream.write("LINK_COMMAND " + json.dumps(link) + "\n")
            stream.write(link_log.read_text())
        if status:
            raise EvidenceError(f"CPU{data['cpu']} {tier} staged link failed ({status}):\n" + tail(log))
    finish_build(binary)
    # Generated C++/objects/PCH are reproducible and much larger than the SV.
    # Keeping just the executable and stamps makes a multi-CPU campaign fit
    # modest development workspaces. KEEP_GENERATED=1 retains debugging files.
    if os.environ.get("KEEP_GENERATED") != "1":
        keep = {binary.name, binary.name + ".inputs.json", binary.name + ".build.json"}
        for item in mdir.iterdir():
            if item.name not in keep:
                if item.is_dir():
                    shutil.rmtree(item)
                else:
                    item.unlink()
        if temporary is not None:
            saved = [(item.name, item.read_bytes()) for item in temporary.iterdir()]
            mode = binary.stat().st_mode
            mdir.unlink()
            mdir.mkdir()
            for name, contents in saved:
                (mdir / name).write_bytes(contents)
            binary.chmod(mode)
            temporary.rmdir() if not saved else shutil.rmtree(temporary)
    check_build(binary)
    return binary


def severity(text: str, kind: str, expected: int) -> None:
    counts = re.findall(rf"^UVM_{kind}\s*:\s*([0-9]+)\s*$", text, re.M)
    if counts != [str(expected)]:
        raise EvidenceError(f"expected one UVM_{kind} summary of {expected}, got {counts}")


def warnings(text: str) -> None:
    emitted = re.findall(r"^UVM_WARNING[^\n]*?\[([^\]]+)\]", text, re.M)
    if set(emitted) - ALLOWED_WARNINGS:
        raise EvidenceError(f"unexpected UVM warnings: {emitted}")
    severity(text, "WARNING", len(emitted))


def fields(text: str, marker: str, uvm: bool = False) -> dict[str, int]:
    if uvm:
        lines = [line.split(f"[{marker}] ", 1)[1] for line in text.splitlines()
                 if line.startswith("UVM_INFO ") and f"[{marker}] " in line]
    else:
        lines = [line[len(marker) + 1:] for line in text.splitlines() if line.startswith(marker + " ")]
    if len(lines) != 1 or not re.fullmatch(r"[A-Za-z0-9_]+=[0-9a-fA-Fx]+(?: [A-Za-z0-9_]+=[0-9a-fA-Fx]+)*", lines[0]):
        raise EvidenceError(f"expected exactly one well-formed {marker} observation")
    pairs = [part.split("=", 1) for part in lines[0].split()]
    if len({key for key, _ in pairs}) != len(pairs):
        raise EvidenceError(f"duplicate fields in {marker}")
    return {key: int(value, 16 if re.search(r"[a-fA-Fx]", value) else 10) for key, value in pairs}


def validate_log(data: dict, run: dict, text: str, status: int | None = None) -> dict:
    tier = data["tiers"][run["tier"]]
    uvm = run["tier"] == "uvm"
    negative = run.get("fatal_id")
    standalone_fatal = run.get("standalone_fatal")
    if standalone_fatal:
        if uvm or negative or status not in (None, 1):
            raise EvidenceError("standalone checker negative requires its normal simulator exit 1")
        fatals = re.findall(r"^\[[0-9]+\] %Fatal: ([^\n]+)$", text, re.M)
        errors = re.findall(r"^%Error: ([^\n]+)$", text, re.M)
        if (len(fatals) != 1 or not re.search(rf": {re.escape(standalone_fatal)}(?: |$)", fatals[0])
                or len(errors) != 1 or not errors[0].endswith(": Verilog $stop")):
            raise EvidenceError("standalone negative did not fail exclusively at its intended checker")
        location = re.match(r"([^:]+):([0-9]+):", fatals[0])
        if (not location or not errors[0].endswith(f"{location[1]}:{location[2]}: Verilog $stop")
                or tier["marker"] in text or "UVM_FATAL" in text):
            raise EvidenceError("standalone negative has inconsistent fatal location or a positive marker")
        return {"expected_fatal": standalone_fatal, "fatal_records": 1}
    if uvm:
        warnings(text)
        severity(text, "ERROR", 0)
        severity(text, "FATAL", 1 if negative else 0)
        if re.search(r"^UVM_ERROR[^\n]*\[", text, re.M):
            raise EvidenceError("emitted UVM_ERROR despite summary")
    # An intended checker rejection cannot excuse an unrelated assertion or
    # simulator failure before/after it. Apply this to negative runs as well.
    if re.search(r"%Error:|%Fatal:", text):
        raise EvidenceError("run contains an independent simulator failure")
    if negative:
        records = list(re.finditer(r"^UVM_FATAL[^\n]*?\[([^\]]+)\][^\n]*", text, re.M))
        if not records or {m[1] for m in records} != {negative}:
            raise EvidenceError(f"checker negative did not fail exclusively at {negative}")
        times = [re.search(r" @ ([0-9]+):", m[0]) for m in records]
        if any(t is None for t in times) or len({t[1] for t in times if t}) != 1:
            raise EvidenceError("checker negative has multiple or missing fatal timestamps")
        if len(records) > 1:
            finish = re.search(r"^-[^\n]*: Verilog \$finish\s*$", text, re.M)
            if (finish is None or records[0].start() >= finish.start() or
                    any(m.start() <= finish.end() for m in records[1:])):
                raise EvidenceError("repeated fatal is not same-time deferred-$finish continuation")
        if re.search(rf"^UVM_INFO[^\n]*\[CPU{data['cpu']:02d}_CHECKED\]", text, re.M):
            raise EvidenceError("negative run also claimed a completed positive campaign")
        # This pinned UVM implementation's fatal action calls $finish. An
        # OS-level abort/signal is not evidence of that intended UVM action.
        if status not in (None, 0):
            raise EvidenceError(f"negative run terminated unexpectedly: {status}")
        return {"expected_fatal": negative, "fatal_records": len(records)}
    if status not in (None, 0) or re.search(r"%Error:|%Fatal:|^UVM_FATAL[^\n]*\[", text, re.M):
        raise EvidenceError(f"positive run contains a simulator/UVM failure (exit {status})")
    result = fields(text, tier["marker"], uvm)
    for key, value in {**tier.get("minimum", {}), **run.get("minimum", {})}.items():
        if result.get(key, -1) < value:
            raise EvidenceError(f"vacuous or incomplete {run['name']}: {key} must be >= {value}")
    for key, value in {**tier.get("exact", {}), **run.get("exact", {})}.items():
        if result.get(key) != value:
            raise EvidenceError(f"incorrect {run['name']} observation: {key} must equal {value}")
    if not result:
        raise EvidenceError("empty run summary")
    return result


def run_command(data: dict, run: dict, binary: Path) -> tuple[list[str], Path | None]:
    command = [relative(binary), *run.get("args", [])]
    coverage = None
    if run["tier"] == "uvm":
        command += [f"+UVM_TESTNAME={run['test']}", "+UVM_NO_RELNOTES", f"+verilator+seed+{run['seed']}"]
        if not run.get("fatal_id"):
            coverage = ROOT / f"build/cpu{data['cpu']:02d}/coverage/{run['name']}.dat.gz"
            command.append(f"+verilator+coverage+file+{relative(coverage.with_suffix(""))}")
    return command, coverage


def run_one(data: dict, run: dict, binary: Path) -> None:
    check_build(binary)
    log = ROOT / f"build/cpu{data['cpu']:02d}/results/{run['name']}.log"
    Path(str(log) + ".run.json").unlink(missing_ok=True)
    command, coverage = run_command(data, run, binary)
    if coverage:
        coverage.parent.mkdir(parents=True, exist_ok=True)
        coverage.unlink(missing_ok=True)
        coverage.with_suffix("").unlink(missing_ok=True)
    status = execute(command, log, run.get("timeout_seconds", 600))
    try:
        values = validate_log(data, run, log.read_text(), status)
        if coverage:
            raw_coverage = coverage.with_suffix("")
            if not raw_coverage.is_file() or raw_coverage.stat().st_size == 0:
                raise EvidenceError("simulator did not write its positive coverage database")
            with raw_coverage.open("rb") as src, coverage.open("wb") as target:
                with gzip.GzipFile(filename="", mode="wb", fileobj=target, mtime=0) as dst:
                    shutil.copyfileobj(src, dst)
            # Lossless transport: prove the complete raw file survived compression.
            with gzip.open(coverage, "rb") as src:
                recovered = hashlib.file_digest(src, "sha256").hexdigest()
            if recovered != digest(raw_coverage):
                raise EvidenceError("lossless coverage compression verification failed")
            raw_coverage.unlink()
        record_run(binary, log, coverage, [THIS], "expected_failure" if run.get("fatal_id") or run.get("standalone_fatal") else "pass", command)
    except EvidenceError:
        if coverage:
            coverage.unlink(missing_ok=True)
        print(tail(log), file=sys.stderr)
        raise
    print(f"PASS CPU{data['cpu']} {run['name']}: " + " ".join(f"{k}={v}" for k, v in values.items()), flush=True)


def selected_runs(data: dict, action: str, args: argparse.Namespace) -> list[dict]:
    runs = data["runs"]
    if action == "regress":
        return runs
    if action == "uvm":
        candidates = [run for run in runs if run.get("test") == args.test]
        if not candidates:
            raise EvidenceError(f"test is not declared by this CPU: {args.test}")
        run = dict(candidates[0], seed=args.seed, name=f"{args.test}-seed-{args.seed}")
        return [run]
    if action in ("test", "soc-test"):
        tier = "fast" if action == "test" else "soc"
        if tier not in data["tiers"]:
            raise EvidenceError(f"CPU{data['cpu']} has no {tier} tier")
        return [{"tier": tier, "name": f"{tier}-seed-{args.seed}-delay-{args.max_delay}",
                 "args": [f"+SEED={args.seed}", f"+MAX_DELAY={args.max_delay}"]}]
    tiers = {"fast-regress": {"fast"}, "uvm-regress": {"uvm"}, "soc-regress": {"soc"},
             "unit-test": {"arch", "fp", "l2", "unit", "execution", "unit-small",
                           "lsq", "cache", "frontend", "predictor", "wide"}, "fp-test": {"fp"},
             "inherited-test": {"inherited"}, "smp-test": {"smp"}, "execution-test": {"execution"},
             "arch-test": {"arch"}, "l2-test": {"l2"}}.get(action)
    if tiers is None:
        raise EvidenceError(f"unknown campaign {action}")
    chosen = [run for run in runs if run["tier"] in tiers]
    if not chosen:
        raise EvidenceError(f"CPU{data['cpu']} has no {action} campaign")
    return chosen


def functional_bins(path: Path, sources: set[str]) -> dict[str, dict[str, int]]:
    output: dict[str, dict[str, int]] = {"ordinary": {}, "ignore": {}, "illegal": {}}
    for line in (gzip.open(path, "rt").read() if path.suffix == ".gz" else path.read_text()).splitlines():
        if not line.startswith("C '"):
            continue
        key, number = line[3:].rsplit("' ", 1)
        count = int(number)
        details = dict(part.split("\x02", 1) for part in key.split("\x01") if "\x02" in part)
        source = Path(details.get("f", ""))
        filename = relative(source) if source.is_absolute() else source.as_posix()
        if details.get("t") != "covergroup" or filename not in sources:
            continue
        kind = details.get("Bt", "ordinary")
        if kind not in output or count < 0 or not details.get("h"):
            raise EvidenceError("invalid covergroup metadata")
        name = filename + "::" + details["h"]
        if name in output[kind]:
            raise EvidenceError("duplicate covergroup bin in one database")
        if kind == "illegal" and count:
            raise EvidenceError(f"positive run hit illegal covergroup bin {name}")
        output[kind][name] = count
    if not output["ordinary"]:
        raise EvidenceError(f"no environment functional bins in {path}")
    return output


def coverage(data: dict, args: argparse.Namespace) -> None:
    directory = ROOT / f"build/cpu{data['cpu']:02d}"
    binary = binary_path(data["cpu"], "uvm", data["tiers"]["uvm"])
    records = check_coverage(binary, directory / "coverage")
    executable = args.verilator_coverage or str(Path(args.verilator).with_name("verilator_coverage"))
    merged = directory / "coverage-merged.dat"
    files = sorted((directory / "coverage").glob("*.dat.gz"))
    log = directory / "coverage-build.log"
    # Decompress one database at a time, and let Verilator merge every counter.
    # No coverage type, source or zero bin is dropped to save workspace space.
    merged.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(prefix="cpu13-coverage-", dir=directory) as temporary:
        unpacked = Path(temporary) / "positive.dat"
        following = Path(temporary) / "merged.dat"
        for path in files:
            with gzip.open(path, "rb") as src, unpacked.open("wb") as dst:
                shutil.copyfileobj(src, dst)
            inputs = [relative(merged)] if merged.exists() else []
            command = [executable, "--write", relative(following), *inputs, relative(unpacked)]
            if execute(command, log):
                raise EvidenceError("coverage merge failed:\n" + tail(log))
            os.replace(following, merged)
    if execute([executable, "--annotate", relative(directory / "coverage-annotated"), relative(merged)], log):
        raise EvidenceError("coverage annotation failed:\n" + tail(log))
    print(f"PASS CPU{data['cpu']} merged {len(records)} provenance-checked positive databases", flush=True)


def report(data: dict) -> None:
    cpu = data["cpu"]
    directory = ROOT / f"build/cpu{cpu:02d}"
    builds = {tier: check_build(binary_path(cpu, tier, config)) for tier, config in data["tiers"].items()}
    rows = []
    totals = {kind: Counter() for kind in ("ordinary", "ignore", "illegal")}
    bin_names = None
    coverage_sources = set(data["coverage_sources"])
    for run in data["runs"]:
        log = directory / "results" / (run["name"] + ".log")
        binary = binary_path(cpu, run["tier"], data["tiers"][run["tier"]])
        command, coverage_path = run_command(data, run, binary)
        provenance = validate_run(log, coverage=coverage_path, binary=binary)
        expected_result = "expected_failure" if run.get("fatal_id") or run.get("standalone_fatal") else "pass"
        if provenance["result"] != expected_result or provenance["command"] != command:
            raise EvidenceError(f"wrong result or exact command for {run['name']}")
        values = validate_log(data, run, log.read_text())
        rows.append({"name": run["name"], "tier": run["tier"], "result": expected_result,
                     "observations": values, "command": command, "log": relative(log),
                     "log_sha256": digest(log), "provenance_sha256": digest(Path(str(log) + ".run.json")),
                     "coverage": None if coverage_path is None else relative(coverage_path),
                     "coverage_sha256": provenance["coverage_sha256"], "build_fingerprint": provenance["build_fingerprint"]})
        if coverage_path:
            bins = functional_bins(coverage_path, coverage_sources)
            current_names = {kind: set(values) for kind, values in bins.items()}
            if bin_names is not None and current_names != bin_names:
                raise EvidenceError("positive coverage runs disagree on their defined bins")
            bin_names = current_names
            for kind in totals:
                totals[kind].update(bins[kind])
    functional = {kind: {"defined": len(values), "hit": sum(count > 0 for count in values.values()),
                         "unhit": sorted(name for name, count in values.items() if count == 0),
                         "counts": dict(sorted(values.items()))} for kind, values in totals.items()}
    source_hashes = {relative(path): digest(path) for tier in data["tiers"] for path in _sources(cpu, tier)}
    record = {"schema_version": 1, "cpu": cpu, "status": "recorded_passing_campaign",
              "verification_closure": "not_claimed", "recorded_at": datetime.now(timezone.utc).isoformat(),
              "source_base_revision": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
              "source_hashes": source_hashes, "builds": {tier: {key: value for key, value in manifest.items() if key != "inputs"}
                                                         for tier, manifest in builds.items()},
              "tool_versions": sorted({manifest["inputs"]["tool"]["version"] for manifest in builds.values()}),
              "runs": rows, "functional_coverage": functional, "limitations": data["limitations"]}
    output = directory / "results/summary.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
    ordinary = functional["ordinary"]
    lines = [f"# CPU{cpu} executed verification", "",
             "This record is generated from source-bound executable, log and coverage manifests. "
             "A changed input, missing campaign, unexpected fatal or empty checker invalidates it. "
             "The source hashes identify the measured files; the base revision is not a claim that an uncommitted snapshot was already published.", "",
             f"**Result:** {len(rows)} declared runs accepted; UVM ordinary covergroup bins **{ordinary['hit']}/{ordinary['defined']}**. "
             "These are explicit environment goals, not a percentage of processor correctness. Formal, ISA-certification and physical implementation closure are not claimed.", "",
             "## Executed campaigns", "", "| Run | Result | Observed checks and work |", "|---|---|---|"]
    for row in rows:
        values = ", ".join(f"{key}={value}" for key, value in row["observations"].items())
        lines.append(f"| `{row['name']}` | {row['result'].replace('_', ' ')} | {values} |")
    lines += ["", "## Functional coverage", "",
              f"Ordinary bins: {ordinary['hit']}/{ordinary['defined']}. Ignored bins: {functional['ignore']['defined']}; "
              f"illegal bins: {functional['illegal']['defined']} (zero hits required). Only positive UVM runs contribute.", ""]
    if ordinary["unhit"]:
        lines += ["Unhit ordinary goals remain open:", ""]
        lines += [f"- `{name}`" for name in ordinary["unhit"]]
    else:
        lines += ["All currently defined ordinary bins were hit. Unspecified crosses and the broader graduation obligations remain open."]
    lines += ["", "## Scope and remaining obligations", ""] + [f"- {item}" for item in data["limitations"]]
    lines += ["", "## Reproduce", "", "```sh", f"make regress CPU={cpu}", f"make coverage CPU={cpu}",
              f"make report CPU={cpu}", "```", "", "See [implementation contract](verification/contract.md), "
              "[executable mapping](verification/tests.md), [machine-readable evidence](verification/evidence/summary.json) "
              "and the [stage graduation plan](verification.md).", ""]
    (directory / "results/validation.md").write_text("\n".join(lines))
    print(f"PASS CPU{cpu} report: {len(rows)} runs, ordinary functional bins {ordinary['hit']}/{ordinary['defined']}", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("lint", "build", "test", "fast-regress", "unit-test", "arch-test", "fp-test", "l2-test",
                                          "soc-test", "soc-regress", "inherited-test", "smp-test", "execution-test", "uvm", "uvm-regress", "regress", "coverage", "report"))
    parser.add_argument("--cpu", type=int, required=True, choices=(13,))
    parser.add_argument("--tier")
    parser.add_argument("--run", action="append", help="execute an exact declared run name")
    parser.add_argument("--verilator", default=str(ROOT / ".tools/python/verilator/bin/verilator"))
    parser.add_argument("--verilator-coverage")
    parser.add_argument("--uvm-home", default=str(ROOT / ".tools/uvm"))
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--max-delay", type=int, default=7)
    parser.add_argument("--test")
    args = parser.parse_args()
    os.chdir(ROOT)
    os.environ.setdefault("VERILATOR_SOLVER", str(ROOT / ".tools/python/bin/z3") + " --in")
    try:
        data = read_manifest(args.cpu)
        if args.action == "lint":
            lint(data, args.verilator)
        elif args.action == "build":
            if args.tier not in data["tiers"]:
                raise EvidenceError("select a declared --tier")
            build(data, args.tier, args)
        elif args.action == "coverage":
            coverage(data, args)
        elif args.action == "report":
            report(data)
        else:
            runs = selected_runs(data, args.action, args)
            if args.run:
                names = set(args.run)
                if names - {r["name"] for r in runs}:
                    raise EvidenceError("--run must name a selected canonical manifest run")
                runs = [r for r in runs if r["name"] in names]
            lint(data, args.verilator)
            for tier in dict.fromkeys(run["tier"] for run in runs):
                binary = build(data, tier, args)
                for run in runs:
                    if run["tier"] == tier:
                        run_one(data, run, binary)
    except (EvidenceError, OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

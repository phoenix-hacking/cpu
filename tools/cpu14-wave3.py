#!/usr/bin/env python3
"""Execute and bind CPU14's declared third-wave SV campaign, never graduation.

The independent architectural/transaction models live in the SV testbenches.
This driver validates real tool executions, exact outcomes and source identity.
"""
from __future__ import annotations

import argparse
import gzip
from collections import Counter
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import re
import resource
import shutil
import signal
import subprocess
import tempfile
import tarfile
import time
import zipfile

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build/cpu14-wave3"
MANIFEST = ROOT / "cores/cpu14/verification/wave3-sources.json"
EVIDENCE = ROOT / "cores/cpu14/verification/evidence/wave3.json"
DRIVER = Path(__file__).resolve()
PROFILE = {"generation": ["--cc", "--exe", "--main", "--timing", "--assert",
    "--output-split-cfuncs", "500", "--unroll-count", "4", "--output-groups", "16",
    "--output-groups-size", "8388608", "-Wall", "-Wno-UNUSEDSIGNAL",
    "-Wno-UNUSEDPARAM", "-Wno-PINCONNECTEMPTY"],
    "link": ["OPT_FAST=-O0", "OPT_SLOW=-O0",
             "CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384"]}


class Failure(RuntimeError):
    pass


def require(condition, message):
    if not condition:
        raise Failure(message)


def sha(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def now():
    return datetime.now(timezone.utc).isoformat()


def relative(path):
    path = Path(path)
    return str(path.relative_to(ROOT)) if path.is_relative_to(ROOT) else str(path)


def local(name):
    path = ROOT / name
    require(not Path(name).is_absolute() and path.resolve().is_relative_to(ROOT)
            and path.is_file(), "Missing or escaping source: " + name)
    return path


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
    temporary.replace(path)


def fingerprint(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def read_manifest():
    data = json.loads(MANIFEST.read_text())
    require(data.get("schema_version") == 1 and data.get("cpu") == 14
            and data.get("wave") == 3, "Wrong CPU14 wave manifest")
    if data.get("stage_baseline"):
        baseline = json.loads(local(data["stage_baseline"]).read_text())
        ledger = json.loads(local(data["stage_requirement_ledger"]).read_text())
        fields = ("id", "title", "required_interactions")
        original = [{key: row[key] for key in fields} for row in ledger["requirements"]]
        require(original == baseline["requirements"], "Original CPU14 requirement wording/order changed")
        plan = local(data["stage_verification_plan"]).read_text().split("## Environment", 1)
        require(len(plan) == 2 and hashlib.sha256(plan[1].encode()).hexdigest() == baseline["normative_plan_sha256"],
                "Original CPU14 verification obligations changed")
    names = [row["name"] for row in data["runs"]]
    require(names and len(names) == len(set(names)) and
            all(re.fullmatch(r"[A-Za-z0-9_-]+", name) for name in names), "Invalid run inventory")
    for name, tier in data["tiers"].items():
        require(re.fullmatch(r"[A-Za-z0-9_-]+", name) and
                re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", tier["top"]), "Invalid tier/top")
        require(tier["sources"] and len(tier["sources"]) == len(set(tier["sources"])), "Invalid source order")
        for key, value in tier.get("parameters", {}).items():
            require(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key) and type(value) is int,
                    "Parameters must be named integer constants")
    for row in data["runs"]:
        require(row["tier"] in data["tiers"] and type(row["seed"]) is int,
                "Run references an invalid tier/seed")
        require(all(isinstance(arg, str) and arg.startswith("+") for arg in row.get("arguments", [])),
                "Run arguments must be explicit simulator plusargs")
        if "failure_protocol" in row:
            require(row["failure_protocol"] == "native" and row.get("fatal_id")
                    and data["tiers"][row["tier"]].get("uvm"), "Invalid native checker protocol override")
    return data


def execute(command, log, timeout):
    log.parent.mkdir(parents=True, exist_ok=True)
    started, tick = now(), time.monotonic()
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    timed_out = False
    with log.open("w") as output:
        with subprocess.Popen(command, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT,
                              start_new_session=True, preexec_fn=no_core) as process:
            try:
                code = process.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                timed_out = True
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    code = process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    code = process.wait()
            except KeyboardInterrupt:
                # The compiler has its own process group. Cancel it explicitly
                # before releasing its temporary directory or reusing log paths.
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGTERM)
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait()
                raise
    return {"command": command, "started_at": started, "finished_at": now(),
            "elapsed_seconds": round(time.monotonic() - tick, 3), "exit_code": code,
            "timed_out": timed_out, "log": relative(log), "log_sha256": sha(log)}


def tool_info(executable):
    tool = Path(shutil.which(executable) or executable).resolve()
    require(tool.is_file(), "Missing compiler: " + str(tool))
    version = subprocess.check_output([str(tool), "--version"], text=True, timeout=30).strip()
    require(version.startswith("Verilator 5.054 "), "Run the pinned Verilator 5.054 bootstrap")
    binary = tool.with_name("verilator_bin")
    compiler = Path(shutil.which(os.environ.get("CXX", "g++")) or "").resolve()
    require(binary.is_file() and compiler.is_file(), "Incomplete pinned/native compiler installation")
    return {"path": str(tool), "version": version, "sha256": sha(tool),
            "verilator_bin_sha256": sha(binary), "cxx": str(compiler),
            "cxx_sha256": sha(compiler), "cxx_version": subprocess.check_output(
                [str(compiler), "--version"], text=True, timeout=30).splitlines()[0]}


def build_inputs(tier, tool):
    return {"top": tier["top"], "parameters": tier.get("parameters", {}),
            "source_order": tier["sources"], "source_hashes": {p: sha(local(p)) for p in tier["sources"]},
            "tool": tool, "profile": compile_profile(tier),
            "include_hashes": {p: sha(local(p)) for p in tier.get("includes", [])},
            "dependencies": uvm_identity() if tier.get("uvm") else None}


def build_paths(name):
    return BUILD / "bin" / name, BUILD / "builds" / (name + ".json")


def compile_profile(tier):
    if not tier.get("uvm"):
        return PROFILE
    return {"generation": ["--cc", "--exe", "--main", "--output-split-cfuncs", "500",
        "--timing", "--assert", "--coverage", "--trace", "--unroll-count", "4", "--output-groups", "64",
        "--output-groups-size", "33554432", "-Wno-fatal", "-Wno-lint", "-Wno-style", "-Wno-TIMESCALEMOD",
        "+define+UVM_NO_DPI", "+incdir+" + str(ROOT / ".tools/uvm/src")],
        "link": ["OPT_FAST=-O0", "OPT_SLOW=-O0", "CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384"]}


def uvm_identity():
    archive = ROOT / "third_party/accellera/uvm-2020.3.2.tar.gz"
    require(sha(archive) == "4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb",
            "UVM archive differs from pinned Accellera 2020.3.2 release")
    files = {relative(p): sha(p) for p in sorted((ROOT / ".tools/uvm/src").rglob("*")) if p.is_file()}
    expected = {}
    with tarfile.open(archive, "r:gz") as bundle:
        for member in bundle.getmembers():
            parts = Path(member.name).parts[1:]
            if member.isfile() and parts and parts[0] == "src":
                expected[".tools/uvm/" + "/".join(parts)] = hashlib.sha256(bundle.extractfile(member).read()).hexdigest()
    require(files == expected and expected, "Installed UVM source differs from pinned archive")
    return {"archive_sha256": sha(archive), "files": files}


def generation_command(name, tier, tool, directory):
    sources = list(tier["sources"])
    if tier.get("uvm"):
        sources.insert(0, str(ROOT / ".tools/uvm/src/uvm_pkg.sv"))
    return [tool["path"], *compile_profile(tier)["generation"],
        *[f"-G{key}={value}" for key, value in tier.get("parameters", {}).items()],
        *sources, "--top-module", tier["top"], "--Mdir", str(directory), "-o", tier.get("binary_name", name)]


def link_command(tier, directory, jobs):
    return ["make", "-C", str(directory), "-f", "V" + tier["top"] + ".mk",
            "-j", str(jobs), *compile_profile(tier)["link"]]


def lint_command(spec, tool):
    return [tool["path"], "--lint-only", "--assert", "-Wall",
        *[f"-G{k}={v}" for k, v in spec.get("parameters", {}).items()],
        "--top-module", spec["top"], *spec["sources"]]


def checked_build(data, name, tool):
    binary, receipt_path = build_paths(name)
    record = json.loads(receipt_path.read_text())
    inputs = build_inputs(data["tiers"][name], tool)
    require(record.get("status") == "pass" and record.get("inputs") == inputs
            and record.get("fingerprint") == fingerprint(inputs), "Stale build: " + name)
    require(binary.is_file() and sha(binary) == record["binary_sha256"], "Changed binary: " + name)
    steps = record["steps"]
    require(len(steps) == 2, "Incomplete compiler execution inventory: " + name)
    generation, link = steps[0]["command"], steps[1]["command"]
    require(generation.count("--Mdir") == 1 and link.count("-j") == 1,
            "Malformed compiler command: " + name)
    directory = Path(generation[generation.index("--Mdir") + 1])
    jobs = link[link.index("-j") + 1]
    expected_directory = ROOT / data["tiers"][name].get("build_directory", "build/cpu14-wave3/native/" + name)
    require(directory == expected_directory and isinstance(jobs, str) and jobs.isdigit() and int(jobs) >= 1,
            "Invalid generated build directory or workers: " + name)
    tier = data["tiers"][name]
    require(generation == generation_command(name, tier, tool, directory)
            and link == link_command(tier, directory, int(jobs)), "Compiler command changed: " + name)
    for suffix, step in zip(("generate", "link"), steps):
        require(step["exit_code"] == 0 and not step["timed_out"]
                and step["log"] == relative(BUILD / "builds" / (name + "-" + suffix + ".log"))
                and sha(local(step["log"])) == step["log_sha256"], "Invalid compiler execution: " + name)
    return binary, record


def build(data, name, tool, jobs):
    try:
        return checked_build(data, name, tool)
    except (Failure, OSError, ValueError, KeyError):
        pass
    tier = data["tiers"][name]
    inputs = build_inputs(tier, tool)
    binary, receipt_path = build_paths(name)
    directory = ROOT / tier.get("build_directory", "build/cpu14-wave3/native/" + name)
    owned_storage = None
    if not directory.exists():
        directory.parent.mkdir(parents=True, exist_ok=True)
        if directory.is_symlink(): directory.unlink()
        owned_storage = Path(tempfile.mkdtemp(prefix="cpu14-wave3-" + name + "-", dir="/tmp"))
        directory.symlink_to(owned_storage, target_is_directory=True)
    print("BUILD CPU14 " + name, flush=True)
    try:
        generation = generation_command(name, tier, tool, directory)
        link = link_command(tier, directory, jobs)
        steps = []
        for suffix, command, timeout in (("generate", generation, 900), ("link", link, 3600)):
            record = execute(command, BUILD / "builds" / (name + "-" + suffix + ".log"), timeout)
            steps.append(record)
            require(record["exit_code"] == 0 and not record["timed_out"],
                    "Build failed; inspect " + record["log"])
        require(inputs == build_inputs(tier, tool), "Sources changed during native compilation")
        binary.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(directory / tier.get("binary_name", name), binary)
        write_json(receipt_path, {"status": "pass", "tier": name, "inputs": inputs,
            "fingerprint": fingerprint(inputs), "binary": relative(binary),
            "binary_sha256": sha(binary), "steps": steps})
    finally:
        # Dispose only this invocation's owned generated directory, after
        # preserving the native binary and exact compiler receipts/logs.
        if owned_storage is not None:
            if directory.is_symlink() and directory.resolve() == owned_storage:
                directory.unlink()
            shutil.rmtree(owned_storage)
    return checked_build(data, name, tool)


def source_hashes(data):
    names = {relative(DRIVER), relative(MANIFEST), *data["evidence_inputs"]}
    for tier in data["tiers"].values():
        names.update(tier["sources"])
        names.update(tier.get("includes", []))
    for spec in data["lint"]:
        names.update(spec["sources"])
    return {name: sha(local(name)) for name in sorted(names)}


def observations(text, spec, tier):
    marker = spec.get("marker", tier["marker"])
    if tier.get("uvm") and spec.get("failure_protocol") != "native":
        return uvm_observations(text, spec, tier, marker)
    if spec.get("failure_protocol") == "native":
        require(not re.search(r"^UVM_(?:ERROR|FATAL)\b", text, re.M)
                and not re.search(r"^UVM_INFO\b.*?\[CPU14_\w*_PASS\]", text, re.M),
                "Native checker rejection contains UVM failure/completion")
    lines = [line for line in text.splitlines() if re.match(re.escape(marker) + r"(?:\s|$)", line)]
    if spec.get("fatal_id"):
        require(not lines and not re.search(r"^CPU14_\w*_PASS\b", text, re.M),
                "Rejected execution contains a positive completion marker")
        fatals = [line for line in text.splitlines() if re.match(r"^(?:\[\d+\]\s+)?%Fatal:", line)]
        errors = [line for line in text.splitlines() if re.match(r"^(?:\[\d+\]\s+)?%Error:", line)]
        require(len(errors) == 1 and len(fatals) <= 1, "Ambiguous native fatal output")
        authoritative = fatals[0] if fatals else errors[0]
        require(re.findall(r"\bCPU14_[A-Z0-9_]+\b", authoritative) == [spec["fatal_id"]]
                and len(re.findall(r"\b" + re.escape(spec["fatal_id"]) + r"\b", text)) == 1,
                "Expected exact checker rejection was not observed")
        if fatals:
            require("Verilog $stop" in errors[0] and not re.search(r"\bCPU14_[A-Z0-9_]+\b", errors[0]),
                    "Additional checker error after native fatal")
        return {}
    require(len(lines) == 1 and "%Error:" not in text and "%Fatal:" not in text,
            "Missing or ambiguous positive completion marker")
    tokens = lines[0].split()[1:]
    require(all("=" in token for token in tokens), "Malformed completion fields")
    pairs = [token.split("=", 1) for token in tokens]
    require(all(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key) for key, _ in pairs)
            and len({key for key, _ in pairs}) == len(pairs), "Invalid or duplicate completion fields")
    values = {key: int(value, 0) if value.startswith("0x") else int(value) for key, value in pairs}
    for key, value in {**tier.get("exact", {}), **spec.get("exact", {})}.items():
        require(values.get(key) == value, "Incorrect exact observation: " + key)
    for key, value in {**tier.get("minimum", {}), **spec.get("minimum", {})}.items():
        require(values.get(key, -1) >= value, "Missing nonvacuous observation: " + key)
    require(values.get("seed") == spec["seed"], "Wrong executed seed")
    return values


def uvm_observations(text, spec, tier, marker):
    summary = {}
    for level in ("ERROR", "FATAL"):
        counts = re.findall(r"^UVM_" + level + r"\s*:\s*(\d+)\s*$", text, re.M)
        require(len(counts) == 1, "Missing/duplicate UVM severity summary")
        summary[level] = int(counts[0])
    # Parse the report ID from its actual envelope, before payload. An ID or
    # completion marker merely quoted inside another message has no authority.
    messages = []
    envelope = re.compile(r"^UVM_(INFO|WARNING|ERROR|FATAL)\s+.*?@\s+[^:\n]+:\s+\S+\s+\[([^\]\n]+)\]\s*(.*)$")
    for line in text.splitlines():
        if not re.match(r"^UVM_(?:INFO|WARNING|ERROR|FATAL)\b", line):
            continue
        if re.fullmatch(r"UVM_(?:INFO|WARNING|ERROR|FATAL)\s*:\s*\d+\s*", line):
            continue
        found = envelope.fullmatch(line)
        require(found is not None, "Malformed UVM report envelope")
        messages.append(found.groups())
    require(summary["ERROR"] == 0 and not any(level == "ERROR" for level, _, _ in messages), "UVM error emitted")
    fatals = [report_id for level, report_id, _ in messages if level == "FATAL"]
    require("%Error:" not in text and "%Fatal:" not in text, "Native failure cannot count as a UVM expected fatal")
    lines = [payload for level, report_id, payload in messages if level == "INFO" and report_id == marker]
    if spec.get("fatal_id"):
        require(summary["FATAL"] == 1 and fatals == [spec["fatal_id"]] and not lines
                and not any(re.fullmatch(r"CPU14_\w*_PASS", report_id) for _, report_id, _ in messages),
                "Wrong UVM checker failure")
        return {}
    require(summary["FATAL"] == 0 and not fatals and len(lines) == 1, "Missing or failed UVM completion")
    return observations(marker + " " + lines[0] + "\n", spec, {**tier, "uvm": False, "marker": marker})


def run_command(data, spec, binary):
    command = [str(binary), "+SEED=" + str(spec["seed"]), *spec.get("arguments", [])]
    coverage = None
    if data["tiers"][spec["tier"]].get("uvm"):
        command += ["+UVM_TESTNAME=cpu14_qualification_test", "+UVM_NO_RELNOTES", "+verilator+seed+" + str(spec["seed"])]
        if not spec.get("fatal_id"):
            coverage = BUILD / "coverage" / (spec["name"] + ".dat.gz")
            command += ["+verilator+coverage+file+" + str(coverage.with_suffix(""))]
    return command, coverage


def accepted_exit(spec, tier, code):
    uvm_protocol = tier.get("uvm") and spec.get("failure_protocol") != "native"
    return type(code) is int and (code == 0 if uvm_protocol or not spec.get("fatal_id") else code in (1, -6))


def coverage_bins(path, sources):
    result = {"ordinary": {}, "ignore": {}, "illegal": {}}
    with gzip.open(path, "rt") as stream:
        for line in stream:
            if not line.startswith("C '"):
                continue
            key, number = line[3:].rstrip("\n").rsplit("' ", 1)
            count = int(number)
            details = dict(part.split("\x02", 1) for part in key.split("\x01") if "\x02" in part)
            filename = Path(details.get("f", ""))
            filename = relative(filename) if filename.is_absolute() else filename.as_posix()
            if details.get("t") != "covergroup" or filename not in sources:
                continue
            kind = details.get("Bt", "ordinary");name = filename + "::" + details.get("h", "")
            require(kind in result and count >= 0 and details.get("h") and name not in result[kind], "Malformed coverage bin")
            require(kind != "illegal" or count == 0, "Positive run hit illegal bin: " + name)
            result[kind][name] = count
    require(result["ordinary"], "Positive UVM database has no owned functional bins")
    return result


def run(data, spec, tool, jobs):
    binary, built = build(data, spec["tier"], tool, jobs)
    before = source_hashes(data)
    command, coverage = run_command(data, spec, binary)
    if coverage:
        coverage.parent.mkdir(parents=True, exist_ok=True)
        coverage.unlink(missing_ok=True);coverage.with_suffix("").unlink(missing_ok=True)
    log = BUILD / "results" / (spec["name"] + ".log")
    record = execute(command, log, spec.get("timeout_seconds", 300))
    record.update(name=spec["name"], tier=spec["tier"], seed=spec["seed"], source_hashes=before,
                  build_fingerprint=built["fingerprint"], binary_sha256=built["binary_sha256"], status="failed")
    try:
        require(not record["timed_out"], "Run exceeded its host deadline")
        require(accepted_exit(spec, data["tiers"][spec["tier"]], record["exit_code"]), "Unexpected simulator exit")
        record["observations"] = observations(log.read_text(), spec, data["tiers"][spec["tier"]])
        require(source_hashes(data) == before, "Inputs changed during simulation")
        record["coverage"] = None
        if coverage:
            raw = coverage.with_suffix("")
            require(raw.is_file() and raw.stat().st_size > 0, "Missing actual UVM coverage database")
            with raw.open("rb") as source, gzip.open(coverage, "wb") as target:
                shutil.copyfileobj(source, target)
            with gzip.open(coverage, "rb") as recovered:
                require(hashlib.file_digest(recovered, "sha256").hexdigest() == sha(raw), "Coverage compression changed bytes")
            raw.unlink()
            record["coverage"] = {"path": relative(coverage), "sha256": sha(coverage)}
            coverage_bins(coverage, set(data["coverage_sources"]))
        require(source_hashes(data) == before, "Inputs changed during execution/coverage validation")
        record["status"] = "expected_failure" if spec.get("fatal_id") else "pass"
    finally:
        write_json(log.with_suffix(".run.json"), record)
    print("PASS CPU14 " + spec["name"] + " " + record["status"], flush=True)


def lint(data, tool):
    sources = source_hashes(data)
    rows = []
    for spec in data["lint"]:
        command = lint_command(spec, tool)
        row = execute(command, BUILD / "lint" / (spec["name"] + ".log"), 600)
        rows.append(row)
        require(row["exit_code"] == 0 and not row["timed_out"], "Strict lint failed: " + spec["name"])
    require(source_hashes(data) == sources, "Inputs changed during lint")
    write_json(BUILD / "lint.json", {"status": "pass", "tool": tool, "source_hashes": sources, "runs": rows})
    print("PASS CPU14 strict RTL lint profiles=" + str(len(rows)), flush=True)


def report(data, tool, publish):
    sources = source_hashes(data)
    linted = json.loads((BUILD / "lint.json").read_text())
    require(linted.get("status") == "pass" and linted.get("source_hashes") == sources
            and linted.get("tool") == tool, "Missing/current strict lint evidence")
    require(len(linted["runs"]) == len(data["lint"]), "Incomplete lint inventory")
    for spec, row in zip(data["lint"], linted["runs"]):
        require(row["exit_code"] == 0 and not row["timed_out"]
                and row["command"] == lint_command(spec, tool)
                and row["log"] == relative(BUILD / "lint" / (spec["name"] + ".log"))
                and sha(local(row["log"])) == row["log_sha256"], "Changed lint execution")
    records, builds = [], {}
    bins = {kind: Counter() for kind in ("ordinary", "ignore", "illegal")}
    bin_inventory = None
    for spec in data["runs"]:
        binary, built = checked_build(data, spec["tier"], tool)
        builds[spec["tier"]] = built
        log = BUILD / "results" / (spec["name"] + ".log")
        row = json.loads(log.with_suffix(".run.json").read_text())
        expected = "expected_failure" if spec.get("fatal_id") else "pass"
        require(row.get("name") == spec["name"] and row.get("status") == expected
                and row.get("tier") == spec["tier"] and row.get("seed") == spec["seed"]
                and row.get("log") == relative(log)
                and row.get("source_hashes") == sources and not row.get("timed_out"), "Missing/current run: " + spec["name"])
        command, coverage = run_command(data, spec, binary)
        require(row["command"] == command
                and row["build_fingerprint"] == built["fingerprint"]
                and row["binary_sha256"] == built["binary_sha256"]
                and sha(log) == row["log_sha256"], "Run identity changed: " + spec["name"])
        require(accepted_exit(spec, data["tiers"][spec["tier"]], row["exit_code"]), "Run exit changed")
        if coverage:
            require(row.get("coverage") == {"path": relative(coverage), "sha256": sha(coverage)}, "Changed positive coverage")
            observed_bins = coverage_bins(coverage, set(data["coverage_sources"]))
            inventory = {kind: set(value) for kind, value in observed_bins.items()}
            require(bin_inventory is None or bin_inventory == inventory, "UVM runs disagree on defined bins")
            bin_inventory = inventory
            for kind in bins: bins[kind].update(observed_bins[kind])
        else:
            require(row.get("coverage") is None, "Nonpositive/non-UVM run contributed coverage")
        require(row["observations"] == observations(log.read_text(), spec, data["tiers"][spec["tier"]]),
                "Recorded observations differ from actual output")
        records.append(row)
    require({p.stem.removesuffix(".run") for p in (BUILD / "results").glob("*.run.json")} ==
            {row["name"] for row in data["runs"]}, "Unexpected run sidecar outside declared campaign")
    # Preserve actual small execution products for review. Native executables
    # remain in build/ and CI artifacts; their identities are in each receipt.
    paths = {BUILD / "lint.json"}
    paths.update(local(row["log"]) for row in linted["runs"])
    for row in records:
        path = local(row["log"])
        paths.update((path, path.with_suffix(".run.json")))
        if row.get("coverage"): paths.add(local(row["coverage"]["path"]))
    for name, built in builds.items():
        paths.add(build_paths(name)[1])
        paths.update(local(step["log"]) for step in built["steps"])
    payload, file_hashes = io.BytesIO(), {}
    with zipfile.ZipFile(payload, "w", compression=zipfile.ZIP_DEFLATED) as bundle:
        for path in sorted(paths):
            name = str(path.relative_to(BUILD))
            contents = path.read_bytes()
            file_hashes[name] = hashlib.sha256(contents).hexdigest()
            entry = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            entry.compress_type = zipfile.ZIP_DEFLATED
            entry.external_attr = 0o100644 << 16
            bundle.writestr(entry, contents)
    archive = EVIDENCE.with_name("wave3-run.zip")
    archive_info = {"path": relative(archive),
                    "sha256": hashlib.sha256(payload.getvalue()).hexdigest(), "files": file_hashes}
    functional = {kind: {"defined": len(values), "hit": sum(n > 0 for n in values.values()),
        "unhit": sorted(k for k, n in values.items() if n == 0), "counts": dict(sorted(values.items()))} for kind, values in bins.items()}
    if any(tier.get("uvm") for tier in data["tiers"].values()):
        require(functional["ordinary"]["defined"] and not functional["ordinary"]["unhit"] and functional["illegal"]["hit"] == 0,
                "Declared UVM ordinary/illegal coverage gate is incomplete")
    result = {"schema_version": 1, "cpu": 14, "wave": 3, "status": "pass",
        "functional_coverage": functional,
        "scope": "Declared wave-three qualification campaign; full CPU14 graduation remains subject to the original requirement ledger.",
        "verification_closure": "not_claimed", "stage_graduation": "open", "recorded_at": now(),
        "source_hashes": sources, "tool": tool, "lint": linted, "runs": records,
        "positive_runs": sum(r["status"] == "pass" for r in records),
        "checker_negatives": sum(r["status"] == "expected_failure" for r in records),
        "wave_milestones": data["wave_milestones"], "implementation_waves": 3,
        "execution_archive": archive_info}
    write_json(BUILD / "results/summary.json", result)
    if publish:
        archive.parent.mkdir(parents=True, exist_ok=True)
        archive.write_bytes(payload.getvalue())
        write_json(EVIDENCE, result)
    print("CPU14_WAVE3_PASS positive_runs=%d checker_negatives=%d full_graduation=open" %
          (result["positive_runs"], result["checker_negatives"]), flush=True)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("lint", "build", "test", "wave3", "report", "validate"))
    parser.add_argument("--tier")
    parser.add_argument("--group", default="all", choices=("all", "backend", "core", "operand", "memory", "reset", "prediction", "uvm"))
    parser.add_argument("--jobs", type=int, default=1)
    parser.add_argument("--verilator", default=str(ROOT / ".tools/python/verilator/bin/verilator"))
    parser.add_argument("--publish", action="store_true")
    args = parser.parse_args()
    require(args.jobs >= 1, "At least one native compiler worker is required")
    data, tool = read_manifest(), tool_info(args.verilator)
    selected = [row for row in data["runs"] if
        (args.group == "all" or data["tiers"][row["tier"]]["group"] == args.group)
        and (not args.tier or row["tier"] == args.tier)]
    require(selected, "No declared runs match the requested selection")
    if args.action in ("lint", "wave3"):
        lint(data, tool)
    if args.action == "build":
        for name in dict.fromkeys(row["tier"] for row in selected):
            build(data, name, tool, args.jobs)
    if args.action in ("test", "wave3"):
        for row in selected:
            run(data, row, tool, args.jobs)
    if args.action in ("wave3", "report", "validate"):
        require(args.group == "all" and not args.tier, "Whole-wave reporting requires the complete declared inventory")
        result = report(data, tool, args.publish)
        if args.action == "validate":
            published = json.loads(EVIDENCE.read_text())
            # The publication instant is metadata; every substantive input,
            # execution, observed outcome and archived byte must still match.
            require({k: v for k, v in published.items() if k != "recorded_at"} ==
                    {k: v for k, v in result.items() if k != "recorded_at"}, "Published wave evidence is stale")
            require(sha(local(result["execution_archive"]["path"])) == result["execution_archive"]["sha256"],
                    "Published execution archive changed")


if __name__ == "__main__":
    try:
        main()
    except (Failure, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print("FAIL CPU14 wave3: " + str(error), flush=True)
        raise SystemExit(1)

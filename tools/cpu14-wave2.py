#!/usr/bin/env python3
"""Execute and bind CPU14's declared second-wave SV campaign, never graduation.

The independent architectural/transaction models live in the SV testbenches.
This driver validates real tool executions, exact outcomes and source identity.
"""
from __future__ import annotations

import argparse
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
import time
import zipfile

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build/cpu14-wave2"
MANIFEST = ROOT / "cores/cpu14/verification/wave2-sources.json"
EVIDENCE = ROOT / "cores/cpu14/verification/evidence/wave2.json"
DRIVER = Path(__file__).resolve()
PROFILE = {"generation": ["--cc", "--exe", "--main", "--timing", "--assert",
    "--output-split-cfuncs", "500", "--output-groups", "16",
    "--output-groups-size", "8388608", "-Wall", "-Wno-UNUSEDSIGNAL",
    "-Wno-UNUSEDPARAM", "-Wno-PINCONNECTEMPTY"],
    "link": ["OPT_FAST=-O0", "OPT_SLOW=-O0",
             "CXXFLAGS=--param=ggc-min-expand=10 --param=ggc-min-heapsize=32768"]}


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
            and data.get("wave") == 2, "Wrong CPU14 wave manifest")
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
            "tool": tool, "profile": PROFILE}


def build_paths(name):
    return BUILD / "bin" / name, BUILD / "builds" / (name + ".json")


def generation_command(name, tier, tool, directory):
    return [tool["path"], *PROFILE["generation"],
        *[f"-G{key}={value}" for key, value in tier.get("parameters", {}).items()],
        *tier["sources"], "--top-module", tier["top"], "--Mdir", str(directory), "-o", name]


def link_command(tier, directory, jobs):
    return ["make", "-C", str(directory), "-f", "V" + tier["top"] + ".mk",
            "-j", str(jobs), *PROFILE["link"]]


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
    require(directory.is_absolute() and directory.name.startswith("cpu14-wave2-" + name + "-")
            and isinstance(jobs, str) and jobs.isdigit() and int(jobs) >= 1,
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
    directory = Path(tempfile.mkdtemp(prefix="cpu14-wave2-" + name + "-",
                                     dir=os.environ.get("CPU14_BUILD_TMPDIR", "/tmp")))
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
        shutil.copy2(directory / name, binary)
        write_json(receipt_path, {"status": "pass", "tier": name, "inputs": inputs,
            "fingerprint": fingerprint(inputs), "binary": relative(binary),
            "binary_sha256": sha(binary), "steps": steps})
    finally:
        # Only this invocation's mkdtemp-owned generated build is disposable.
        shutil.rmtree(directory)
    return checked_build(data, name, tool)


def source_hashes(data):
    names = {relative(DRIVER), relative(MANIFEST), *data["evidence_inputs"]}
    for tier in data["tiers"].values():
        names.update(tier["sources"])
    for spec in data["lint"]:
        names.update(spec["sources"])
    return {name: sha(local(name)) for name in sorted(names)}


def observations(text, spec, tier):
    marker = tier["marker"]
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


def run(data, spec, tool, jobs):
    binary, built = build(data, spec["tier"], tool, jobs)
    before = source_hashes(data)
    command = [str(binary), "+SEED=" + str(spec["seed"]), *spec.get("arguments", [])]
    log = BUILD / "results" / (spec["name"] + ".log")
    record = execute(command, log, spec.get("timeout_seconds", 300))
    record.update(name=spec["name"], tier=spec["tier"], seed=spec["seed"], source_hashes=before,
                  build_fingerprint=built["fingerprint"], binary_sha256=built["binary_sha256"], status="failed")
    try:
        require(not record["timed_out"], "Run exceeded its host deadline")
        require((record["exit_code"] != 0) if spec.get("fatal_id") else (record["exit_code"] == 0),
                "Unexpected simulator exit")
        record["observations"] = observations(log.read_text(), spec, data["tiers"][spec["tier"]])
        require(source_hashes(data) == before, "Inputs changed during simulation")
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
        require(row["command"] == [str(binary), "+SEED=" + str(spec["seed"]), *spec.get("arguments", [])]
                and row["build_fingerprint"] == built["fingerprint"]
                and row["binary_sha256"] == built["binary_sha256"]
                and sha(log) == row["log_sha256"], "Run identity changed: " + spec["name"])
        require((row["exit_code"] != 0) if spec.get("fatal_id") else (row["exit_code"] == 0), "Run exit changed")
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
    archive = EVIDENCE.with_name("wave2-run.zip")
    archive_info = {"path": relative(archive),
                    "sha256": hashlib.sha256(payload.getvalue()).hexdigest(), "files": file_hashes}
    result = {"schema_version": 1, "cpu": 14, "wave": 2, "status": "pass",
        "scope": "Declared second-wave integration; full CPU14 graduation remains open.",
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
    print("CPU14_WAVE2_PASS positive_runs=%d checker_negatives=%d full_graduation=open" %
          (result["positive_runs"], result["checker_negatives"]), flush=True)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("lint", "build", "test", "wave2", "report", "validate"))
    parser.add_argument("--tier")
    parser.add_argument("--group", default="all", choices=("all", "backend", "core", "operand", "memory"))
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
    if args.action in ("lint", "wave2"):
        lint(data, tool)
    if args.action == "build":
        for name in dict.fromkeys(row["tier"] for row in selected):
            build(data, name, tool, args.jobs)
    if args.action in ("test", "wave2"):
        for row in selected:
            run(data, row, tool, args.jobs)
    if args.action in ("wave2", "report", "validate"):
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
        print("FAIL CPU14 wave2: " + str(error), flush=True)
        raise SystemExit(1)

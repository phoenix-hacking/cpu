#!/usr/bin/env python3
"""Execute and revalidate CPU15's standalone first-wave hardware campaign.

This is a component milestone. It never grants full CPU15 graduation.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import importlib.util
import json
import os
from pathlib import Path, PurePosixPath
import re
import resource
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import zipfile

ROOT = Path(__file__).resolve().parents[3]
BASE = ROOT / "cores/cpu15/verification"
BUILD = ROOT / "build/cpu15-wave1"
MANIFEST = BASE / "wave1-sources.json"
EVIDENCE = BASE / "evidence/wave1.json"
ARCHIVE = BASE / "evidence/wave1-run.zip"
FORMAL = BASE / "formal-wave1"
RUNNER_LOAD_SHA = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
UVM_SHA = "4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb"
CPU14_ANCHORS = {
    "cores/cpu14/verification/evidence/qualification/graduation.json":
        "efc06aaa036a67b0f829a1fadc59cc433c549792c36e060f0adea524a5c4d2ba",
    "cores/cpu14/verification/evidence/qualification/metadata.json":
        "7dcef269c7a41aed7fca272a305134a284b702bb0763bf4945ad6eec14bd2558",
}
UVM_FRAMEWORK_WARNINGS = {
    "NO_DPI_USED": ("/.tools/uvm/src/base/uvm_test_runner.svh(207)",
                    "We are thinking of removing support for UVM_NO_DPI.  Please try this test without it and evaluate the impact"),
    "NO_VISIT_CHECK": ("/.tools/uvm/src/base/uvm_traversal.svh(314)",
                       "Because UVM_REGEX_NO_DPI is defined, no uvm component name constraints will be checked"),
}
COVERAGE_HELPER = ROOT / "tools/cpu14-inherited-coverage.py"
spec = importlib.util.spec_from_file_location("cpu15_native_coverage", COVERAGE_HELPER)
cov = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cov)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha(path):
    return sha_bytes(Path(path).read_bytes())


def read(path):
    return json.loads(Path(path).read_text())


def save(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")


def rel(path):
    return Path(path).resolve().relative_to(ROOT).as_posix()


def safe_path(name, root=ROOT):
    p = PurePosixPath(name)
    require(not p.is_absolute() and p.parts and ".." not in p.parts and
            "\\" not in name and p.as_posix() == name, "Unsafe artifact path: " + name)
    result = root / name
    require(result.resolve().is_relative_to(root.resolve()), "Escaping artifact path")
    require(not any(parent.is_symlink() for parent in [result, *result.parents]
                    if parent.is_relative_to(root)), "Symlink artifact path")
    return result


def manifest():
    m = read(MANIFEST)
    require(m["schema_version"] == 1 and m["cpu"] == 15 and m["wave"] == 1,
            "Wrong CPU15 wave contract")
    require(list(m["profiles"]) == ["small", "standard", "larger"] and
            m["seeds"] == [1, 42] and len(m["mutations"]) == 3,
            "Changed first-wave execution inventory")
    require(m["scope"] == "standalone_value_prediction_and_validation_components" and
            m["top"] == "cpu15_wave1_uvm_top" and m["test"] == "cpu15_wave1_test",
            "Changed component boundary or UVM entry point")
    return m


def input_hashes(m):
    require(sha(Path(__file__)) == RUNNER_LOAD_SHA and read(MANIFEST) == m,
            "Runner or manifest changed after process start")
    names = set(m["rtl"] + m["verification_sources"] + [
        rel(MANIFEST), rel(Path(__file__)),
        "cores/cpu15/Makefile",
        "cores/cpu15/README.md",
        "cores/cpu15/verification.md",
        "cores/cpu15/verification/requirements.json",
        "cores/cpu15/verification/value-predictor-contract.md",
        "cores/cpu15/verification/value-tracker-contract.md",
        "cores/cpu15/verification/wave1-contract.md",
        "cores/cpu15/wave-plan.md",
        "cores/cpu15/verification/wave1-testplan.md",
        "cores/cpu15/verification/cpu14-baseline.json",
        "cores/cpu15/verification/stage-baseline.json",
        "cores/cpu15/verification/wave1-toolchain.json",
        "cores/cpu15/verification/test-wave1.py",
        "cores/cpu15/verification/publish-wave1.py",
        ".github/workflows/cpu15.yml",
        "tools/requirements-linux-x86_64.txt",
        "tools/bootstrap-cpu14.sh",
        "tools/bootstrap-cpu14-wave3.sh",
        "tools/cpu14-inherited-coverage.py",
        "third_party/accellera/uvm-2020.3.2.tar.gz",
        "cores/cpu14/verification/formal/bootstrap.sh",
        "cores/cpu14/verification/formal/requirements-linux-x86_64.txt",
        "cores/cpu14/verification/formal/counter_concat_regression.smt2",
    ])
    formal_sources = sorted(p for p in FORMAL.rglob("*")
                            if p.is_file() and p.suffix in (".py", ".sv", ".md", ".json")
                            and p.name != "evidence.json"
                            and "evidence" not in p.relative_to(FORMAL).parts)
    require((FORMAL / "run.py") in formal_sources, "Missing actual-RTL formal campaign")
    names.update(rel(p) for p in formal_sources)
    require(set(rel(p) for p in (ROOT / "cores/cpu15/rtl").glob("*.sv")) == set(m["rtl"]),
            "Undeclared CPU15 production RTL")
    result = {}
    for name in sorted(names):
        p = safe_path(name)
        require(p.is_file(), "Missing wave input: " + name)
        result[name] = sha(p)
    return result


def baseline_check():
    record = read(BASE / "cpu14-baseline.json")
    require(record["commit"] == "60ebffe74b0cba539dd1f630b38361f8d4be9709",
            "Changed qualified CPU14 baseline")
    require(record["schema_version"] == 1 and record["files"] == CPU14_ANCHORS,
            "Missing or changed immutable CPU14 certificate anchors")
    for name, digest in record["files"].items():
        require(sha(safe_path(name)) == digest, "Qualified CPU14 input changed: " + name)
    graduation = read(ROOT / "cores/cpu14/verification/evidence/qualification/graduation.json")
    metadata = read(ROOT / "cores/cpu14/verification/evidence/qualification/metadata.json")
    protected = dict(graduation["source_hashes"])
    protected.update(graduation["artifact_hashes"])
    protected.update(metadata["metadata_hashes"])
    for name, digest in protected.items():
        require(sha(safe_path(name)) == digest, "Qualified CPU14 evidence/input changed: " + name)
    stage = read(BASE / "stage-baseline.json")
    ledger = read(BASE / "requirements.json")
    require([{k: r[k] for k in ("id", "title", "required_interactions")}
             for r in ledger["requirements"]] == stage["requirements"],
            "Original CPU15 requirement contract changed")
    require(all(r["status"] == "open" and r["open"] for r in ledger["requirements"]),
            "Component wave must not close full CPU15 stage requirements")
    readme_tail = (ROOT / "cores/cpu15/README.md").read_text().split("## Why this machine exists", 1)[1]
    plan_tail = (ROOT / "cores/cpu15/verification.md").read_text().split("## Environment and observation", 1)[1]
    require(sha_bytes(readme_tail.encode()) == stage["readme_tail_sha256"] and
            sha_bytes(plan_tail.encode()) == stage["verification_tail_sha256"],
            "Original CPU15 normative lesson/verification plan changed")
    return len(set(protected) | set(record["files"]))


def execute(command, log, timeout=900):
    log.parent.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    env["VERILATOR_SOLVER"] = str(ROOT / ".tools/python/bin/z3") + " --in"
    start = time.monotonic()
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with log.open("w") as stream:
        try:
            result = subprocess.run(command, cwd=ROOT, env=env, stdout=stream,
                                    stderr=subprocess.STDOUT, timeout=timeout,
                                    preexec_fn=no_core, check=False)
        except subprocess.TimeoutExpired as exc:
            stream.write("\nCPU15_EXECUTION_TIMEOUT\n")
            raise ValueError("Execution timed out; no evidence credit: " + str(log)) from exc
    return {"command": command, "returncode": result.returncode,
            "seconds": round(time.monotonic() - start, 6),
            "log": rel(log), "log_sha256": sha(log)}


def uvm_sources():
    archive = ROOT / "third_party/accellera/uvm-2020.3.2.tar.gz"
    require(sha(archive) == UVM_SHA, "Changed upstream UVM archive")
    expected = {}
    with tarfile.open(archive, "r:gz") as tf:
        for member in tf.getmembers():
            parts = Path(member.name).parts[1:]
            if member.isfile() and parts and parts[0] == "src":
                expected[".tools/uvm/" + "/".join(parts)] = sha_bytes(tf.extractfile(member).read())
    require(len(expected) == 186, "Unexpected upstream UVM inventory")
    return expected


def validate_tools(tool, workspace):
    pin = read(BASE / "wave1-toolchain.json")
    require(pin["schema_version"] == 1 and pin["platform"] == "linux-x86_64",
            "Wrong pinned toolchain platform")
    require(tool["compiler"] == str(Path(workspace) / ".tools/python/verilator/bin/verilator") and
            tool["version"] == pin["version"] and tool["solver_version"] == pin["solver_version"] and
            tool["pinned_files"] == pin["files"] and
            tool["compiler_sha256"] == pin["files"][".tools/python/verilator/bin/verilator"] and
            tool["native_compiler_sha256"] == pin["files"][".tools/python/verilator/bin/verilator_bin"] and
            tool["solver_sha256"] == pin["files"][".tools/python/bin/z3"],
            "Unpinned compiler or solver bytes/version")
    require(tool["uvm_archive_sha256"] == UVM_SHA and tool["uvm_sources"] == uvm_sources(),
            "Unpinned UVM source inventory")
    require(Path(tool["host_compiler_path"]).is_absolute() and
            re.fullmatch(r"[0-9a-f]{64}", tool["host_compiler_sha256"]) and
            tool["host_compiler"], "Missing host C++ compiler identity")


def tools():
    compiler = ROOT / ".tools/python/verilator/bin/verilator"
    native = compiler.with_name("verilator_bin")
    solver = ROOT / ".tools/python/bin/z3"
    require(all(p.is_file() for p in (compiler, native, solver)), "Run the CPU15-local bootstrap first")
    pin = read(BASE / "wave1-toolchain.json")
    installed_files = {name: sha(safe_path(name)) for name in pin["files"]}
    require(installed_files == pin["files"], "Installed compiler/runtime/solver bytes changed")
    version = subprocess.check_output([str(compiler), "--version"], text=True).strip()
    z3_version = subprocess.check_output([str(solver), "--version"], text=True).strip()
    expected = uvm_sources()
    installed = {rel(p): sha(p) for p in (ROOT / ".tools/uvm/src").rglob("*") if p.is_file()}
    require(installed == expected and len(expected) == 186, "Installed UVM source mismatch")
    host_compiler = Path(shutil.which("g++") or "missing-g++").resolve()
    require(host_compiler.is_file(), "Missing host C++ compiler")
    result = {"compiler": str(compiler), "compiler_sha256": sha(compiler),
            "native_compiler_sha256": sha(native), "version": version,
            "solver_version": z3_version, "solver_sha256": sha(solver),
            "pinned_files": installed_files,
            "uvm_archive_sha256": UVM_SHA, "uvm_sources": expected,
            "host_compiler_path": str(host_compiler), "host_compiler_sha256": sha(host_compiler),
            "host_compiler": subprocess.check_output([str(host_compiler), "--version"], text=True).splitlines()[0]}
    validate_tools(result, str(ROOT))
    return result


def config(m, name):
    return m["profiles"][name if name in m["profiles"] else "standard"]


def build_sources(m, name, materialize=True):
    sources = list(m["rtl"] + m["verification_sources"])
    mutation = m["mutations"].get(name)
    mutation_identity = None
    if mutation:
        original = (ROOT / mutation["source"]).read_text()
        require(original.count(mutation["old"]) == 1, "Ambiguous actual-RTL mutation")
        changed = original.replace(mutation["old"], mutation["new"])
        path = BUILD / "variants" / name / Path(mutation["source"]).name
        if materialize:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(changed)
        sources[sources.index(mutation["source"])] = rel(path)
        mutation_identity = {"original": mutation["source"],
                             "original_sha256": sha(ROOT / mutation["source"]),
                             "variant": rel(path), "variant_sha256": sha_bytes(changed.encode()),
                             "old": mutation["old"], "new": mutation["new"]}
    return sources, mutation_identity


def commands(m, name, tool, workspace, jobs):
    root = Path(workspace)
    obj = root / "build/cpu15-wave1/obj" / name
    sources, _ = build_sources(m, name, materialize=False)
    defines = ["+define+" + k + "=" + str(v) for k, v in config(m, name).items()
               if k.startswith("CPU15_")]
    generate = [str(root / ".tools/python/verilator/bin/verilator"),
                "--cc", "--exe", "--main", "--timing", "--assert", "--coverage",
                "--output-split-cfuncs", "500", "--unroll-count", "4",
                "--output-groups", "64", "--output-groups-size", "33554432",
                "-Wno-fatal", "-Wno-lint", "-Wno-style", "-Wno-TIMESCALEMOD",
                "+define+UVM_NO_DPI", *defines,
                "+incdir+" + str(root / ".tools/uvm/src"),
                str(root / ".tools/uvm/src/uvm_pkg.sv"), *sources,
                "--top-module", m["top"], "--Mdir", str(obj), "-o", "cpu15_wave1"]
    link = ["make", "-C", str(obj), "-f", "V" + m["top"] + ".mk", "-j", str(jobs),
            "CXX=" + tool["host_compiler_path"], "LINK=" + tool["host_compiler_path"],
            "OPT_FAST=-O0", "OPT_SLOW=-O0",
            "CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384"]
    return generate, link


def build(m, name, tool, jobs):
    sources, mutation = build_sources(m, name)
    generate, link = commands(m, name, tool, str(ROOT), jobs)
    identity = {"sources": {p: sha(ROOT / p) for p in sources}, "tool": tool,
                "configuration": config(m, name), "mutation": mutation,
                "generate": generate, "link": link}
    receipt = BUILD / "builds" / (name + ".json")
    binary = BUILD / "obj" / name / "cpu15_wave1"
    if receipt.exists() and binary.exists():
        old = read(receipt)
        if (old.get("identity") == identity and old.get("binary_sha256") == sha(binary) and
            all(sha(ROOT / old[k]["log"]) == old[k]["log_sha256"] and old[k]["returncode"] == 0
                for k in ("generate", "link"))):
            print("CPU15_BUILD_CURRENT " + name, flush=True)
            return old
    obj = binary.parent
    if obj.exists():
        shutil.rmtree(obj)
    obj.mkdir(parents=True)
    print("CPU15_BUILD " + name, flush=True)
    generation = execute(generate, BUILD / "build-logs" / (name + "-generate.log"), 900)
    require(generation["returncode"] == 0, "Verilator generation failed: " + generation["log"])
    linked = execute(link, BUILD / "build-logs" / (name + "-link.log"), 1800)
    require(linked["returncode"] == 0 and binary.is_file(), "Native build failed: " + linked["log"])
    require(identity["sources"] == {p: sha(ROOT / p) for p in sources}, "Build sources changed")
    require(tools() == tool, "Compiler/runtime/UVM bytes changed during build")
    row = {"name": name, "workspace": str(ROOT), "jobs": jobs, "identity": identity,
           "binary": rel(binary), "binary_sha256": sha(binary),
           "generate": generation, "link": linked}
    save(receipt, row)
    return row


def lint_commands(m, tool):
    for module in ("predictor", "tracker"):
        path = "cores/cpu15/rtl/cpu15_value_" + module + ".sv"
        for name, cfg in m["profiles"].items():
            parameters = ({"ENTRIES": cfg["CPU15_PRED_ENTRIES"], "THRESHOLD": cfg["CPU15_THRESHOLD"]}
                          if module == "predictor" else
                          {"ENTRIES": cfg["CPU15_TRACK_ENTRIES"], "AGE_W": cfg["CPU15_AGE_W"]})
            command = [tool["compiler"], "--lint-only", "--assert", "-Wall",
                       *["-G" + k + "=" + str(v) for k, v in parameters.items()],
                       "--top-module", "cpu15_value_" + module, path]
            yield command, rel(BUILD / "lint" / (module + "-" + name + ".log"))


def lint(m, tool):
    before = input_hashes(m)
    rows = []
    for command, log in lint_commands(m, tool):
        row = execute(command, ROOT / log, 120)
        require(row["returncode"] == 0, "Strict production RTL lint failed: " + row["log"])
        rows.append(row)
    require(input_hashes(m) == before, "Inputs changed during strict lint")
    save(BUILD / "lint.json", {"workspace": str(ROOT), "tool": tool,
                              "source_hashes": before, "rows": rows})
    print("CPU15_LINT_PASS checks=" + str(len(rows)), flush=True)


def outcome(text, fatal=None, seed=None, configuration=None):
    require(not re.search(r"%Error:|%Fatal:|Assertion failed|CPU15_EXECUTION_TIMEOUT|"
                          r"Segmentation fault|terminate called|WATCHDOG", text),
            "Unexpected native simulation failure or timeout")
    begin_lines = re.findall(r"^CPU15_W1_BEGIN (.+)$", text, re.M)
    require(len(begin_lines) == 1, "Missing unique execution start")
    begin = re.fullmatch(r"seed=([0-9]+) predictor_entries=([0-9]+) threshold=([0-9]+) "
                         r"tracker_entries=([0-9]+) age_width=([0-9]+)", begin_lines[0])
    require(begin is not None, "Malformed execution start")
    if seed is not None or configuration is not None:
        require(seed is not None and configuration is not None, "Incomplete expected run identity")
        require(tuple(map(int, begin.groups())) ==
                (seed, configuration["CPU15_PRED_ENTRIES"], configuration["CPU15_THRESHOLD"],
                 configuration["CPU15_TRACK_ENTRIES"], configuration["CPU15_AGE_W"]),
                "Log belongs to another seed or profile")
    fatal_ids = re.findall(r"^UVM_FATAL\s+[^\n]*?@[^\n]*?\[([^\]]+)\]", text, re.M)
    fatal_records = [line for line in text.splitlines() if line.startswith("UVM_FATAL") and
                     not re.fullmatch(r"UVM_FATAL[ \t]*:[ \t]*[0-9]+[ \t]*", line)]
    require(len(fatal_records) == len(fatal_ids), "Malformed UVM fatal diagnostic")
    require(not re.search(r"^UVM_ERROR[^\n]*\[", text, re.M), "Unexpected UVM error")
    warnings = re.findall(r"^UVM_WARNING ([^\n]+) @ 0: reporter \[([^\]]+)\] ([^\n]*)$", text, re.M)
    warning_records = [line for line in text.splitlines() if line.startswith("UVM_WARNING") and
                       not re.fullmatch(r"UVM_WARNING[ \t]*:[ \t]*[0-9]+[ \t]*", line)]
    require(len(warning_records) == len(warnings) == 2 and
            [warning[1] for warning in warnings] == list(UVM_FRAMEWORK_WARNINGS),
            "Missing expected UVM framework notice or unexpected warning")
    for origin, identifier, message in warnings:
        suffix, expected_message = UVM_FRAMEWORK_WARNINGS[identifier]
        require(origin.endswith(suffix) and message == expected_message, "Changed UVM framework notice")
    for severity, expected in (("WARNING", 2), ("ERROR", 0), ("FATAL", int(bool(fatal)))):
        require(re.findall(r"^UVM_" + severity + r"\s*:\s*([0-9]+)\s*$", text, re.M) == [str(expected)],
                "Missing or inconsistent UVM severity summary: " + severity)
    pass_lines = re.findall(r"^CPU15_W1_PASS (.+)$", text, re.M)
    if fatal:
        require(fatal_ids == [fatal] and not pass_lines, "Wrong or missing checker-negative signature")
        return {"fatal_id": fatal}
    require(not fatal_ids and len(pass_lines) == 1, "Missing unique positive completion or unexpected UVM failure")
    require(re.fullmatch(r"[a-z_]+=[0-9]+(?: [a-z_]+=[0-9]+)*", pass_lines[0]),
            "Malformed positive completion metrics")
    pairs = re.findall(r"([a-z_]+)=([0-9]+)", pass_lines[0])
    result = dict((k, int(v)) for k, v in pairs)
    require(len(result) == len(pairs) and set(result) == {
        "checks", "cycles", "transactions", "allocations", "commits", "predictor_updates",
        "replays", "stale_values", "stale_orders", "linked_updates", "coverage_hit", "coverage_defined"},
        "Missing, duplicate or unexpected completion metric")
    require(result["checks"] > 5000 and result["cycles"] > 500 and result["allocations"] > 50 and
            result["commits"] > 20 and result["predictor_updates"] > 50 and result["replays"] >= 9 and
            result["stale_values"] >= 8 and result["stale_orders"] >= 2 and result["linked_updates"] >= 4,
            "Vacuous positive campaign")
    require(result["transactions"] == result["allocations"] + result["commits"] + result["predictor_updates"] and
            result["coverage_hit"] == result["coverage_defined"] == 172 + int(begin.group(2)),
            "Inconsistent accepted-event or scoreboard-coverage totals")
    return result


def coverage(raw, m, workspace):
    skeleton, counters = cov.factor(raw)
    require(cov.reconstruct(skeleton, counters) == raw, "Native coverage reconstruction mismatch")
    index = cov.functional_index(skeleton, set(m["coverage_sources"]), Path(workspace))
    bins = cov.functional_counts(index, counters)
    return {"raw_sha256": sha_bytes(raw), "raw_bytes": len(raw), "counters": len(counters),
            "skeleton_sha256": sha_bytes(skeleton), "skeleton_bytes": len(skeleton),
            "zero_counters": sum(n == 0 for n in counters), "functional": bins}


def expected_runs(m):
    return [(p + "-seed-" + str(s), p, s, None) for p in m["profiles"] for s in m["seeds"]] + [
        (name, name, 1, row["fatal_id"]) for name, row in m["mutations"].items()]


def tests(m, tool, jobs, selected=None):
    for name, profile, seed, fatal in expected_runs(m):
        if selected and name not in selected and profile not in selected:
            continue
        built = build(m, profile, tool, jobs)
        coverage_path = BUILD / "coverage" / (name + ".dat")
        coverage_path.parent.mkdir(parents=True, exist_ok=True)
        coverage_path.unlink(missing_ok=True)
        command = [str(ROOT / built["binary"]), "+UVM_TESTNAME=" + m["test"], "+SEED=" + str(seed)]
        if not fatal:
            command += ["+verilator+coverage+file+" + str(coverage_path)]
        before = input_hashes(m)
        row = execute(command, BUILD / "logs" / (name + ".log"), 300)
        require(row["returncode"] in ((0, 1, -6) if fatal else (0,)),
                "Unexpected simulator exit: " + name)
        observed = outcome((ROOT / row["log"]).read_text(), fatal, seed, config(m, profile))
        record = {"name": name, "profile": profile, "seed": seed, "fatal_id": fatal,
                  "workspace": str(ROOT), "source_hashes": before,
                  "build_receipt_sha256": sha(BUILD / "builds" / (profile + ".json")),
                  "binary_sha256": built["binary_sha256"], "execution": row,
                  "observations": observed, "coverage": None}
        if not fatal:
            require(coverage_path.is_file(), "Simulator did not write native coverage")
            raw = coverage_path.read_bytes()
            info = coverage(raw, m, str(ROOT))
            target = coverage_path.with_suffix(".dat.gz")
            target.write_bytes(gzip.compress(raw, compresslevel=9, mtime=0))
            require(gzip.decompress(target.read_bytes()) == raw, "Coverage compression changed bytes")
            info.update({"path": rel(target), "sha256": sha(target)})
            record["coverage"] = info
        require(before == input_hashes(m), "Inputs changed during an execution")
        save(BUILD / "receipts" / (name + ".json"), record)
        print("CPU15_RUN_PASS " + name, flush=True)


def file_records(paths, root):
    return {name: {"sha256": sha(safe_path(name, root)), "bytes": safe_path(name, root).stat().st_size}
            for name in sorted(paths)}


def collect(m, root=ROOT):
    hashes = input_hashes(m)
    baseline_count = baseline_check()
    get = lambda name: safe_path(name, root)
    for directory, expected in (("builds", {n + ".json" for n in [*m["profiles"], *m["mutations"]]}),
                                ("receipts", {n + ".json" for n, _, _, _ in expected_runs(m)})):
        present = {p.name for p in get(rel(BUILD / directory)).glob("*.json")}
        require(present == expected, "Missing or extra " + directory + " inventory")
    paths = {rel(BUILD / "lint.json")}
    lint_row = read(get(rel(BUILD / "lint.json")))
    workspace = lint_row["workspace"]
    require(isinstance(workspace, str) and PurePosixPath(workspace).is_absolute() and
            PurePosixPath(workspace).as_posix() == workspace and ".." not in PurePosixPath(workspace).parts,
            "Noncanonical execution workspace")
    require(lint_row["source_hashes"] == hashes, "Stale strict lint source cohort")
    validate_tools(lint_row["tool"], workspace)
    expected_lint = list(lint_commands(m, lint_row["tool"]))
    require(len(lint_row["rows"]) == len(expected_lint) == 6, "Incomplete strict lint campaign")
    for row, (command, log) in zip(lint_row["rows"], expected_lint):
        require(row["command"] == command and row["log"] == log and
                row["returncode"] == 0 and sha(get(row["log"])) == row["log_sha256"],
                "Changed strict lint result")
        require(not re.search(r"%Warning|%Error|%Fatal", get(log).read_text()), "Failed strict lint diagnostic")
        paths.add(row["log"])
    builds = {}
    for name in [*m["profiles"], *m["mutations"]]:
        path = rel(BUILD / "builds" / (name + ".json"))
        row = read(get(path))
        expected_sources, mutation = build_sources(m, name, materialize=False)
        expected_hashes = {p: sha(ROOT / p) for p in expected_sources if not mutation or p != mutation["variant"]}
        if mutation:
            require(sha(get(mutation["variant"])) == mutation["variant_sha256"], "Changed real RTL mutant")
            expected_hashes[mutation["variant"]] = mutation["variant_sha256"]
            paths.add(mutation["variant"])
        require(row["name"] == name and row["identity"]["sources"] == expected_hashes and
                row["identity"]["configuration"] == config(m, name) and
                row["identity"]["mutation"] == mutation, "Stale or substituted build: " + name)
        require(row["workspace"] == workspace and type(row["jobs"]) is int and 1 <= row["jobs"] <= 4,
                "Mixed build workspace or invalid worker count")
        require(row["identity"]["tool"] == lint_row["tool"], "Mixed compiler/UVM tool cohort")
        binary = rel(BUILD / "obj" / name / "cpu15_wave1")
        require(row["binary"] == binary and sha(get(binary)) == row["binary_sha256"] and
                get(binary).read_bytes()[:4] == b"\x7fELF", "Changed or substituted actual native binary")
        paths.add(binary)
        generate, link = commands(m, name, row["identity"]["tool"], row["workspace"], row["jobs"])
        require(row["identity"]["generate"] == generate and row["identity"]["link"] == link,
                "Changed build recipe")
        for key, command in (("generate", generate), ("link", link)):
            entry = row[key]
            log = rel(BUILD / "build-logs" / (name + "-" + key + ".log"))
            require(entry["command"] == command and entry["log"] == log and entry["returncode"] == 0 and
                    sha(get(entry["log"])) == entry["log_sha256"], "Changed compiler command/log")
            require(not re.search(r"%Error:|%Fatal:|CPU15_EXECUTION_TIMEOUT", get(log).read_text()),
                    "Failed native build diagnostic")
            paths.add(entry["log"])
        paths.add(path)
        builds[name] = row
    unions = {p: {"ordinary": {}, "ignore": {}, "illegal": {}} for p in m["profiles"]}
    skeletons = {}
    counts = {"positive": 0, "negative": 0, "checks": 0, "cycles": 0, "transactions": 0,
              "native_databases": 0, "native_counters": 0, "native_raw_bytes": 0}
    for name, profile, seed, fatal in expected_runs(m):
        path = rel(BUILD / "receipts" / (name + ".json"))
        row = read(get(path))
        require((row["name"], row["profile"], row["seed"], row["fatal_id"]) ==
                (name, profile, seed, fatal) and row["source_hashes"] == hashes and
                row["workspace"] == workspace,
                "Changed execution identity/source: " + name)
        build_path = rel(BUILD / "builds" / (profile + ".json"))
        require(row["build_receipt_sha256"] == sha(get(build_path)) and
                row["binary_sha256"] == builds[profile]["binary_sha256"], "Wrong native binary")
        command = [str(Path(row["workspace"]) / builds[profile]["binary"]),
                   "+UVM_TESTNAME=" + m["test"], "+SEED=" + str(seed)]
        if not fatal:
            command += ["+verilator+coverage+file+" + str(Path(row["workspace"]) /
                        "build/cpu15-wave1/coverage" / (name + ".dat"))]
        entry = row["execution"]
        require(entry["command"] == command and
                entry["log"] == rel(BUILD / "logs" / (name + ".log")) and
                entry["returncode"] in ((0, 1, -6) if fatal else (0,)),
                "Changed actual run command/exit")
        require(sha(get(entry["log"])) == entry["log_sha256"], "Changed simulation log")
        require(outcome(get(entry["log"]).read_text(), fatal, seed, config(m, profile)) == row["observations"],
                "Changed checker result")
        paths.update((path, entry["log"]))
        if fatal:
            require(row["coverage"] is None, "Negative execution contributed coverage")
            counts["negative"] += 1
        else:
            info = row["coverage"]
            require(info["path"] == rel(BUILD / "coverage" / (name + ".dat.gz")) and
                    sha(get(info["path"])) == info["sha256"], "Changed or substituted native coverage file")
            actual = coverage(gzip.decompress(get(info["path"]).read_bytes()), m, row["workspace"])
            require(actual == {k: v for k, v in info.items() if k not in ("path", "sha256")},
                    "Changed raw coverage/counters")
            skeleton = (info["skeleton_sha256"], info["skeleton_bytes"], info["counters"])
            require(profile not in skeletons or skeletons[profile] == skeleton,
                    "Native counter inventory changed between same-binary seeds")
            skeletons[profile] = skeleton
            counts["positive"] += 1
            for k in ("checks", "cycles", "transactions"):
                counts[k] += row["observations"][k]
            counts["native_databases"] += 1
            counts["native_counters"] += info["counters"]
            counts["native_raw_bytes"] += info["raw_bytes"]
            for kind, bins in info["functional"].items():
                old = unions[profile][kind]
                require(not old or old.keys() == bins.keys(), "Native functional inventory changed between seeds")
                for bin_name, value in bins.items():
                    old[bin_name] = old.get(bin_name, 0) + value
            paths.add(info["path"])
    functional = {}
    for profile, bins in unions.items():
        ordinary = bins["ordinary"]
        require(len(ordinary) == m["profiles"][profile]["ordinary_bins"], "Changed declared native bin count: " + profile)
        require(len(bins["illegal"]) == 14, "Changed declared illegal-bin inventory: " + profile)
        unhit = [k for k, v in ordinary.items() if v == 0]
        require(not unhit and not any(bins["illegal"].values()), "Unclosed functional coverage: " + repr(unhit))
        functional[profile] = {"ordinary_defined": len(ordinary), "ordinary_hit": len(ordinary),
                               "illegal_defined": len(bins["illegal"]), "illegal_hits": 0,
                               "ignored_defined": len(bins["ignore"]), "bins": bins}
    require(counts["positive"] == 6 and counts["negative"] == 3, "Incomplete execution inventory")
    return {"schema_version": 1, "cpu": 15, "wave": 1, "status": "pass",
            "scope": m["scope"], "stage_graduation": "open", "verification_closure": "not_claimed",
            "source_hashes": hashes, "qualified_cpu14_inputs_preserved": baseline_count,
            "counts": counts, "functional_coverage": functional, "builds": len(builds),
            "strict_lint_checks": 6, "artifacts": file_records(paths, root)}


def publish(m):
    record = collect(m)
    formal = execute([sys.executable, str(FORMAL / "run.py"), "validate"],
                     BUILD / "formal-validation.log", 600)
    require(formal["returncode"] == 0, "Formal archive validation failed")
    require((FORMAL / "evidence.json").is_file() and (FORMAL / "evidence-run.zip").is_file(),
            "Missing accepted formal evidence")
    record["formal"] = {"certificate_sha256": sha(FORMAL / "evidence.json"),
                        "archive_sha256": sha(FORMAL / "evidence-run.zip"),
                        "summary": read(FORMAL / "evidence.json")}
    paths = set(record["artifacts"])
    paths.update((rel(FORMAL / "evidence.json"), rel(FORMAL / "evidence-run.zip")))
    record["artifacts"] = file_records(paths, ROOT)
    ARCHIVE.parent.mkdir(parents=True, exist_ok=True)
    candidate = ARCHIVE.with_suffix(".tmp.zip")
    with zipfile.ZipFile(candidate, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name in sorted(paths):
            z.write(ROOT / name, name)
    require(candidate.stat().st_size < 100 * 1024 * 1024, "Wave archive exceeds publication bound")
    with zipfile.ZipFile(candidate) as z:
        require(set(z.namelist()) == paths and len(z.namelist()) == len(paths), "Archive inventory mismatch")
        for name, expected in record["artifacts"].items():
            data = z.read(name)
            require(len(data) == expected["bytes"] and sha_bytes(data) == expected["sha256"], "Archive changed bytes")
    candidate.replace(ARCHIVE)
    record["archive"] = {"path": rel(ARCHIVE), "sha256": sha(ARCHIVE), "bytes": ARCHIVE.stat().st_size}
    save(EVIDENCE, record)
    validate(m)
    print("CPU15_WAVE1_PASS " + json.dumps(record["counts"], sort_keys=True), flush=True)


def validate(m):
    record = read(EVIDENCE)
    require(record["source_hashes"] == input_hashes(m) and record["cpu"] == 15 and
            record["wave"] == 1 and record["status"] == "pass" and
            record["stage_graduation"] == "open" and record["verification_closure"] == "not_claimed",
            "Stale or overstated wave certificate")
    require(record["archive"] == {"path": rel(ARCHIVE), "sha256": sha(ARCHIVE),
                                  "bytes": ARCHIVE.stat().st_size}, "Changed evidence archive")
    require(sha(FORMAL / "evidence.json") == record["formal"]["certificate_sha256"] and
            sha(FORMAL / "evidence-run.zip") == record["formal"]["archive_sha256"] and
            read(FORMAL / "evidence.json") == record["formal"]["summary"],
            "Loose formal outputs differ from the qualified embedded contribution")
    with tempfile.TemporaryDirectory(prefix="cpu15-wave1-audit-") as tmp:
        temp = Path(tmp)
        with zipfile.ZipFile(ARCHIVE) as z:
            names = z.namelist()
            require(len(names) == len(set(names)) and set(names) == set(record["artifacts"]),
                    "Unexpected archive member inventory")
            for entry in z.infolist():
                name = entry.filename
                destination = safe_path(name, temp)
                mode = (entry.external_attr >> 16) & 0o170000
                require(not entry.is_dir() and mode in (0, 0o100000) and not entry.flag_bits & 1,
                        "Nonregular or encrypted artifact")
                data = z.read(entry)
                expected = record["artifacts"][name]
                require(len(data) == expected["bytes"] and sha_bytes(data) == expected["sha256"],
                        "Changed archived member")
                destination.parent.mkdir(parents=True, exist_ok=True)
                destination.write_bytes(data)
        actual = collect(m, temp)
        require(set(record) == set(actual) | {"archive", "formal"}, "Unexpected certificate claim")
        expected_members = set(actual["artifacts"]) | {
            rel(FORMAL / "evidence.json"), rel(FORMAL / "evidence-run.zip")}
        require(set(record["artifacts"]) == expected_members, "Unexpected qualified artifact")
        for key in actual:
            if key == "artifacts":
                require(all(record["artifacts"].get(k) == v for k, v in actual[key].items()),
                        "Changed revalidated artifact inventory")
            else:
                require(record[key] == actual[key], "Changed recomputed certificate field: " + key)
        require(sha(temp / rel(FORMAL / "evidence.json")) == record["formal"]["certificate_sha256"] and
                sha(temp / rel(FORMAL / "evidence-run.zip")) == record["formal"]["archive_sha256"] and
                read(temp / rel(FORMAL / "evidence.json")) == record["formal"]["summary"],
                "Changed formal contribution")
        formal_spec = importlib.util.spec_from_file_location("cpu15_formal_wave1", FORMAL / "run.py")
        formal_module = importlib.util.module_from_spec(formal_spec)
        sys.modules[formal_spec.name] = formal_module
        formal_spec.loader.exec_module(formal_module)
        formal_module.validate(certificate_path=temp / rel(FORMAL / "evidence.json"),
                               archive_path=temp / rel(FORMAL / "evidence-run.zip"),
                               source_root=ROOT)
    print("CPU15_WAVE1_ARCHIVE_PASS positive=6 negative=3 stage_graduation=open", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("lint", "test", "run", "publish", "validate"))
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--only", action="append")
    parser.add_argument("--publish", action="store_true")
    args = parser.parse_args()
    require(1 <= args.jobs <= 4, "Compiler workers must be in [1,4]")
    m = manifest()
    if args.action == "validate":
        validate(m)
        return
    if args.action == "publish":
        publish(m)
        return
    tool = tools()
    baseline_check()
    if args.action in ("lint", "run"):
        lint(m, tool)
    if args.action in ("test", "run"):
        tests(m, tool, args.jobs, args.only)
    if args.action == "run":
        require(not args.only, "A selected execution subset cannot qualify the complete wave")
        result = execute([sys.executable, str(FORMAL / "run.py"), "run"],
                         BUILD / "formal-run.log", 1800)
        require(result["returncode"] == 0, "Actual-RTL formal campaign failed")
        if args.publish:
            publish(m)
        else:
            collect(m)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, zipfile.BadZipFile) as exc:
        print("CPU15_WAVE1_REJECT " + str(exc), file=sys.stderr)
        sys.exit(1)

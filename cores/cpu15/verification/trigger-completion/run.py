#!/usr/bin/env python3
"""Execute and revalidate the integrated CPU15 trigger-return state matrix."""
from __future__ import annotations
import argparse
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[4]
BASE = Path(__file__).resolve().parent
BUILD = ROOT / "build/cpu15-trigger-completion"
MANIFEST = BASE / "sources.json"
CERTIFICATE = BASE / "evidence.json"
ARCHIVE = BASE / "evidence-run.zip"
LOAD_SHA = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()

def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    sys.modules[name] = value
    spec.loader.exec_module(value)
    return value

adapter = module("cpu15_trigger_adapter", BASE / "prepare.py")
previous = module("cpu15_trigger_previous", BASE.parent / "wave3/run.py")
inherited = previous.inherited
prior, native = previous.prior, previous.native
require, sha, read, save = prior.require, prior.sha, prior.read, prior.save
safe, rel, digest = prior.safe_path, prior.rel, prior.sha_bytes
execute = native.execute
LOADED_HELPERS = {Path(value.__file__): sha(Path(value.__file__)) for value in (previous, prior, native, inherited)}
PREVIOUS_OUTPUTS = tuple(rel(path) for path in (
    previous.CERTIFICATE, previous.ARCHIVE))
HEALTHY_BUILDS = {"core-4", "core-6"}
NEGATIVE_BUILDS = {"checkpoint-restore"}
LINT_CONFIGURATIONS = {"core-4", "core-6"}
SCOPE = "integrated_trigger_return_state_matrix"

def manifest():
    result = read(MANIFEST)
    require(result["schema_version"] == 1 and result["cpu"] == 15 and result["wave"] == 5,
            "Wrong architectural-runahead manifest")
    require(result["stage_graduation"] == "open" and result["verification_closure"] == "not_claimed",
            "A partial implementation wave cannot graduate CPU15")
    require(result["scope"] == SCOPE, "Changed scoped integration claim")
    healthy, negative = HEALTHY_BUILDS, NEGATIVE_BUILDS
    require(set(result["builds"]) == healthy | negative and result["lint"], "Incomplete campaign builds")
    expected_runs = {(name, seed) for name in healthy for seed in (1, 42)} | {(name, 1) for name in negative}
    require(len(result["runs"]) == len(expected_runs) and
            {(row["build"], row["seed"]) for row in result["runs"]} == expected_runs,
            "Incomplete campaign execution inventory")
    expected_lint = LINT_CONFIGURATIONS
    require(len(result["lint"]) == len(expected_lint) and
            {row["name"] for row in result["lint"]} == expected_lint and
            not any(row.get("waivers") for row in result["lint"]), "Incomplete or waived production lint campaign")
    names = [r["name"] for r in result["runs"]]
    require(len(names) == len(set(names)), "Duplicate run identity")
    for name, entry in result["builds"].items():
        require(re.fullmatch(r"[a-z0-9_-]+", name), "Invalid build name")
        if "mutation" in entry:
            require(name in negative, "Unexpected mutation build")
            require(entry["base"] in result["builds"] and
                    "mutation" not in result["builds"][entry["base"]], "Invalid mutation base")
            require(isinstance(entry["mutation"]["old"], str) and entry["mutation"]["old"] and
                    isinstance(entry["mutation"]["new"], str) and
                    entry["mutation"]["old"] != entry["mutation"]["new"], "Mutation is a no-op")
        else:
            require(name in healthy and entry["coverage"]["ordinary"] > 0 and entry["coverage"]["illegal"] > 0,
                    "Empty positive functional coverage inventory")
            require(entry["sources"] and len(entry["sources"]) == len(set(entry["sources"])), "Invalid source order")
            require(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", entry["top"]), "Invalid top")
    for row in result["runs"]:
        require(re.fullmatch(r"[a-z0-9_-]+", row["name"]) and row["build"] in result["builds"]
                and type(row["seed"]) is int and row["seed"] > 0, "Invalid run")
        require(bool(row.get("fatal_id")) == ("mutation" in result["builds"][row["build"]]),
                "Every negative must execute a declared real RTL mutation")
        if row.get("fatal_id"):
            require(row["fatal_id"] == result["builds"][row["build"]]["mutation"]["fatal_id"],
                    "Negative checker differs from the declared real RTL mutation")
    functional_inventory(result)
    return result

def configuration(m, name):
    row = m["builds"][name]
    return m["builds"][row["base"]] if "mutation" in row else row

def functional_inventory(m):
    inventory = read(safe(m["functional_inventory"]))
    require(inventory["schema_version"] == 1 and inventory["cpu"] == 15 and inventory["wave"] == 5,
            "Wrong functional identity inventory")
    healthy = {name for name, row in m["builds"].items() if "mutation" not in row}
    require(set(inventory["builds"]) == healthy, "Incomplete functional identity inventory")
    for name, bins in inventory["builds"].items():
        config = configuration(m, name)
        require(set(bins) == {"ordinary", "ignore", "illegal"}, "Invalid functional identity classes")
        for kind, names in bins.items():
            count = config["coverage"].get("ignored" if kind == "ignore" else kind, 0)
            require(names == sorted(set(names)) and len(names) == count and
                    all(key.split("::", 1)[0] in config["coverage_sources"] for key in names),
                    "Changed declared functional identity set: " + name)
    return inventory["builds"]

def check_functional_inventory(m, name, observed):
    require({kind: sorted(bins) for kind, bins in observed.items()} == functional_inventory(m)[name],
            "Changed native functional-bin identities: " + name)

def previous_qualification(root=ROOT):
    get = lambda name: safe(name, root)
    return {"outputs": {name: {"sha256": sha(get(name)), "bytes": get(name).stat().st_size}
                        for name in PREVIOUS_OUTPUTS},
            "source_hashes": read(get(rel(previous.CERTIFICATE)))["source_hashes"],
            "scope": "preserved_wave_three_evidence_not_new_core_proofs"}


def check_previous_companions(record, root=ROOT):
    require(record["previous_qualification"] == previous_qualification(root),
            "Previous qualification companions changed")


def source_hashes(m):
    require(sha(Path(__file__)) == LOAD_SHA and read(MANIFEST) == m, "Runner or manifest changed in memory")
    require(all(sha(path) == expected for path, expected in LOADED_HELPERS.items()),
            "A loaded qualification helper changed in memory")
    try:
        inherited.validate()
    except AssertionError as exc:
        raise ValueError("Inherited checker transformation changed") from exc
    adapter.validate()
    preserved = previous.source_hashes(previous.manifest())
    require(preserved == read(previous.CERTIFICATE)["source_hashes"], "Qualified wave-three sources changed")
    names = set(preserved) | {rel(MANIFEST), rel(Path(__file__)), *PREVIOUS_OUTPUTS}
    names.add(m["functional_inventory"])
    names.update(m["evidence_inputs"])
    compiled = set()
    for name in m["builds"]:
        compiled.update(configuration(m, name)["sources"])
    names.update(compiled)
    for row in m["lint"]:
        names.update(row["sources"])
    production = {rel(p) for p in (ROOT / "cores/cpu15/rtl/runahead_integrated").rglob("*.sv")}
    require(production and production <= compiled, "Undeclared architectural-runahead production SystemVerilog")
    return {name: sha(safe(name)) for name in sorted(names)}

def build_sources(m, name, materialize=False):
    entry = m["builds"][name]
    sources = configuration(m, name)["sources"].copy()
    mutation = None
    if "mutation" in entry:
        requested = entry["mutation"]
        original = safe(requested["source"]).read_text()
        require(requested["source"] in sources and original.count(requested["old"]) == 1,
                "Mutation must replace exactly one actual compiled RTL expression")
        changed = original.replace(requested["old"], requested["new"])
        require(changed != original, "Mutation is a no-op")
        target = BUILD / "variants" / name / Path(requested["source"]).name
        mutation = {**requested, "original_sha256": sha(safe(requested["source"])),
                    "variant": rel(target), "variant_sha256": digest(changed.encode())}
        sources[sources.index(requested["source"])] = rel(target)
        if materialize:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(changed)
    return sources, mutation

def commands(m, name, tool, workspace, jobs):
    config = configuration(m, name)
    sources, _ = build_sources(m, name)
    directory = Path(workspace) / "build/cpu15-trigger-completion/obj" / name
    parameters = ["-G" + k + "=" + str(v) for k, v in sorted(config.get("parameters", {}).items())]
    generate = [str(Path(workspace) / ".tools/python/verilator/bin/verilator"),
                "--cc", "--exe", "--main", "--timing", "--assert", "--coverage-user",
                "--output-split-cfuncs", "500", "--unroll-count", "4",
                "--output-groups", "16", "--output-groups-size", "8388608",
                "-Wall", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM", "-Wno-PINCONNECTEMPTY",
                *parameters, *sources, "--top-module", config["top"], "--Mdir", str(directory), "-o", "cpu15_trigger"]
    link = ["make", "-C", str(directory), "-f", "V" + config["top"] + ".mk", "-j", str(jobs),
            "CXX=" + tool["host_compiler_path"], "LINK=" + tool["host_compiler_path"],
            "OPT_FAST=-O0", "OPT_SLOW=-O0", "CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384"]
    return generate, link

def build(m, name, tool, jobs):
    sources, mutation = build_sources(m, name, True)
    generate, link = commands(m, name, tool, str(ROOT), jobs)
    identity = {"sources": {p: sha(safe(p)) for p in sources}, "source_order": sources,
                "tool": tool, "configuration": configuration(m, name), "mutation": mutation,
                "generate": generate, "link": link}
    path = BUILD / "builds" / (name + ".json")
    binary = BUILD / "obj" / name / "cpu15_trigger"
    if path.is_file() and binary.is_file():
        old = read(path)
        if old.get("identity") == identity and old.get("binary_sha256") == sha(binary) and all(
                old[k]["exit_code"] == 0 and not old[k]["timed_out"] and
                sha(safe(old[k]["log"])) == old[k]["log_sha256"] for k in ("generate", "link")):
            print("CPU15_TRIGGER_BUILD_CURRENT " + name, flush=True)
            return old
    if binary.parent.exists():
        shutil.rmtree(binary.parent)
    binary.parent.mkdir(parents=True)
    print("CPU15_TRIGGER_BUILD " + name, flush=True)
    generation = execute(generate, BUILD / "build-logs" / (name + "-generate.log"), 900)
    require(generation["exit_code"] == 0 and not generation["timed_out"], "Verilator failed: " + generation["log"])
    linked = execute(link, BUILD / "build-logs" / (name + "-link.log"), 3600)
    require(linked["exit_code"] == 0 and not linked["timed_out"] and binary.is_file(), "C++ build failed: " + linked["log"])
    require(identity["sources"] == {p: sha(safe(p)) for p in sources}, "Compiled inputs changed during build")
    require(prior.tools() == tool, "Compiler/runtime files changed during build")
    row = {"name": name, "workspace": str(ROOT), "jobs": jobs, "identity": identity,
           "binary": rel(binary), "binary_sha256": sha(binary), "generate": generation, "link": linked}
    save(path, row)
    return row

def integer_fields(line, marker):
    require(line.startswith(marker + " "), "Missing result envelope")
    fields = line[len(marker) + 1:].split()
    require(fields and all(re.fullmatch(r"[a-z][a-z0-9_]*=[0-9]+", x) for x in fields), "Malformed result metrics")
    result = {k: int(v) for k, v in (x.split("=") for x in fields)}
    require(len(result) == len(fields), "Duplicate result metric")
    return result

def case_outcomes(lines, config, observed, begin_line, pass_line):
    contract = config.get("case_contract")
    if contract is None:
        return
    records = [(i, integer_fields(line, "CPU15_TRIGGER_CASE")) for i, line in enumerate(lines)
               if line.startswith("CPU15_TRIGGER_CASE ")]
    require(len(records) == observed["cases"] == 16, "Missing or extra trigger case record")
    fields = {"case", "records", "cycles", "entries", "restores", "pseudo", "fetches", "prefetches",
              "physical_reads", "stores", "reordered", "trigger_latency"}
    for case_id, (position, row) in enumerate(records):
        require(begin_line < position < pass_line and set(row) == fields and row["case"] == case_id,
                "Changed trigger case order or fields")
        require(row["records"] == 61 and row["stores"] == 11 and row["cycles"] > 0 and
                row["physical_reads"] > 0 and row["trigger_latency"] > 0 and
                row["entries"] == row["restores"] == int(case_id >= 2), "Vacuous trigger case")
    for local, total in {"records": "architectural_records", "cycles": "cycles", "entries": "entries",
                         "restores": "restores", "pseudo": "pseudo", "fetches": "fetch_admissions",
                         "prefetches": "prefetch_admissions", "physical_reads": "physical_reads",
                         "stores": "physical_writes"}.items():
        require(sum(row[local] for _, row in records) == observed[total], "Trigger case totals disagree: " + total)
    matrix = [(i, integer_fields(line, "CPU15_TRIGGER_MATRIX")) for i, line in enumerate(lines)
              if line.startswith("CPU15_TRIGGER_MATRIX ")]
    require(len(matrix) == 8, "Missing or extra trigger-state matrix record")
    matrix_fields = {"case", "mode", "target", "physical_state", "notification_state", "physical_cycle",
                     "notification_cycle", "wait_start", "pseudo", "prefetches"}
    for index, (position, row) in enumerate(matrix):
        state, mode = index % 4 + 1, index // 4
        require(begin_line < position < pass_line and set(row) == matrix_fields and
                row["case"] == index + 8 and row["mode"] == mode and
                row["target"] == row["physical_state"] == state, "Changed trigger-state observation")
        require(row["physical_cycle"] > row["wait_start"] > 0 and
                (mode == 0 or row["physical_cycle"] >= row["wait_start"] + 8), "Missing buffered-response delay")
        require(row["notification_state"] == (0 if state == 4 else state) and
                row["notification_cycle"] == (0 if state == 4 else row["physical_cycle"] + 1),
                "Changed physical/notification ordering")
        require(row["pseudo"] == records[index + 8][1]["pseudo"] and
                row["prefetches"] == records[index + 8][1]["prefetches"], "Changed trigger matrix totals")

def outcome(text, row, config):
    lines = text.splitlines()
    begin = [line for line in lines if line.startswith(config["begin"] + " ")]
    require(len(begin) == 1 and integer_fields(begin[0], config["begin"]) ==
            {"seed": row["seed"], **config.get("begin_fields", {})}, "Wrong or duplicate execution identity")
    require(not re.search(r"Segmentation fault|CPU15_EXECUTION_TIMEOUT|TIMEOUT|%Warning|AddressSanitizer|runtime error:", text),
            "Unexpected runtime diagnostic")
    fatal = row.get("fatal_id")
    passes = [line for line in lines if re.search(r"\bCPU15_[A-Z0-9_]+_PASS\b", line)]
    errors = [line for line in lines if re.search(r"%Error:|%Fatal:", line)]
    if fatal:
        require(not passes, "Negative execution printed a positive completion")
        pattern = (r"^\[([0-9]+)\] %Fatal: ([^:\n]+):([0-9]+): Assertion failed in [^:\n]+: " +
                   re.escape(fatal) + r"(?: .*)?$")
        primary = [re.fullmatch(pattern, line) for line in errors]
        primary = [p for p in primary if p]
        require(len(primary) == 1 and text.count(fatal) == 1, "Missing or ambiguous exact independent checker")
        found = primary[0]
        matches = [source for source in config["checker_sources"]
                   if found.group(2) in (source, Path(source).name)]
        require(len(matches) == 1, "Failure came from an ambiguous or different checker source")
        stop = "%Error: " + matches[0] + ":" + found.group(3) + ": Verilog $stop"
        require(errors == [found.group(0), stop],
                "Additional unrelated native failure")
        require(lines.index(begin[0]) < lines.index(found.group(0)), "Failure preceded the actual run")
        return {"fatal_id": fatal, "tick": int(found.group(1)), "checker_source": matches[0],
                "checker_line": int(found.group(3))}
    require(not errors and not re.search(r"Assertion failed|\bFATAL\b|Aborting", text), "Positive execution failed")
    require(len(passes) == 1 and passes[0].startswith(config["pass"] + " "), "Missing or duplicate positive result")
    observed = integer_fields(passes[0], config["pass"])
    require(set(observed) == set(config["metrics"]), "Missing or unexpected result metric")
    if "seed" in observed:
        require(observed["seed"] == row["seed"], "Completion came from another seed")
    if "coverage_hit" in observed and "coverage_defined" in observed:
        require(observed["coverage_hit"] == observed["coverage_defined"] > 0,
                "Unclosed or empty independent observation coverage")
    require(lines.index(begin[0]) < lines.index(passes[0]), "Completion precedes execution identity")
    for key, value in config.get("exact", {}).items():
        require(observed[key] == value, "Wrong exact observation: " + key)
    for key, value in config.get("minimum", {}).items():
        require(observed[key] >= value, "Vacuous execution: " + key)
    case_outcomes(lines, config, observed, lines.index(begin[0]), lines.index(passes[0]))
    return observed

def run_command(row, binary, workspace, coverage_path):
    command = [str(Path(workspace) / binary), "+SEED=" + str(row["seed"]), *row.get("arguments", [])]
    if not row.get("fatal_id"):
        command.append("+verilator+coverage+file+" + str(Path(workspace) / coverage_path))
    return command

def tests(m, jobs, selected=None):
    tool = prior.tools()
    for row in m["runs"]:
        name = row["name"]
        if selected and name not in selected and row["build"] not in selected:
            continue
        built = build(m, row["build"], tool, jobs)
        cov_path = BUILD / "coverage" / (name + ".dat")
        cov_path.parent.mkdir(parents=True, exist_ok=True)
        cov_path.unlink(missing_ok=True)
        command = run_command(row, built["binary"], str(ROOT), rel(cov_path))
        before = source_hashes(m)
        execution = execute(command, BUILD / "logs" / (name + ".log"), 600)
        require(not execution["timed_out"] and execution["exit_code"] in ((1, -6) if row.get("fatal_id") else (0,)),
                "Unexpected native exit: " + name)
        config = configuration(m, row["build"])
        observed = outcome(safe(execution["log"]).read_text(), row, config)
        record = {"run": row, "workspace": str(ROOT), "source_hashes": before,
                  "build_receipt_sha256": sha(BUILD / "builds" / (row["build"] + ".json")),
                  "binary_sha256": built["binary_sha256"], "execution": execution,
                  "observations": observed, "coverage": None}
        if not row.get("fatal_id"):
            require(cov_path.is_file(), "No actual native coverage database")
            raw = cov_path.read_bytes()
            info = prior.coverage(raw, config, str(ROOT))
            check_functional_inventory(m, row["build"], info["functional"])
            target = cov_path.with_suffix(".dat.gz")
            target.write_bytes(gzip.compress(raw, compresslevel=9, mtime=0))
            require(gzip.decompress(target.read_bytes()) == raw, "Lossy native coverage")
            info.update({"path": rel(target), "sha256": sha(target)})
            record["coverage"] = info
        require(source_hashes(m) == before, "Inputs changed during native execution")
        save(BUILD / "receipts" / (name + ".json"), record)
        print("CPU15_TRIGGER_RUN_PASS " + name, flush=True)

def lint_command(row, tool):
    return [tool["compiler"], "--lint-only", "--assert", "-Wall",
            *["-Wno-" + name for name in row.get("waivers", [])],
            *["-G" + key + "=" + str(value) for key, value in sorted(row.get("parameters", {}).items())],
            *row["sources"], "--top-module", row["top"]]

def lint(m):
    tool = prior.tools()
    before = source_hashes(m)
    rows = []
    for spec in m["lint"]:
        record = execute(lint_command(spec, tool), BUILD / "lint" / (spec["name"] + ".log"), 600)
        require(record["exit_code"] == 0 and not record["timed_out"] and
                not re.search(r"%Warning|%Error|%Fatal", safe(record["log"]).read_text()), "RTL lint failed: " + spec["name"])
        rows.append(record)
    require(before == source_hashes(m) and prior.tools() == tool, "Lint inputs changed")
    save(BUILD / "lint.json", {"source_hashes": before, "workspace": str(ROOT), "tool": tool, "rows": rows})
    print("CPU15_TRIGGER_LINT_PASS checks=" + str(len(rows)), flush=True)

def collect(m, root=ROOT):
    current = source_hashes(m)
    baseline = prior.baseline_check()
    get = lambda name: safe(name, root)
    expected_builds = set(m["builds"])
    expected_runs = {r["name"] for r in m["runs"]}
    for directory, expected in (("builds", expected_builds), ("receipts", expected_runs)):
        require({p.stem for p in get(rel(BUILD / directory)).glob("*.json")} == expected,
                "Missing or extra " + directory)
    lint_path = rel(BUILD / "lint.json")
    proof = read(get(lint_path))
    workspace, tool = proof["workspace"], proof["tool"]
    require(isinstance(workspace, str) and PurePosixPath(workspace).is_absolute() and
            PurePosixPath(workspace).as_posix() == workspace and ".." not in PurePosixPath(workspace).parts,
            "Invalid execution workspace")
    prior.validate_tools(tool, workspace)
    require(proof["source_hashes"] == current and len(proof["rows"]) == len(m["lint"]), "Stale or incomplete lint")
    paths = {lint_path}
    for observed, declared in zip(proof["rows"], m["lint"]):
        path = rel(BUILD / "lint" / (declared["name"] + ".log"))
        require(observed["command"] == lint_command(declared, tool) and observed["log"] == path and
                observed["exit_code"] == 0 and not observed["timed_out"] and
                observed["log_sha256"] == sha(get(path)) and
                not re.search(r"%Warning|%Error|%Fatal", get(path).read_text()), "Altered lint result")
        paths.add(path)
    builds = {}
    for name in m["builds"]:
        path = rel(BUILD / "builds" / (name + ".json"))
        row = read(get(path))
        sources, mutation = build_sources(m, name)
        actual_hashes = {}
        for source in sources:
            actual_hashes[source] = sha(get(source)) if mutation and source == mutation["variant"] else sha(safe(source))
        if mutation:
            require(actual_hashes[mutation["variant"]] == mutation["variant_sha256"], "Altered real RTL mutant")
            paths.add(mutation["variant"])
        require(row["workspace"] == workspace and type(row["jobs"]) is int and 1 <= row["jobs"] <= 2,
                "Mixed workspace or invalid compiler worker count")
        generate, link = commands(m, name, tool, workspace, row["jobs"])
        require(row["name"] == name and row["identity"] == {
            "sources": actual_hashes, "source_order": sources, "tool": tool,
            "configuration": configuration(m, name), "mutation": mutation, "generate": generate, "link": link},
            "Changed build configuration, sources, tool or recipe")
        binary = rel(BUILD / "obj" / name / "cpu15_trigger")
        require(row["binary"] == binary and row["binary_sha256"] == sha(get(binary)) and
                get(binary).read_bytes()[:4] == b"\x7fELF", "Missing or substituted actual binary")
        paths.update((path, binary))
        for key, command in (("generate", generate), ("link", link)):
            log = rel(BUILD / "build-logs" / (name + "-" + key + ".log"))
            receipt = row[key]
            require(receipt["command"] == command and receipt["log"] == log and
                    receipt["exit_code"] == 0 and not receipt["timed_out"] and
                    receipt["log_sha256"] == sha(get(log)) and
                    not re.search(r"%Error|%Fatal|CPU15_EXECUTION_TIMEOUT", get(log).read_text()), "Changed compiler result")
            paths.add(log)
        builds[name] = row
    totals = {"positive": 0, "negative": 0, "native_databases": 0, "native_counters": 0, "native_raw_bytes": 0}
    observations, unions, skeletons = {}, {}, {}
    for spec in m["runs"]:
        name, group = spec["name"], spec["build"]
        path = rel(BUILD / "receipts" / (name + ".json"))
        row = read(get(path))
        require(row["run"] == spec and row["workspace"] == workspace and row["source_hashes"] == current,
                "Changed run identity/source")
        require(row["build_receipt_sha256"] == sha(get(rel(BUILD / "builds" / (group + ".json")))) and
                row["binary_sha256"] == builds[group]["binary_sha256"], "Run uses a different build")
        execution = row["execution"]
        log = rel(BUILD / "logs" / (name + ".log"))
        cov_path = rel(BUILD / "coverage" / (name + ".dat"))
        require(execution["command"] == run_command(spec, builds[group]["binary"], workspace, cov_path) and
                execution["log"] == log and execution["exit_code"] in ((1, -6) if spec.get("fatal_id") else (0,)) and
                not execution["timed_out"] and execution["log_sha256"] == sha(get(log)), "Changed native invocation/result")
        config = configuration(m, group)
        expected = outcome(get(log).read_text(), spec, config)
        require(row["observations"] == expected, "Altered independently observed outcome")
        observations[name] = expected
        paths.update((path, log))
        if spec.get("fatal_id"):
            require(row["coverage"] is None, "Negative execution earned functional coverage")
            totals["negative"] += 1
        else:
            info = row["coverage"]
            require(info["path"] == cov_path + ".gz" and info["sha256"] == sha(get(info["path"])), "Altered coverage path/bytes")
            actual = prior.coverage(gzip.decompress(get(info["path"]).read_bytes()), config, workspace)
            check_functional_inventory(m, group, actual["functional"])
            require(actual == {k: v for k, v in info.items() if k not in ("path", "sha256")}, "Altered native counters")
            skeleton = (info["skeleton_sha256"], info["skeleton_bytes"], info["counters"])
            require(group not in skeletons or skeletons[group] == skeleton, "Same binary changed its counter inventory")
            skeletons[group] = skeleton
            union = unions.setdefault(group, {"ordinary": {}, "ignore": {}, "illegal": {}})
            for kind, bins in info["functional"].items():
                require(not union[kind] or union[kind].keys() == bins.keys(), "Changed functional inventory")
                for key, value in bins.items():
                    union[kind][key] = union[kind].get(key, 0) + value
            totals["positive"] += 1
            totals["native_databases"] += 1
            totals["native_counters"] += info["counters"]
            totals["native_raw_bytes"] += info["raw_bytes"]
            paths.add(info["path"])
    for name, union in unions.items():
        declared = configuration(m, name)["coverage"]
        require(len(union["ordinary"]) == declared["ordinary"] and
                len(union["illegal"]) == declared["illegal"] and
                len(union["ignore"]) == declared.get("ignored", 0), "Changed declared functional-bin inventory")
        require(all(n > 0 for n in union["ordinary"].values()) and not any(union["illegal"].values()),
                "Unclosed or illegal native functional coverage: " + name)
    # Prior archives already live in the repository. Bind and independently validate
    # their exact bytes instead of embedding an unchanged large archive again.
    preserved = previous_qualification()
    return {"schema_version": 1, "cpu": 15, "wave": 5, "status": "pass", "scope": m["scope"],
            "stage_graduation": "open", "verification_closure": "not_claimed", "source_hashes": current,
            "protected_cpu14_bindings": baseline, "builds": len(builds), "lint_checks": len(m["lint"]),
            "totals": totals, "observations": observations, "functional_coverage": unions, "previous_qualification": preserved,
            "artifacts": {name: {"sha256": sha(get(name)), "bytes": get(name).stat().st_size} for name in sorted(paths)}}

def publish(m):
    previous.validate(previous.manifest())
    record = collect(m)
    ARCHIVE.parent.mkdir(parents=True, exist_ok=True)
    candidate = ARCHIVE.with_suffix(".tmp.zip")
    with zipfile.ZipFile(candidate, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name in record["artifacts"]:
            z.write(safe(name), name)
    require(candidate.stat().st_size < 100 * 1024 * 1024, "Publication archive exceeds size bound")
    candidate.replace(ARCHIVE)
    record["archive"] = {"path": rel(ARCHIVE), "sha256": sha(ARCHIVE), "bytes": ARCHIVE.stat().st_size}
    save(CERTIFICATE, record)
    validate(m)
    print("CPU15_TRIGGER_PASS " + json.dumps(record["totals"], sort_keys=True), flush=True)

def validate(m):
    record = read(CERTIFICATE)
    require(record["archive"] == {"path": rel(ARCHIVE), "sha256": sha(ARCHIVE), "bytes": ARCHIVE.stat().st_size},
            "Changed architectural-runahead archive")
    check_previous_companions(record)
    previous.validate(previous.manifest())
    with tempfile.TemporaryDirectory(prefix="cpu15-trigger-completion-audit-") as directory:
        root = Path(directory)
        with zipfile.ZipFile(ARCHIVE) as z:
            names = z.namelist()
            require(len(names) == len(set(names)) and set(names) == set(record["artifacts"]), "Altered archive membership")
            require(len(names) <= 512 and sum(entry.file_size for entry in z.infolist()) <= 512 * 1024 * 1024,
                    "Oversized archive inventory")
            for entry in z.infolist():
                mode = (entry.external_attr >> 16) & 0o170000
                require(not entry.is_dir() and mode in (0, 0o100000) and not entry.flag_bits & 1,
                        "Nonregular or encrypted archive member")
                target = safe(entry.filename, root)
                data = z.read(entry)
                expected = record["artifacts"][entry.filename]
                require(expected == {"sha256": digest(data), "bytes": len(data)}, "Altered archived bytes")
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)
        actual = collect(m, root)
        require(set(record) == set(actual) | {"archive"} and
                all(record[key] == value for key, value in actual.items()), "Altered or overstated certificate")
    print("CPU15_TRIGGER_ARCHIVE_PASS stage_graduation=open", flush=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("build", "test", "lint", "run", "publish", "validate"))
    parser.add_argument("--only", action="append")
    parser.add_argument("--jobs", type=int, default=2, choices=(1, 2))
    args = parser.parse_args()
    m = manifest()
    require(not args.only or set(args.only) <= set(m["builds"]) | {row["name"] for row in m["runs"]},
            "Unknown requested native partition")
    if args.action == "build":
        tool = prior.tools()
        by_run = {row["name"]: row["build"] for row in m["runs"]}
        selected = {by_run.get(name, name) for name in args.only} if args.only else set(m["builds"])
        for name in sorted(selected):
            build(m, name, tool, args.jobs)
    if args.action in ("test", "run"):
        tests(m, args.jobs, args.only)
    if args.action in ("lint", "run"):
        lint(m)
    if args.action in ("publish", "run"):
        publish(m)
    if args.action == "validate":
        validate(m)

if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, native.Failure, subprocess.CalledProcessError, zipfile.BadZipFile) as exc:
        print("CPU15_TRIGGER_REJECT " + str(exc), file=sys.stderr)
        sys.exit(1)

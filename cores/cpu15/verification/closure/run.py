#!/usr/bin/env python3
"""Run only new CPU15 partitions and validate their source-bound raw evidence.

Previously accepted wave-one through wave-three results are reused by archive
validation. This runner never promotes the unchanged full-stage requirements.
"""
from __future__ import annotations

import argparse
import copy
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
BUILD = ROOT / "build/cpu15-closure"
MANIFEST = BASE / "sources.json"
CERTIFICATE = BASE / "evidence.json"
ARCHIVE = BASE / "evidence-run.zip"
INVENTORY = BASE / "coverage-inventory.json"
SCOPE = "additive_cpu15_requirement_evidence"


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    sys.modules[name] = value
    spec.loader.exec_module(value)
    return value


legacy = module("cpu15_closure_legacy", BASE.parent / "wave3/run.py")
prior, native = legacy.prior, legacy.native
require, sha, read, save = prior.require, prior.sha, prior.read, prior.save
safe, rel, digest = prior.safe_path, prior.rel, prior.sha_bytes
execute = native.execute
HELPERS = tuple(sorted({rel(Path(__file__)), rel(Path(legacy.__file__)),
    rel(Path(legacy.previous.__file__)), rel(Path(legacy.previous.inherited.__file__)),
    rel(Path(legacy.inherited.__file__)), rel(Path(prior.__file__)),
    rel(Path(native.__file__)), rel(Path(prior.cov.__file__))}))
LOADED = {p: sha(safe(p)) for p in HELPERS}


def name_ok(name):
    return isinstance(name, str) and re.fullmatch(r"[a-z0-9_-]+", name)


def source_list(config):
    """Expand a recorded old source order, then explicitly remove/add sources."""
    if "source_set" in config:
        spec = config["source_set"]
        parent = read(safe(spec["manifest"]))
        sources = list(parent["builds"][spec["build"]]["sources"])
        for path in spec.get("remove", []):
            require(sources.count(path) == 1, "Source removal is absent/ambiguous: " + path)
            sources.remove(path)
        sources.extend(spec.get("append", []))
    else:
        sources = list(config["sources"])
    require(sources and len(sources) == len(set(sources)), "Empty or duplicate compiled sources")
    for path in sources:
        require(safe(path).is_file(), "Missing source: " + path)
    return sources


def include_files(sources, config):
    """Bind literal SV includes as well as explicit compiler inputs."""
    pending, found = list(sources), set(sources)
    directories = [safe(p) for p in config.get("include_dirs", [])]
    while pending:
        source = safe(pending.pop())
        for entry in re.findall(r'`include\s+"([^"\n]+)"', source.read_text()):
            candidates = [ROOT / entry, source.parent / entry,
                          *(directory / entry for directory in directories)]
            matches = {p.resolve() for p in candidates if p.is_file()}
            require(len(matches) == 1, "Unresolved or ambiguous SV include: " + entry)
            path = rel(next(iter(matches)))
            safe(path)
            if path not in found:
                found.add(path)
                pending.append(path)
    return sorted(found)


def configuration(m, name):
    entry = m["builds"][name]
    return m["builds"][entry["base"]] if "mutation" in entry else entry


def manifest():
    m = read(MANIFEST)
    require(m["schema_version"] == 1 and m["cpu"] == 15 and m["scope"] == SCOPE,
            "Wrong additive campaign manifest")
    require(m["stage_graduation"] == "open", "An additive campaign cannot rewrite graduation")
    mandatory = {"cores/cpu15/verification/requirements.json",
                 "cores/cpu15/verification/stage-baseline.json",
                 "cores/cpu15/verification.md", "cores/cpu15/README.md"}
    require(mandatory <= set(m["frozen_contracts"]), "Missing original contract bindings")
    for path, expected in m["frozen_contracts"].items():
        require(sha(safe(path)) == expected, "Original CPU15 contract changed: " + path)
    require(m["builds"] and m["runs"], "Empty campaign")
    for name, entry in m["builds"].items():
        require(name_ok(name), "Invalid build identity")
        if "mutation" in entry:
            require(entry["base"] in m["builds"] and
                    "mutation" not in m["builds"][entry["base"]], "Invalid mutation base")
            mutation = entry["mutation"]
            require(mutation["old"] and mutation["new"] != mutation["old"] and
                    "/rtl/" in mutation["source"], "Negative must mutate actual production RTL")
        config = configuration(m, name)
        require(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", config["top"]), "Invalid top module")
        source_list(config)
        require(config["metrics"] and len(config["metrics"]) == len(set(config["metrics"])),
                "Missing or duplicate positive metrics")
        require(config["begin"] != config["pass"], "Indistinguishable execution envelopes")
        if config.get("coverage"):
            require(config["coverage_sources"] and config["coverage"]["ordinary"] > 0,
                    "Empty requested native functional coverage")
    identities = [row["name"] for row in m["runs"]]
    require(len(identities) == len(set(identities)), "Duplicate run identity")
    used = set()
    for row in m["runs"]:
        require(name_ok(row["name"]) and row["build"] in m["builds"] and
                type(row["seed"]) is int and row["seed"] > 0, "Invalid native run")
        used.add(row["build"])
        require(all(isinstance(v, str) and v.startswith("+") and "\n" not in v
                    for v in row.get("arguments", [])), "Invalid runtime arguments")
        mutation = m["builds"][row["build"]].get("mutation")
        if mutation:
            require(row.get("negative_kind") == "rtl_mutation" and
                    row.get("fatal_id") == mutation["fatal_id"], "Mutation checker differs")
        elif row.get("fatal_id"):
            require(row.get("negative_kind") == "checker_control" and
                    row.get("control_argument") in row.get("arguments", []),
                    "A checker control must be identified separately from an RTL mutant")
        else:
            require(not row.get("negative_kind"), "Positive run has a negative classification")
    require(used == set(m["builds"]), "Unexecuted declared build")
    for row in m.get("lint", []):
        require(name_ok(row["name"]) and not row.get("waivers"), "Waived/invalid production lint")
        source_list(row)
    return m


def helper_hashes():
    result = {p: sha(safe(p)) for p in HELPERS}
    require(result == LOADED, "Loaded qualification helper changed during this process")
    return result


def preserved(m):
    """Bind, but do not rerun, the accepted predecessor campaign."""
    paths = (rel(legacy.CERTIFICATE), rel(legacy.ARCHIVE))
    record = {p: {"sha256": sha(safe(p)), "bytes": safe(p).stat().st_size} for p in paths}
    require({p: value["sha256"] for p, value in record.items()} == m["prior_qualification"],
            "The accepted predecessor evidence changed")
    return {"mode": "archive_validation_reused_without_simulation",
            "artifacts": record, "scope": read(legacy.CERTIFICATE)["scope"]}


def campaign_hashes(m):
    require(read(MANIFEST) == m, "Campaign changed during execution")
    names = {rel(MANIFEST), *HELPERS, *m["frozen_contracts"], *m.get("evidence_inputs", [])}
    names.add("cores/cpu15/verification/wave1-toolchain.json")
    if INVENTORY.is_file():
        names.add(rel(INVENTORY))
    for config in [*(configuration(m, n) for n in m["builds"]), *m.get("lint", [])]:
        names.update(include_files(source_list(config), config))
        if "source_set" in config:
            names.add(config["source_set"]["manifest"])
        if config.get("coverage_inventory"):
            names.add(config["coverage_inventory"])
    helper_hashes()
    return {p: sha(safe(p)) for p in sorted(names)}


def build_sources(m, name, materialize=False):
    config, entry = configuration(m, name), m["builds"][name]
    sources, mutation = source_list(config), None
    if "mutation" in entry:
        requested = entry["mutation"]
        require(requested["source"] in sources, "Mutation is not in compiled source order")
        original = safe(requested["source"]).read_text()
        require(original.count(requested["old"]) == 1, "Ambiguous or missing mutation expression")
        changed = original.replace(requested["old"], requested["new"])
        path = BUILD / "variants" / name / Path(requested["source"]).name
        mutation = {**requested, "original_sha256": sha(safe(requested["source"])),
                    "variant": rel(path), "variant_sha256": digest(changed.encode())}
        sources[sources.index(requested["source"])] = rel(path)
        if materialize:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(changed)
    return sources, mutation


def commands(m, name, tool, workspace, jobs):
    config = configuration(m, name)
    sources, _ = build_sources(m, name)
    directory = Path(workspace) / "build/cpu15-closure/obj" / name
    generate = [str(Path(workspace) / ".tools/python/verilator/bin/verilator"),
        "--cc", "--exe", "--main", "--timing", "--assert", "--coverage-user",
        "--output-split-cfuncs", "500", "--unroll-count", "4",
        "--output-groups", "16", "--output-groups-size", "8388608",
        "-Wall", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM", "-Wno-PINCONNECTEMPTY",
        *["-I" + p for p in config.get("include_dirs", [])],
        *["-G" + k + "=" + str(v) for k, v in sorted(config.get("parameters", {}).items())],
        *sources, "--top-module", config["top"], "--Mdir", str(directory), "-o", "cpu15_closure"]
    link = ["make", "-C", str(directory), "-f", "V" + config["top"] + ".mk", "-j", str(jobs),
        "CXX=" + tool["host_compiler_path"], "LINK=" + tool["host_compiler_path"],
        "OPT_FAST=-O0", "OPT_SLOW=-O0", "CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384"]
    return generate, link


def build_identity(m, name, tool, workspace, jobs):
    config = configuration(m, name)
    originals = include_files(source_list(config), config)
    sources, mutation = build_sources(m, name)
    generate, link = commands(m, name, tool, workspace, jobs)
    return {"source_order": sources, "original_source_hashes": {p: sha(safe(p)) for p in originals},
        "tool": tool, "configuration": config, "mutation": mutation,
        "generate": generate, "link": link}


def build(m, name, tool, jobs):
    build_sources(m, name, True)
    identity = build_identity(m, name, tool, str(ROOT), jobs)
    path, binary = BUILD / "builds" / (name + ".json"), BUILD / "obj" / name / "cpu15_closure"
    if path.is_file() and binary.is_file():
        old = read(path)
        if old.get("identity") == identity and old.get("binary_sha256") == sha(binary) and all(
            old[key]["exit_code"] == 0 and not old[key]["timed_out"] and
            sha(safe(old[key]["log"])) == old[key]["log_sha256"] for key in ("generate", "link")):
            print("CPU15_CLOSURE_BUILD_CURRENT " + name, flush=True)
            return old
    if binary.parent.exists():
        shutil.rmtree(binary.parent)
    binary.parent.mkdir(parents=True)
    print("CPU15_CLOSURE_BUILD " + name, flush=True)
    generation = execute(identity["generate"], BUILD / "build-logs" / (name + "-generate.log"), 900)
    require(generation["exit_code"] == 0 and not generation["timed_out"], "Verilator failed: " + generation["log"])
    linked = execute(identity["link"], BUILD / "build-logs" / (name + "-link.log"), 3600)
    require(linked["exit_code"] == 0 and not linked["timed_out"] and binary.is_file(), "C++ build failed: " + linked["log"])
    require(identity == build_identity(m, name, tool, str(ROOT), jobs), "Build sources or recipe changed")
    require(prior.tools() == tool, "Compiler/runtime files changed while compiling")
    row = {"name": name, "workspace": str(ROOT), "jobs": jobs, "identity": identity,
        "binary": rel(binary), "binary_sha256": sha(binary), "generate": generation, "link": linked}
    save(path, row)
    return row


def outcome(text, row, config):
    selected = copy.deepcopy(config)
    for key in ("begin_fields", "exact", "minimum"):
        selected[key] = {**config.get(key, {}), **row.get(key, {})}
    return legacy.outcome(text, row, selected)


def run_command(row, binary, workspace, coverage_path, config):
    command = [str(Path(workspace) / binary), "+SEED=" + str(row["seed"]), *row.get("arguments", [])]
    if config.get("coverage") and not row.get("fatal_id"):
        command.append("+verilator+coverage+file+" + str(Path(workspace) / coverage_path))
    return command


def functional_inventory(config):
    path = config.get("coverage_inventory")
    if not path:
        # The complete native identity map is an acceptance input, not a
        # compilation input. Recording its names does not rebuild the binary.
        if not INVENTORY.is_file():
            return None
        result = read(INVENTORY)
        result = result.get("tops", {}).get(config["top"])
        if result is None:
            return None
    else:
        result = read(safe(path))
        if "inventory_key" in config:
            result = result[config["inventory_key"]]
    require(set(result) == {"ordinary", "ignore", "illegal"}, "Bad native-bin inventory")
    for kind, names in result.items():
        count = config["coverage"].get("ignored" if kind == "ignore" else kind, 0)
        require(names == sorted(set(names)) and len(names) == count, "Changed native bin identity inventory")
    return result


def coverage_check(config, data):
    for kind, bins in data["functional"].items():
        count = config["coverage"].get("ignored" if kind == "ignore" else kind, 0)
        require(len(bins) == count, "Changed native bin count: " + kind)
    expected = functional_inventory(config)
    if expected is not None:
        require({kind: sorted(bins) for kind, bins in data["functional"].items()} == expected,
                "Changed native functional-bin identities")


def tests(m, jobs, selected=None):
    tool = prior.tools()
    for row in m["runs"]:
        if selected and row["name"] not in selected and row["build"] not in selected:
            continue
        name, config = row["name"], configuration(m, row["build"])
        built = build(m, row["build"], tool, jobs)
        cov = BUILD / "coverage" / (name + ".dat")
        cov.parent.mkdir(parents=True, exist_ok=True)
        cov.unlink(missing_ok=True)
        helpers = helper_hashes()
        command = run_command(row, built["binary"], str(ROOT), rel(cov), config)
        execution = execute(command, BUILD / "logs" / (name + ".log"), row.get("timeout", 600))
        require(not execution["timed_out"] and execution["exit_code"] in ((1, -6) if row.get("fatal_id") else (0,)),
                "Unexpected native exit: " + name)
        observed = outcome(safe(execution["log"]).read_text(), row, config)
        record = {"run": row, "workspace": str(ROOT), "helper_hashes": helpers,
            "build_receipt_sha256": sha(BUILD / "builds" / (row["build"] + ".json")),
            "binary_sha256": built["binary_sha256"], "execution": execution,
            "observations": observed, "coverage": None}
        if config.get("coverage") and not row.get("fatal_id"):
            require(cov.is_file(), "Native coverage database missing")
            raw = cov.read_bytes()
            info = prior.coverage(raw, config, str(ROOT))
            coverage_check(config, info)
            target = cov.with_suffix(".dat.gz")
            target.write_bytes(gzip.compress(raw, compresslevel=9, mtime=0))
            info.update({"path": rel(target), "sha256": sha(target)})
            record["coverage"] = info
        require(built["identity"] == build_identity(m, row["build"], tool, str(ROOT), jobs),
                "Source changed during native execution")
        require(helpers == helper_hashes(), "Checker software changed during execution")
        save(BUILD / "receipts" / (name + ".json"), record)
        print("CPU15_CLOSURE_RUN_PASS " + name, flush=True)


def lint_command(config, tool):
    return [tool["compiler"], "--lint-only", "--assert", "-Wall",
        *["-I" + p for p in config.get("include_dirs", [])],
        *["-G" + k + "=" + str(v) for k, v in sorted(config.get("parameters", {}).items())],
        *source_list(config), "--top-module", config["top"]]


def lint(m):
    tool = prior.tools()
    for config in m.get("lint", []):
        name = config["name"]
        inputs = {p: sha(safe(p)) for p in include_files(source_list(config), config)}
        execution = execute(lint_command(config, tool), BUILD / "lint" / (name + ".log"), 600)
        require(execution["exit_code"] == 0 and not execution["timed_out"] and
                not re.search(r"%Warning|%Error|%Fatal", safe(execution["log"]).read_text()),
                "Production lint failed: " + name)
        require(inputs == {p: sha(safe(p)) for p in inputs}, "Sources changed during lint")
        save(BUILD / "lint" / (name + ".json"), {"config": config, "workspace": str(ROOT),
            "tool": tool, "source_hashes": inputs, "execution": execution})
        print("CPU15_CLOSURE_LINT_PASS " + name, flush=True)


def check_execution(receipt, command, path, get, allowed):
    require(receipt["command"] == command and receipt["log"] == path and
            not receipt["timed_out"] and receipt["exit_code"] in allowed and
            receipt["log_sha256"] == sha(get(path)), "Changed execution receipt: " + path)


def collect(m, root=ROOT):
    get = lambda path: safe(path, root)
    current = campaign_hashes(m)
    prior_record = preserved(m)
    paths, builds, observations, unions, skeletons = set(current), {}, {}, {}, {}
    workspace = None
    totals = {"positive": 0, "rtl_mutation_negative": 0, "checker_control_negative": 0,
              "native_databases": 0, "lint_checks": 0}
    for directory, expected in (("builds", set(m["builds"])),
                                 ("receipts", {r["name"] for r in m["runs"]}),
                                 ("lint", {r["name"] for r in m.get("lint", [])})):
        actual = {p.stem for p in get(rel(BUILD / directory)).glob("*.json")}
        require(actual == expected, "Missing or extra receipt inventory: " + directory)
    for path, expected in current.items():
        if root != ROOT:
            require(sha(get(path)) == expected, "Archived source changed: " + path)
    for name in m["builds"]:
        path = rel(BUILD / "builds" / (name + ".json"))
        row = read(get(path))
        if workspace is None:
            workspace = row["workspace"]
            require(PurePosixPath(workspace).is_absolute() and
                    PurePosixPath(workspace).as_posix() == workspace and
                    ".." not in PurePosixPath(workspace).parts, "Invalid original workspace")
        require(row["workspace"] == workspace and row["name"] == name and
                type(row["jobs"]) is int and 1 <= row["jobs"] <= 2, "Mixed build identity")
        tool = row["identity"]["tool"]
        prior.validate_tools(tool, workspace)
        require(row["identity"] == build_identity(m, name, tool, workspace, row["jobs"]),
                "Changed build input/configuration: " + name)
        binary = rel(BUILD / "obj" / name / "cpu15_closure")
        require(row["binary"] == binary and row["binary_sha256"] == sha(get(binary)) and
                get(binary).read_bytes()[:4] == b"\x7fELF", "Missing/substituted native binary")
        paths.update((path, binary))
        mutation = row["identity"]["mutation"]
        if mutation:
            require(sha(get(mutation["variant"])) == mutation["variant_sha256"], "Changed actual RTL mutant")
            paths.add(mutation["variant"])
        for key in ("generate", "link"):
            log = rel(BUILD / "build-logs" / (name + "-" + key + ".log"))
            check_execution(row[key], row["identity"][key], log, get, (0,))
            require(not re.search(r"%Error|%Fatal|CPU15_EXECUTION_TIMEOUT", get(log).read_text()),
                    "Failed compiler output")
            paths.add(log)
        builds[name] = row
    for spec in m["runs"]:
        name, group = spec["name"], spec["build"]
        path = rel(BUILD / "receipts" / (name + ".json"))
        row, config = read(get(path)), configuration(m, group)
        require(row["run"] == spec and row["workspace"] == workspace and
                row["helper_hashes"] == helper_hashes(), "Changed native run/checker identity")
        require(row["build_receipt_sha256"] == sha(get(rel(BUILD / "builds" / (group + ".json")))) and
                row["binary_sha256"] == builds[group]["binary_sha256"], "Run references another build")
        log, cov = rel(BUILD / "logs" / (name + ".log")), rel(BUILD / "coverage" / (name + ".dat"))
        command = run_command(spec, builds[group]["binary"], workspace, cov, config)
        check_execution(row["execution"], command, log, get, (1, -6) if spec.get("fatal_id") else (0,))
        observed = outcome(get(log).read_text(), spec, config)
        require(row["observations"] == observed, "Altered observed results")
        observations[name] = observed
        paths.update((path, log))
        if spec.get("fatal_id"):
            require(row["coverage"] is None, "Negative run received functional coverage credit")
            totals[spec["negative_kind"] + "_negative"] += 1
        else:
            totals["positive"] += 1
            if config.get("coverage"):
                info = row["coverage"]
                require(info["path"] == cov + ".gz" and info["sha256"] == sha(get(info["path"])),
                        "Changed coverage path/bytes")
                actual = prior.coverage(gzip.decompress(get(info["path"]).read_bytes()), config, workspace)
                coverage_check(config, actual)
                require(actual == {k: v for k, v in info.items() if k not in ("path", "sha256")},
                        "Altered actual native counters")
                skeleton = (actual["skeleton_sha256"], actual["skeleton_bytes"], actual["counters"])
                require(group not in skeletons or skeletons[group] == skeleton,
                        "One binary emitted inconsistent native counter identities")
                skeletons[group] = skeleton
                union = unions.setdefault(group, {"ordinary": {}, "ignore": {}, "illegal": {}})
                for kind, bins in actual["functional"].items():
                    require(not union[kind] or union[kind].keys() == bins.keys(), "Changed functional identities")
                    for key, value in bins.items():
                        union[kind][key] = union[kind].get(key, 0) + value
                paths.add(info["path"])
                totals["native_databases"] += 1
            else:
                require(row["coverage"] is None, "Undeclared native coverage claim")
    for name, union in unions.items():
        require(all(v > 0 for v in union["ordinary"].values()) and
                not any(union["illegal"].values()), "Unclosed/illegal functional bins: " + name)
        require(functional_inventory(configuration(m, name)) is not None,
                "Publication requires full native-bin identities, not counts alone: " + name)
    for config in m.get("lint", []):
        name = config["name"]
        path, log = rel(BUILD / "lint" / (name + ".json")), rel(BUILD / "lint" / (name + ".log"))
        row = read(get(path))
        require(row["workspace"] == workspace and row["config"] == config and
                row["source_hashes"] == {p: sha(safe(p)) for p in include_files(source_list(config), config)},
                "Changed production lint input")
        prior.validate_tools(row["tool"], workspace)
        check_execution(row["execution"], lint_command(config, row["tool"]), log, get, (0,))
        require(not re.search(r"%Warning|%Error|%Fatal", get(log).read_text()), "Failed production lint log")
        paths.update((path, log))
        totals["lint_checks"] += 1
    return {"schema_version": 1, "cpu": 15, "scope": SCOPE, "status": "pass",
        "stage_graduation": "open", "source_hashes": current, "preserved_qualification": prior_record,
        "totals": totals, "observations": observations, "functional_coverage": unions,
        "artifacts": {p: {"sha256": sha(get(p)), "bytes": get(p).stat().st_size} for p in sorted(paths)}}


def publish(m):
    legacy.validate(legacy.manifest())  # Revalidate archived results; never rerun their programs.
    record = collect(m)
    candidate = ARCHIVE.with_suffix(".tmp.zip")
    with zipfile.ZipFile(candidate, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in record["artifacts"]:
            archive.write(safe(path), path)
    require(candidate.stat().st_size < 100 * 1024 * 1024, "Evidence archive exceeds 100 MiB")
    candidate.replace(ARCHIVE)
    record["archive"] = {"path": rel(ARCHIVE), "sha256": sha(ARCHIVE), "bytes": ARCHIVE.stat().st_size}
    save(CERTIFICATE, record)
    validate(m, check_legacy=False)
    print("CPU15_CLOSURE_PASS " + json.dumps(record["totals"], sort_keys=True), flush=True)


def validate(m, check_legacy=True):
    record = read(CERTIFICATE)
    require(record["archive"] == {"path": rel(ARCHIVE), "sha256": sha(ARCHIVE), "bytes": ARCHIVE.stat().st_size},
            "Changed additive evidence archive")
    if check_legacy:
        legacy.validate(legacy.manifest())
    with tempfile.TemporaryDirectory(prefix="cpu15-closure-validate-") as directory:
        root = Path(directory)
        with zipfile.ZipFile(ARCHIVE) as archive:
            names = archive.namelist()
            require(len(names) == len(set(names)) and set(names) == set(record["artifacts"]), "Changed archive membership")
            require(len(names) <= 2048 and sum(p.file_size for p in archive.infolist()) <= 768 * 1024 * 1024,
                    "Oversized archive")
            for member in archive.infolist():
                mode = (member.external_attr >> 16) & 0o170000
                require(not member.is_dir() and mode in (0, 0o100000) and not member.flag_bits & 1,
                        "Nonregular or encrypted archive member")
                target, data = safe(member.filename, root), archive.read(member)
                require(record["artifacts"][member.filename] == {"sha256": digest(data), "bytes": len(data)},
                        "Changed archived bytes")
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)
        actual = collect(m, root)
        require(set(record) == set(actual) | {"archive"} and all(record[k] == v for k, v in actual.items()),
                "Altered or overstated qualification certificate")
    print("CPU15_CLOSURE_ARCHIVE_PASS stage_graduation=open", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("build", "test", "lint", "run", "publish", "validate", "inventory"))
    parser.add_argument("--only", action="append")
    parser.add_argument("--jobs", type=int, default=2, choices=(1, 2))
    args = parser.parse_args()
    m = manifest()
    require(not args.only or set(args.only) <= set(m["builds"]) | {r["name"] for r in m["runs"]}, "Unknown partition")
    if args.action == "build":
        tool = prior.tools()
        selected = {r["build"] for r in m["runs"] if not args.only or r["name"] in args.only or r["build"] in args.only}
        for name in sorted(selected):
            build(m, name, tool, args.jobs)
    if args.action in ("test", "run"):
        tests(m, args.jobs, args.only)
    if args.action in ("lint", "run"):
        lint(m)
    if args.action in ("publish", "run"):
        require(not args.only, "Partial partition execution cannot publish a full campaign")
        publish(m)
    if args.action == "validate":
        validate(m)
    if args.action == "inventory":
        print(json.dumps({"builds": list(m["builds"]), "runs": [r["name"] for r in m["runs"]],
            "source_hashes": campaign_hashes(m), "preserved": preserved(m)}, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, native.Failure, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        print("CPU15_CLOSURE_REJECT " + str(error), file=sys.stderr)
        sys.exit(1)

#!/usr/bin/env python3
"""Reproduce and independently validate actual CPU15 explorer product evidence."""
from __future__ import annotations
import argparse
import gzip
import hashlib
import itertools
import json
from pathlib import Path, PurePosixPath
import re
import resource
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[4]
BASE = Path(__file__).resolve().parent
BUILD = ROOT / "build/cpu15-explorer-completion"
MANIFEST = BASE / "sources.json"
ARCHIVE = BASE / "evidence-run.zip"
CERTIFICATE = BASE / "evidence.json"
TB = "cores/cpu15/verification/explorer-completion/cpu15_explorer_completion_tb.sv"
TOOLS = {
    ".tools/python/verilator/bin/verilator": "d74a5f9cbe9665135fcdcfe2415894e26951d98eb5f01621c38955e6845003d9",
    ".tools/python/verilator/bin/verilator_bin": "3f70e1503cb585d761c11fbd210816b980d0e09304bf9722e8979030eb0cad22",
}

def require(value, message):
    if not value:
        raise ValueError(message)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def sha(path):
    return digest(Path(path).read_bytes())

def rel(path):
    return str(Path(path).relative_to(ROOT))

def canonical(value):
    return (json.dumps(value, indent=2, sort_keys=True) + "\n").encode()

def manifest():
    m = json.loads(MANIFEST.read_text())
    require(m["schema_version"] == 1 and m["cpu"] == 15 and m["stage_graduation"] == "open", "Changed stage claim")
    require(m["seeds"] == [1, 42] and m["products"] == {"poison": 84, "memory": 15232, "boundary": 8}, "Changed finite products")
    require(set(m["mutations"]) == {"source0_poison", "source1_poison", "unknown_temporary_byte", "evicted_alias_fallback", "signed_byte_extension", "trigger_poison"}, "Changed mutation inventory")
    require(m["top"] == "cpu15_explorer_completion_tb" and m["sources"][-1] == TB, "Changed actual test top")
    return m

def source_hashes(m):
    names = set(m["sources"]) | {rel(p) for p in BASE.iterdir() if p.suffix in {".py", ".md"}}
    names |= {rel(BASE / name) for name in ("run.py", "test_validator.py", "README.md", "sources.json")}
    # Only authored, declared sources enter this evidence; generated evidence is excluded.
    return {name: sha(ROOT / name) for name in sorted(names)}

def products():
    result = []
    for d, side, kind, independent in itertools.product(range(3), range(2), range(7), range(2)):
        count = (1, 2, 5)[d] + (kind == 6) + independent
        result.append(("poison", f"{d},{side},{kind},{independent}", count, independent))
    for sw, lf, off, delta, bad, evict in itertools.product(range(4), range(7), range(8), range(-8, 9), range(2), range(2)):
        store_bytes = set(range(off, off + (1 << sw)))
        load_bytes = set(range(off + delta, off + delta + (1 << (lf & 3))))
        reads = 0 if evict else 1 + int(not store_bytes.intersection(load_bytes))
        result.append(("memory", f"{sw},{lf},{off},{delta},{bad},{evict}", 3 + evict, reads))
    for name, count, reads in [
        ("xor_self", 1, 0), ("zero_destination", 2, 0),
        ("unknown_overwrites_known", 3, 0), ("known_overwrites_unknown", 3, 0),
        ("known_after_eviction", 4, 0), ("region_end_crossing", 2, 0),
        ("below_region", 2, 0), ("prefetch_data_not_an_operand", 2, 1),
    ]:
        result.append(("boundary", name, count, reads))
    require(len(result) == 15324, "Internal product specification error")
    return result

def positive_log(data, seed):
    text = data.decode()
    require(not re.search(r"%Fatal|%Error|Assertion failed|CPU15_EC_TIMEOUT", text), "Positive contains a failure")
    require(text.count(f"CPU15_EC_BEGIN seed={seed} cells=15324 same_edge={int(seed % 2 == 0)}") == 1, "Missing exact run start")
    pattern = r"^CPU15_EC_CELL id=(\d+) family=(\w+) coordinates=(\S+) pseudos=(\d+) reads=(\d+) fetches=(\d+)$"
    rows = re.findall(pattern, text, re.M)
    expected = products()
    require(len(rows) == len(expected), "Missing or extra product cells")
    for index, (row, cell) in enumerate(zip(rows, expected)):
        family, coordinates, count, reads = cell
        require(row == (str(index), family, coordinates, str(count), str(reads), str(count + 1)), f"Wrong independently enumerated product {index}")
    summaries = re.findall(r"^CPU15_EC_PASS (.+)$", text, re.M)
    require(len(summaries) == 1, "Missing unique successful summary")
    fields = dict(re.findall(r"(\w+)=(\d+)", summaries[0]))
    values = {key: int(value) for key, value in fields.items()}
    require(values["seed"] == seed and values["cells"] == len(expected), "Wrong seed or cell total")
    require(values["pseudos"] == sum(row[2] for row in expected), "Wrong pseudo total")
    require(values["fetches"] == values["pseudos"] + len(expected), "Wrong fetch total")
    require(values["prefetches"] == sum(row[3] for row in expected), "Wrong physical data-read total")
    require(values["responses"] == values["fetches"] + values["prefetches"], "Lost accepted response")
    for key in ("checks", "cycles", "known_loads", "poison_loads", "evictions", "poison_branches", "request_stalls", "pseudo_stalls"):
        require(values[key] > 0, "Unobserved required mechanism: " + key)
    return values

def raw_coverage(data):
    text = gzip.decompress(data).decode()
    require(text.startswith("# SystemC::Coverage-3\n"), "Wrong native coverage format")
    counters = {}
    for line in text.splitlines()[1:]:
        match = re.fullmatch(r"C '(.*)' (\d+)", line)
        require(match is not None, "Malformed native counter")
        metadata = dict(item.split("\x02", 1) for item in match[1].split("\x01")[1:])
        require(metadata.get("t") == "covergroup" and metadata.get("f") == TB, "Unexpected coverage source or type")
        name = metadata.get("B")
        require(name not in counters, "Duplicate native bin")
        if name == "invalid":
            require(metadata.get("Bt") == "illegal", "Illegal-bin identity changed")
        else:
            require(metadata.get("Bt", "") == "", "Ordinary-bin class changed")
        require(metadata.get("h", "").endswith(".completed_product." + name), "Wrong functional hierarchy")
        counters[name] = int(match[2])
    expected = {f"cells[{n}]": 1 for n in range(15324)} | {"invalid": 0}
    require(counters == expected, "Missing, unhit, duplicate or illegal native product coverage")
    return {"ordinary": 15324, "ordinary_hit": 15324, "illegal": 1, "illegal_hits": 0, "raw_bytes": len(text.encode())}

def mutation_bytes(m, name):
    mutation = m["mutations"][name]
    original = (ROOT / mutation["source"]).read_text()
    require(mutation["source"] in m["sources"] and original.count(mutation["old"]) == 1, "Mutation must target one compiled production expression")
    changed = original.replace(mutation["old"], mutation["new"])
    require(changed != original, "Ineffective mutation")
    return changed.encode()

def command(m, name, jobs, variant=None, workspace=ROOT):
    workspace = Path(workspace)
    sources = list(m["sources"])
    if variant:
        sources[sources.index(m["mutations"][name]["source"])] = str(variant)
    return [str(workspace / ".tools/python/verilator/bin/verilator"), "--binary", "--timing", "--assert",
            *([] if variant else ["--coverage-user"]), "--coverage-max-bins", "20000",
            "--build-jobs", str(jobs), "-Wall", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM",
            "--top-module", m["top"], "--Mdir", str(workspace / "build/cpu15-explorer-completion/obj" / name),
            "-o", "cpu15_explorer_completion", *sources]

def execute(args, log, timeout=600):
    with log.open("wb") as handle:
        done = subprocess.run(args, cwd=ROOT, stdout=handle, stderr=subprocess.STDOUT, timeout=timeout)
    return done.returncode

def negative_log(data, fatal, expected_cell):
    text = data.decode()
    require("CPU15_EC_PASS" not in text, "Mutation unexpectedly passed")
    found = re.findall(r"Assertion failed[^\n]*?: (CPU15_EC_[A-Z_]+) cell=(\d+) cycle=", text)
    require(found == [(fatal, str(expected_cell))], "Mutation did not fail the exact independent checker and product cell")
    rows = re.findall(r"^CPU15_EC_CELL id=(\d+) family=(\w+) coordinates=(\S+) pseudos=(\d+) reads=(\d+) fetches=(\d+)$", text, re.M)
    require(len(rows) == expected_cell, "Mutation did not execute the required preceding product history")
    for index, row in enumerate(rows):
        family, coordinates, count, reads = products()[index]
        require(row == (str(index), family, coordinates, str(count), str(reads), str(count + 1)), "Mutation preceding product history was altered")
    return fatal

def validate_record(record, files, check_current=True):
    m = manifest()
    require(record["scope"] == m["scope"] and record["stage_graduation"] == "open", "Changed evidence scope")
    if check_current:
        require(record["source_hashes"] == source_hashes(m), "Current source bytes differ from executed sources")
    require(record["tools"]["sha256"] == TOOLS, "Wrong pinned native tool bytes")
    workspace = Path(record["workspace"])
    require(workspace.is_absolute(), "Workspace receipt must be absolute")
    execution_build = workspace / "build/cpu15-explorer-completion"
    require(set(record["builds"]) == {"healthy", *m["mutations"]}, "Missing native build")
    require(len(record["runs"]) == 8, "Missing positive or mutation execution")
    expected_names = {"seed1", "seed42", *m["mutations"]}
    require({r["name"] for r in record["runs"]} == expected_names, "Wrong execution identities")
    require(set(files) == set(record["files"]), "Archive membership differs from declared native products")
    required_files = {f"logs/build-{n}.log" for n in record["builds"]} | {f"binaries/{n}" for n in record["builds"]}
    required_files |= {f"variants/{n}.sv" for n in m["mutations"]} | {f"logs/{n}.log" for n in expected_names}
    required_files |= {"coverage/seed1.dat.gz", "coverage/seed42.dat.gz"}
    require(set(files) == required_files, "Missing or extra native artifact member")
    for name, content in files.items():
        require(record["files"][name] == {"sha256": digest(content), "bytes": len(content)}, "Changed archive bytes: " + name)
    for name, build in record["builds"].items():
        require(build["returncode"] == 0, "Failed native build")
        require(build["binary_sha256"] == digest(files[build["binary"]]), "Binary differs from recorded build")
        require(build["command"] == command(m, name, record["jobs"],
            str(execution_build / "variants" / name / Path(m["mutations"][name]["source"]).name) if name != "healthy" else None,
            workspace), "Changed build invocation")
        require(b"%Error" not in files[build["log"]] and b"%Warning" not in files[build["log"]], "Native build had a diagnostic")
        if name != "healthy":
            require(files[build["variant"]] == mutation_bytes(m, name), "Changed or missing real RTL mutation")
    totals = {"positive": 0, "negative": 0, "product_cells_per_positive": 15324, "native_ordinary_per_positive": 15324}
    observations = {}
    for row in record["runs"]:
        seed = int(row["name"][4:]) if row["name"].startswith("seed") else 1
        expected_command = [str(execution_build / "obj" / row["build"] / "cpu15_explorer_completion"), f"+SEED={seed}"]
        if row["name"].startswith("seed"):
            expected_command += ["+verilator+coverage+file+" + str(execution_build / (row["name"] + ".dat"))]
        require(row["command"] == expected_command, "Changed native execution invocation")
        if row["name"].startswith("seed"):
            seed = int(row["name"][4:])
            require(seed in m["seeds"] and row["returncode"] == 0 and row["build"] == "healthy", "Positive run failed or used mutated RTL")
            observed = positive_log(files[row["log"]], seed)
            coverage = raw_coverage(files[row["coverage"]])
            require(row["observations"] == observed and row["native_coverage"] == coverage, "Recorded summary differs from native records")
            totals["positive"] += 1; observations[row["name"]] = observed
        else:
            require(row["returncode"] != 0 and row["build"] == row["name"], "Wrong mutation exit or binary")
            mutation = m["mutations"][row["name"]]
            require(row["fatal"] == negative_log(files[row["log"]], mutation["fatal"], mutation["fatal_cell"]), "Changed negative identity")
            require("coverage" not in row, "Negative execution earned coverage credit")
            totals["negative"] += 1
        require(row["binary_sha256"] == record["builds"][row["build"]]["binary_sha256"], "Executed binary differs from compiled binary")
    require(totals["positive"] == 2 and totals["negative"] == 6, "Incomplete execution acceptance")
    return {"totals": totals, "observations": observations}

def certificate(record, archive, result):
    return {"schema_version": 1, "cpu": 15, "status": "pass", "stage_graduation": "open",
            "scope": record["scope"], "source_hashes": record["source_hashes"], **result,
            "archive": {"path": rel(ARCHIVE), "sha256": digest(archive), "bytes": len(archive)}}

def run(jobs):
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    m = manifest(); sources = source_hashes(m)
    for name, expected in TOOLS.items():
        require(sha(ROOT / name) == expected, "Pinned tool hash mismatch: " + name)
    BUILD.mkdir(parents=True, exist_ok=True)
    files = {}; builds = {}; runs = []
    for name in ["healthy", *m["mutations"]]:
        (BUILD / "obj" / name).mkdir(parents=True, exist_ok=True)
        variant = None
        if name != "healthy":
            variant = BUILD / "variants" / name / Path(m["mutations"][name]["source"]).name
            variant.parent.mkdir(parents=True, exist_ok=True); variant.write_bytes(mutation_bytes(m, name))
            files[f"variants/{name}.sv"] = variant.read_bytes()
        log = BUILD / ("build-" + name + ".log")
        cmd = command(m, name, jobs, variant)
        print("Building " + name, flush=True)
        code = execute(cmd, log)
        require(code == 0, "Native build failed: " + str(log))
        binary = BUILD / "obj" / name / "cpu15_explorer_completion"
        log_name = f"logs/build-{name}.log"; binary_name = f"binaries/{name}"
        files[log_name] = log.read_bytes(); files[binary_name] = binary.read_bytes()
        builds[name] = {"command": cmd, "returncode": code, "log": log_name, "binary": binary_name, "binary_sha256": sha(binary)}
        if variant:
            builds[name]["variant"] = f"variants/{name}.sv"
        for seed in m["seeds"] if name == "healthy" else [1]:
            run_name = f"seed{seed}" if name == "healthy" else name
            log = BUILD / (run_name + ".log"); cov = BUILD / (run_name + ".dat")
            args = [str(binary), f"+SEED={seed}"]
            if name == "healthy": args += ["+verilator+coverage+file+" + str(cov)]
            print("Executing " + run_name, flush=True)
            code = execute(args, log, timeout=120)
            log_name = f"logs/{run_name}.log"; files[log_name] = log.read_bytes()
            row = {"name": run_name, "build": name, "command": args, "returncode": code, "log": log_name, "binary_sha256": sha(binary)}
            if name == "healthy":
                require(code == 0, "Positive failed: " + str(log))
                row["observations"] = positive_log(files[log_name], seed)
                row["coverage"] = f"coverage/{run_name}.dat.gz"
                files[row["coverage"]] = gzip.compress(cov.read_bytes(), mtime=0)
                row["native_coverage"] = raw_coverage(files[row["coverage"]])
            else:
                require(code != 0, "RTL mutation escaped detection")
                row["fatal"] = negative_log(files[log_name], m["mutations"][name]["fatal"], m["mutations"][name]["fatal_cell"])
            runs.append(row)
    require(source_hashes(m) == sources, "Sources changed during native execution")
    record = {"scope": m["scope"], "stage_graduation": "open", "source_hashes": sources, "jobs": jobs,
              "workspace": str(ROOT), "tools": {"sha256": TOOLS,
              "verilator": subprocess.check_output([str(ROOT / next(iter(TOOLS))), "--version"], text=True).strip(),
              "cxx": subprocess.check_output(["g++", "--version"], text=True).splitlines()[0]},
              "builds": builds, "runs": runs,
              "files": {name: {"sha256": digest(data), "bytes": len(data)} for name, data in sorted(files.items())}}
    result = validate_record(record, files)
    with zipfile.ZipFile(ARCHIVE, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        archive.writestr("record.json", canonical(record))
        for name, data in sorted(files.items()): archive.writestr(name, data)
    CERTIFICATE.write_bytes(canonical(certificate(record, ARCHIVE.read_bytes(), result)))
    validate()

def load_archive():
    raw = ARCHIVE.read_bytes()
    with zipfile.ZipFile(ARCHIVE) as archive:
        names = archive.namelist()
        require(len(names) == len(set(names)) and all(not PurePosixPath(n).is_absolute() and ".." not in PurePosixPath(n).parts for n in names), "Unsafe or duplicate archive names")
        require(sum(i.file_size for i in archive.infolist()) < 100_000_000, "Oversized archive")
        record = json.loads(archive.read("record.json"))
        files = {name: archive.read(name) for name in names if name != "record.json"}
    return raw, record, files

def validate():
    raw, record, files = load_archive()
    result = validate_record(record, files)
    require(json.loads(CERTIFICATE.read_text()) == certificate(record, raw, result), "Certificate differs from independently accepted native archive")
    print(json.dumps({"status": "pass", **result["totals"]}, sort_keys=True), flush=True)
    return result

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("run", "validate")); parser.add_argument("--jobs", type=int, default=1)
    options = parser.parse_args()
    try:
        require(options.jobs > 0, "jobs must be positive")
        run(options.jobs) if options.action == "run" else validate()
    except (ValueError, KeyError, OSError, subprocess.SubprocessError) as exc:
        raise SystemExit("CPU15 explorer qualification rejected: " + str(exc)) from exc

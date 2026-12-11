#!/usr/bin/env python3
"""Lossless CPU15 width-supplement archive, with optional per-profile bin union."""
import argparse
from collections import Counter
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

THIS = Path(__file__).resolve()
ROOT = THIS.parents[1]


def load(name, filename):
    spec = importlib.util.spec_from_file_location(name, THIS.with_name(filename))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


width = load("cpu15_width", "cpu15-inherited-uvm-width.py")
shared = load("cpu15_profile", "cpu15-inherited-uvm-profile-evidence.py")
helpers = shared.helpers
n = width.n
ARCHIVE = width.BASE / "width-evidence.zip"


def coverage_members(cov):
    members = set()
    for key, group, suffix in (("template", "templates", ".dat.gz"),
                               ("counters", "counters", ".counters.z")):
        p = helpers.safe_path(cov[key])
        if p.parent != Path("build/cpu15-inherited-uvm-width/coverage") / group or not p.name.endswith(suffix):
            raise ValueError("unexpected width coverage archive member")
        members.add(p.as_posix())
    return members


def validate(archive=ARCHIVE):
    d, o, cfg, rows = width.inventory()
    with ZipFile(archive) as z, tempfile.TemporaryDirectory() as directory:
        evidence = json.loads(z.read("evidence.json"))
        if (evidence["stage_graduation"], evidence["validator_sha256"]) != ("open", n.sha(THIS)):
            raise ValueError("width archive gate or validator mismatch")
        b = evidence["build"]
        inputs = b["inputs"]
        if (inputs["configuration"] != cfg or b["build_fingerprint"] != n.fingerprint(inputs)
                or inputs["source_hashes"] != {n.rel(p): n.sha(p) for p in n.source_files(cfg)}
                or inputs["origin_sha256"] != n.sha(n.ORIGIN)
                or inputs["uvm_archive_sha256"] != n.sha(helpers.PIN)
                or inputs["uvm_sources"] != helpers.tar_sources()
                or not inputs["tool"]["version"].startswith("Verilator 5.054")
                or b["binary"] != n.rel(n.binary_for(cfg))):
            raise ValueError("width archive build or source basis differs")
        records = evidence["records"]
        if [r["name"] for r in rows] != [r["name"] for r in records]:
            raise ValueError("width outcome inventory differs")
        required = {"evidence.json"}
        for r in records:
            required.update((f"logs/{r['name']}.log", f"receipts/{r['name']}.run.json"))
            if r["coverage"]:
                required.update(coverage_members(r["coverage"]))
        if len(z.namelist()) != len(required) or set(z.namelist()) != required:
            raise ValueError("width archive membership differs")
        work = Path(directory)
        for path in required:
            if path.startswith(("logs/", "receipts/")):
                f = work / path
                f.parent.mkdir(parents=True, exist_ok=True)
                f.write_bytes(z.read(path))
        counts = Counter()
        totals = {i: {} for i in range(4)}
        cache = {}
        for row, r in zip(rows, records, strict=True):
            if r != n.validate_one(d, o, row, cfg, b, archive_root=work, coverage=False):
                raise ValueError("width archive native receipt differs")
            counts[r["result"]] += 1
            if r["coverage"]:
                bins = shared.accept_db(z, r["coverage"], cache, set(d["coverage_sources"]))
                groups = totals[row["profile"]]
                for kind, values in bins.items():
                    if kind in groups and set(values) != set(groups[kind]):
                        raise ValueError("ordinary bin identities changed between width runs")
                    groups.setdefault(kind, Counter()).update(values)
        if counts != {"pass": 8, "expected_failure": 8}:
            raise ValueError("width outcomes do not meet the exact original gates")
    print("CPU15_WIDTH_ARCHIVE_PASS positive=8 exact_negatives=8 stage_graduation=open")
    return evidence, totals


def publish(archive=ARCHIVE):
    d, o, cfg, rows = width.inventory()
    b = n.check_build(cfg)
    build = {k: b[k] for k in ("inputs", "binary", "binary_sha256", "build_fingerprint")}
    draft = archive.with_suffix(".tmp")
    records, covered = [], set()
    try:
        with ZipFile(draft, "w", compression=ZIP_DEFLATED, compresslevel=6) as z:
            for row in rows:
                r = n.validate_one(d, o, row, cfg, b, coverage=False)
                records.append(r)
                z.write(ROOT / r["log"], f"logs/{r['name']}.log")
                z.writestr(f"receipts/{r['name']}.run.json", helpers.encode(r))
                if r["coverage"]:
                    for p in coverage_members(r["coverage"]) - covered:
                        z.write(ROOT / p, p)
                        covered.add(p)
            z.writestr("evidence.json", helpers.encode(dict(stage_graduation="open",
                    validator_sha256=n.sha(THIS), build=build, records=records)))
        result = validate(draft)
        draft.replace(archive)
        return result
    finally:
        draft.unlink(missing_ok=True)


def union(evidence, totals, profile_ledger):
    ledger = json.loads(profile_ledger.read_text())
    profile = ledger["profile"]
    cfg = evidence["build"]["inputs"]
    expected_rtl = {p: h for p, h in cfg["source_hashes"].items() if p.startswith("cores/cpu15/rtl/")}
    ledger_rtl = {p: h for p, h in ledger["source_hashes"].items() if p.startswith("cores/cpu15/rtl/")}
    if not expected_rtl or ledger_rtl != expected_rtl:
        raise ValueError("cannot combine coverage across different CPU15 RTL")
    ordinary = ledger["functional_bins"]["ordinary"]
    late = totals[profile]["ordinary"]
    if ordinary["defined"] != len(late) or not set(ordinary["unhit"]) <= set(late):
        raise ValueError("cannot combine coverage across different bin identities")
    if ordinary["hit"] + len(ordinary["unhit"]) != ordinary["defined"] or ledger["functional_bins"]["illegal"]["hit"]:
        raise ValueError("unexpected canonical coverage ledger")
    unhit = sorted(k for k in ordinary["unhit"] if late[k] == 0)
    return dict(profile=profile, native_ordinary=ordinary["hit"], width_ordinary=sum(v > 0 for v in late.values()),
                union_ordinary=ordinary["defined"] - len(unhit), defined=ordinary["defined"], unhit=unhit,
                native_ledger_sha256=n.sha(profile_ledger), stage_graduation="open")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=("publish", "validate"))
    p.add_argument("--archive", type=Path, default=ARCHIVE)
    p.add_argument("--profile-ledger", action="append", type=Path, default=[])
    a = p.parse_args()
    evidence, totals = publish(a.archive) if a.action == "publish" else validate(a.archive)
    summary = {}
    for profile, kinds in totals.items():
        counts = kinds["ordinary"]
        summary[profile] = {"ordinary_defined": len(counts), "ordinary_hit": sum(v > 0 for v in counts.values()),
                            "illegal_hit": sum(v > 0 for v in kinds["illegal"].values())}
    print(json.dumps({"profiles": summary,
                     "unions": [union(evidence, totals, f) for f in a.profile_ledger]}, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (n.EvidenceError, OSError, ValueError, KeyError) as exc:
        sys.exit(f"CPU15_WIDTH_EVIDENCE_REJECT: {exc}")

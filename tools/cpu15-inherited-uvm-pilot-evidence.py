#!/usr/bin/env python3
"""Publish or independently revalidate the twelve inherited CPU15 UVM pilot receipts."""
import argparse
import importlib.util
import json
from pathlib import Path
import re
import sys
import tarfile
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
THIS = Path(__file__).resolve()
OUT = ROOT / "cores/cpu15/verification/inherited-uvm/pilot-evidence.zip"
spec = importlib.util.spec_from_file_location("pilot", ROOT / "tools/cpu15-inherited-uvm.py")
pilot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pilot)
n = pilot.native
PIN = ROOT / "third_party/accellera/uvm-2020.3.2.tar.gz"


def selected():
    d, o, cfg, rows = pilot.inventory()
    runs = [r for r in rows if r["name"].startswith(("smoke-seed-1-f0c0--",
        "adapter-external-negative--", "adapter-internal-negative--"))]
    if len(runs) != 12 or sum(n.is_negative(r) for r in runs) != 8:
        raise ValueError("wrong exact UVM pilot outcome inventory")
    return d, o, cfg, runs


def encode(o):
    return (json.dumps(o, sort_keys=True, indent=2) + "\n").encode()


def tar_sources():
    paths = {}
    with tarfile.open(PIN, "r:gz") as t:
        for m in t.getmembers():
            relative = Path(*Path(m.name).parts[1:])
            if m.isfile() and relative.parts[:1] == ("src",):
                if relative.is_absolute() or ".." in relative.parts:
                    raise ValueError("invalid pinned UVM member")
                paths[str(Path(".tools/uvm") / relative)] = n.cov.digest(t.extractfile(m).read())
    return paths


def cov_members(cov):
    paths = set()
    for key, directory, suffix in (("template", "templates", ".dat.gz"),
                                   ("counters", "counters", ".counters.z")):
        pn = safe_path(cov[key])
        if pn.parent != Path("build/cpu15-inherited-uvm/coverage") / directory or not pn.name.endswith(suffix):
            raise ValueError("unexpected native coverage path")
        paths.add(pn.as_posix())
    return paths


def safe_path(value):
    p = Path(value)
    if p.is_absolute() or ".." in p.parts:
        raise ValueError("archive member escapes root")
    return p


def validate(path):
    d, o, cfg, rows = selected()
    with ZipFile(path) as z, tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        result = json.loads(z.read("evidence.json"))
        if (result["schema_version"], result["stage_graduation"], result["validator_sha256"]
            ) != (1, "open", n.sha(THIS)):
            raise ValueError("overstated or stale UVM pilot record")
        build, receipts = result["build"], result["records"]
        inputs = build["inputs"]
        if (inputs["configuration"] != cfg or build["build_fingerprint"] != n.fingerprint(inputs)
                or inputs["source_hashes"] != {n.rel(p): n.sha(p) for p in n.source_files(cfg)}
                or inputs["origin_sha256"] != n.sha(n.ORIGIN)
                or inputs["uvm_archive_sha256"] != n.sha(PIN) or inputs["uvm_sources"] != tar_sources()
                or build["binary"] != n.rel(n.binary_for(cfg))
                or not re.fullmatch(r"[0-9a-f]{64}", build["binary_sha256"])
                or not inputs["tool"]["version"].startswith("Verilator 5.054")):
            raise ValueError("UVM pilot build, compiler or source mismatch")
        if [r["name"] for r in receipts] != [r["name"] for r in rows]:
            raise ValueError("wrong pilot receipt set")
        required = {"evidence.json"}
        for rec in receipts:
            name = rec["name"]
            required.update((f"logs/{name}.log", f"receipts/{name}.run.json"))
            if rec["coverage"]:
                required.update(cov_members(rec["coverage"]))
        if len(z.namelist()) != len(required) or set(z.namelist()) != required:
            raise ValueError("UVM pilot archive member mismatch")
        for member in required - {"evidence.json"}:
            target = work / member
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(z.read(member))
        positives = 0
        for row, rec in zip(rows, receipts, strict=True):
            if rec != n.validate_one(d, o, row, cfg, build, archive_root=work, coverage=False):
                raise ValueError("UVM pilot result differs from the accepted receipt")
            if rec["coverage"]:
                skeleton, counts = n.cov.load(rec["coverage"], work)
                if not counts or not skeleton:
                    raise ValueError("empty positive UVM coverage database")
                bins = n.cov.functional_index(skeleton, set(d["coverage_sources"]), ROOT)
                n.cov.functional_counts(bins, counts)
                positives += 1
        if positives != 4:
            raise ValueError("UVM pilot requires four positive raw coverage records")
    print("CPU15_UVM_PILOT_ARCHIVE_PASS positives=4 exact_negatives=8 raw_coverage=4 stage_graduation=open")


def publish():
    d, o, cfg, runs = selected()
    original = n.check_build(cfg)
    payload = {k: original[k] for k in ("inputs", "binary", "binary_sha256", "build_fingerprint")}
    records, entries = [], {}
    for run in runs:
        result = n.validate_one(d, o, run, cfg, original)
        records.append(result)
        name = run["name"]
        entries[f"logs/{name}.log"] = (ROOT / result["log"]).read_bytes()
        entries[f"receipts/{name}.run.json"] = encode(result)
        if result["coverage"]:
            for path in cov_members(result["coverage"]):
                if path not in entries:
                    entries[path] = (ROOT / path).read_bytes()
    entries["evidence.json"] = encode(dict(schema_version=1, stage_graduation="open",
        validator_sha256=n.sha(THIS), build=payload, records=records))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    draft = OUT.with_suffix(".tmp")
    try:
        with ZipFile(draft, "w", compression=ZIP_DEFLATED, compresslevel=9) as z:
            for name, body in sorted(entries.items()):
                z.writestr(name, body)
        validate(draft)
        draft.replace(OUT)
    finally:
        draft.unlink(missing_ok=True)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=("publish", "validate"))
    a = p.parse_args()
    if a.action == "publish":
        publish()
    else:
        validate(OUT)


if __name__ == "__main__":
    try:
        main()
    except (n.EvidenceError, ValueError, OSError, KeyError) as exc:
        sys.exit(f"CPU15_UVM_PILOT_EVIDENCE_REJECT: {exc}")

#!/usr/bin/env python3
"""Bind an entire inherited CPU15 UVM delivery profile to native evidence."""
import argparse
from collections import Counter
import gzip
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

HERE = Path(__file__).resolve()
spec = importlib.util.spec_from_file_location("uvm_pilot_archive", HERE.with_name("cpu15-inherited-uvm-pilot-evidence.py"))
helpers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helpers)
n, pilot, ROOT = helpers.n, helpers.pilot, helpers.ROOT
BASE = ROOT / "cores/cpu15/verification/inherited-uvm"


def selected(profile):
    d, original, config, runs = pilot.inventory()
    rows = [r for r in runs if r["profile"] == profile]
    if len(rows) != 430 or sum(n.is_negative(r) for r in rows) != 22:
        raise ValueError("wrong immutable UVM profile contract")
    return d, original, config, rows


def accept_db(z, entry, templates, sources):
    c = n.cov
    template = entry["template"]
    if template not in templates:
        compressed = z.read(template)
        skeleton = gzip.decompress(compressed)
        templates[template] = (c.digest(compressed), c.digest(skeleton), skeleton,
                               c.functional_index(skeleton, sources, ROOT))
    compact_sha, skeleton_sha, skeleton, index = templates[template]
    data = z.read(entry["counters"])
    if (compact_sha, skeleton_sha, c.digest(data)) != (
            entry["template_sha256"], entry["skeleton_sha256"], entry["counters_sha256"]):
        raise ValueError("encoded coverage binding does not match")
    values = c.decode_counts(data)
    raw = c.reconstruct(skeleton, values)
    if (len(raw), c.digest(raw), len(values), values.count(0)) != (
            entry["raw_bytes"], entry["raw_sha256"], entry["counter_count"], entry["zero_counters"]):
        raise ValueError("reconstructed native coverage mismatch")
    return c.functional_counts(index, values)


def validate(profile, archive):
    d, original, cfg, rows = selected(profile)
    with ZipFile(archive) as z, tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        payload = json.loads(z.read("evidence.json"))
        if (payload["profile"], payload["stage_graduation"], payload["validator_sha256"]) != (
                profile, "open", n.sha(HERE)):
            raise ValueError("unexpected profile, stale archive, or overstated gate")
        build = payload["build"]
        inputs = build["inputs"]
        if (inputs["configuration"] != cfg or build["build_fingerprint"] != n.fingerprint(inputs)
                or inputs["source_hashes"] != {n.rel(p): n.sha(p) for p in n.source_files(cfg)}
                or inputs["origin_sha256"] != n.sha(n.ORIGIN)
                or inputs["uvm_archive_sha256"] != n.sha(helpers.PIN)
                or inputs["uvm_sources"] != helpers.tar_sources()
                or build["binary"] != n.rel(n.binary_for(cfg))):
            raise ValueError("build identity or source basis differs")
        records = payload["records"]
        if [r["name"] for r in records] != [r["name"] for r in rows]:
            raise ValueError("missing or duplicated UVM outcomes")
        required = {"evidence.json"}
        for entry in records:
            name = entry["name"]
            required.update((f"logs/{name}.log", f"receipts/{name}.run.json"))
            if entry["coverage"]:
                required.update(helpers.cov_members(entry["coverage"]))
        if set(z.namelist()) != required or len(z.namelist()) != len(required):
            raise ValueError("invalid membership in UVM archive")
        for member in required:
            if member.startswith(("logs/", "receipts/")):
                target = work / member
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(z.read(member))
        totals, cov_all, cache = Counter(), {}, {}
        for row, record in zip(rows, records, strict=True):
            if record != n.validate_one(d, original, row, cfg, build, archive_root=work, coverage=False):
                raise ValueError("accepted archived outcome mismatch")
            totals[record["result"]] += 1
            if record["coverage"]:
                bins = accept_db(z, record["coverage"], cache, set(d["coverage_sources"]))
                for kind, counts in bins.items():
                    if kind in cov_all and set(cov_all[kind]) != set(counts):
                        raise ValueError("functional-bin identity differs among positive runs")
                    cov_all.setdefault(kind, Counter()).update(counts)
        if totals != {"pass": 408, "expected_failure": 22}:
            raise ValueError("outcomes do not satisfy the declared profile")
        declaration = {kind: {"hit": sum(v > 0 for v in counts.values()), "defined": len(counts),
                              "unhit": sorted(k for k, v in counts.items() if not v)}
                       for kind, counts in cov_all.items()}
    print(f"CPU15_UVM_PROFILE_ARCHIVE_PASS profile={profile} positive=408 exact_negatives=22 stage_graduation=open")
    print(json.dumps(declaration, sort_keys=True))
    return declaration


def publish(profile, archive):
    d, o, cfg, rows = selected(profile)
    local = n.check_build(cfg)
    build = {k: local[k] for k in ("inputs", "binary", "binary_sha256", "build_fingerprint")}
    records, names = [], set()
    draft = archive.with_suffix(".tmp")
    try:
        with ZipFile(draft, "w", compression=ZIP_DEFLATED, compresslevel=6) as z:
            for r in rows:
                entry = n.validate_one(d, o, r, cfg, local, coverage=False)
                records.append(entry)
                name = r["name"]
                z.write(ROOT / entry["log"], f"logs/{name}.log")
                z.writestr(f"receipts/{name}.run.json", helpers.encode(entry))
                if entry["coverage"]:
                    for member in helpers.cov_members(entry["coverage"]) - names:
                        z.write(ROOT / member, member)
                        names.add(member)
            z.writestr("evidence.json", helpers.encode(dict(profile=profile, stage_graduation="open",
                validator_sha256=n.sha(HERE), build=build, records=records)))
        validate(profile, draft)
        draft.replace(archive)
    finally:
        draft.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("publish", "validate"))
    parser.add_argument("profile", type=int, choices=range(4))
    parser.add_argument("--archive", type=Path)
    a = parser.parse_args()
    archive = a.archive or BASE / f"profile-{a.profile}-evidence.zip"
    if a.action == "publish":
        publish(a.profile, archive)
    else:
        validate(a.profile, archive)


if __name__ == "__main__":
    try:
        main()
    except (n.EvidenceError, ValueError, OSError, KeyError) as exc:
        sys.exit(f"CPU15_UVM_PROFILE_EVIDENCE_REJECT: {exc}")

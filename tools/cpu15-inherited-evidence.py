#!/usr/bin/env python3
"""Package and re-check source-bound CPU15 inherited execution logs offline."""
import argparse
from collections import Counter
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]


def load_runner(scope):
    spec = importlib.util.spec_from_file_location(
        f"cpu15_{scope}", ROOT / "tools" / f"cpu15-inherited-{scope}.py"
    )
    runner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runner)
    return runner


def dump(obj):
    return (json.dumps(obj, sort_keys=True, indent=2) + "\n").encode()


def sha(content):
    return hashlib.sha256(content).hexdigest()


def pick(runner, tier):
    data, original, runs = runner.inventory()
    return data, original, [r for r in runs if r["tier"] == tier]


def copy_build(n, build):
    if build["inputs"]["tool"]["version"].split()[:2] != ["Verilator", "5.054"]:
        raise ValueError("unexpected tool version")
    return {key: build[key] for key in ("inputs", "build_fingerprint", "binary_sha256", "binary")}


def publish(runner, tier, path):
    n = runner.native
    data, original, runs = pick(runner, tier)
    cfg = data["tiers"][tier]
    receipt = n.check_build(cfg)
    contents = {}
    records = []
    for run in runs:
        recorded = n.validate_one(data, original, run, cfg, receipt)
        name = run["name"]
        contents[f"logs/{name}.log"] = (ROOT / recorded["log"]).read_bytes()
        records.append(recorded)
    contents["evidence.json"] = dump({
        "schema_version": 1, "stage_graduation": "open", "tier": tier,
        "archive_runner_sha256": n.sha(Path(__file__)),
        "build": copy_build(n, receipt), "records": records,
    })
    path.parent.mkdir(parents=True, exist_ok=True)
    candidate = path.with_suffix(".tmp")
    try:
        with ZipFile(candidate, "w", compression=ZIP_DEFLATED, compresslevel=9) as z:
            for name, content in sorted(contents.items()):
                z.writestr(name, content)
        validate(runner, tier, candidate)
        candidate.replace(path)
    finally:
        candidate.unlink(missing_ok=True)


def validate(runner, tier, path):
    n = runner.native
    data, original, runs = pick(runner, tier)
    cfg = data["tiers"][tier]
    with ZipFile(path) as z:
        members = z.namelist()
        expected = {"evidence.json"} | {f"logs/{r['name']}.log" for r in runs}
        if len(members) != len(expected) or set(members) != expected:
            raise ValueError("archive has missing, duplicate or unexpected members")
        evidence = json.loads(z.read("evidence.json"))
        if (evidence["schema_version"], evidence["stage_graduation"], evidence["tier"],
            evidence["archive_runner_sha256"]) != (1, "open", tier, n.sha(Path(__file__))):
            raise ValueError("archive gate identity mismatch")
        build = evidence["build"]
        inputs = build["inputs"]
        binary = n.binary_for(cfg)
        if (inputs["configuration"] != cfg or build["build_fingerprint"] != n.fingerprint(inputs)
                or build["binary"] != n.rel(binary) or inputs["origin_sha256"] != n.sha(n.ORIGIN)
                or not re.fullmatch(r"[0-9a-f]{64}", build["binary_sha256"])):
            raise ValueError("archived build/configuration identity mismatch")
        sources = {n.rel(p): n.sha(p) for p in n.source_files(cfg)}
        if inputs["source_hashes"] != sources:
            raise ValueError("archived RTL or fixture source changed")
        copy_build(n, build)
        records = evidence["records"]
        if len(records) != len(runs):
            raise ValueError("archive lacks complete selected tier")
        counts = Counter()
        for run, record in zip(runs, records, strict=True):
            name = run["name"]
            log = z.read(f"logs/{name}.log")
            expected_result = "expected_failure" if n.is_negative(run) else "pass"
            if (record["name"] != name or record["campaign"] != run["campaign"]
                    or record["origin_name"] != run["origin_name"]
                    or record["profile"] != run["profile"]
                    or record["origin_contract_sha256"] != n.fingerprint(run["origin_contract"])
                    or record["command"] != n.command_for(run, binary)
                    or record["binary_sha256"] != build["binary_sha256"]
                    or record["build_fingerprint"] != build["build_fingerprint"]
                    or record["log_sha256"] != sha(log) or record["result"] != expected_result
                    or record["coverage"] is not None):
                raise ValueError(f"receipt mismatch: {name}")
            runners = [n.THIS, ROOT / "tools/cpu13.py", ROOT / "tools/cpu13_evidence.py",
                       ROOT / "tools/cpu14-inherited-coverage.py"]
            if record["runner_hashes"] != {n.rel(p): n.sha(p) for p in runners}:
                raise ValueError("acceptance checker set changed")
            exact = runner.validate_log(original, run, log.decode(), record["status"], cfg["profile_instances"])
            if exact != record["observations"]:
                raise ValueError(f"oracle observations changed: {name}")
            counts[expected_result] += 1
    print(f"CPU15_ARCHIVE_PASS {tier} positives={counts['pass']} "
          f"exact_negatives={counts['expected_failure']} stage_graduation=open")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=("publish", "validate"))
    p.add_argument("scope", choices=("backend", "platform"))
    p.add_argument("--tier", nargs="+")
    args = p.parse_args()
    runner = load_runner(args.scope)
    tiers = args.tier or runner.TIERS
    if not set(tiers) <= set(runner.TIERS):
        p.error("unexpected tier")
    for tier in tiers:
        path = runner.BASE / f"{tier}-evidence.zip"
        if args.action == "publish":
            publish(runner, tier, path)
        else:
            validate(runner, tier, path)


if __name__ == "__main__":
    try:
        main()
    except (KeyError, ValueError, OSError) as exc:
        sys.exit(f"CPU15_INHERITED_EVIDENCE_REJECT: {exc}")

#!/usr/bin/env python3
"""Fail-closed, archive-only index of all declared inherited CPU15 outcomes."""
import argparse
from collections import Counter
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys
from zipfile import ZipFile

HERE = Path(__file__).resolve()
ROOT = HERE.parents[1]
BASE = ROOT / "cores/cpu15/verification"
OUT = BASE / "inherited-compatibility.json"

def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


n = load("native", HERE.with_name("cpu14-inherited.py"))
u = load("aggregate", HERE.with_name("cpu15-inherited-uvm-aggregate.py"))
native_archive = load("native_archive", HERE.with_name("cpu15-inherited-evidence.py"))
single = load("single", HERE.with_name("cpu15-inherited-core.py"))
CORE = BASE / "inherited-core"
TOOLS = HERE.parent


def valid_sha(value):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value)


def archive_records(path):
    with ZipFile(path) as z:
        body = json.loads(z.read("evidence.json"))
    if body["stage_graduation"] != "open":
        raise ValueError("overstated archived graduation")
    return body["records"]


def collect(verify_archives):
    inherited, original = n.manifest()
    contract = {r["name"]: r for r in inherited["runs"] + inherited["adapter_controls"]}
    if len(contract) != 2451:
        raise ValueError("wrong inherited requirement inventory")
    accepted, sources = {}, {}
    sources[n.rel(HERE)] = n.sha(HERE)

    def record(path, class_name, rows):
        sources[n.rel(path)] = n.sha(path)
        for row in rows:
            key = row["name"]
            expected = contract.get(key)
            if key in accepted or expected is None:
                raise ValueError("duplicate or unexpected inherited result " + key)
            result = "expected_failure" if n.is_negative(expected) else "pass"
            origin = row.get("original_contract", row.get("origin_contract_sha256"))
            if (row["result"] != result or origin != n.fingerprint(expected["origin_contract"])
                    or not valid_sha(row["log_sha256"])):
                raise ValueError("inherited result no longer matches its exact original contract: " + key)
            accepted[key] = (class_name, result)

    reused = BASE / "inherited-backend/component-reuse.json"
    prior = n.read(reused)
    if prior["claims_cpu15_execution"] or prior["simulation_runs"] or prior["stage_graduation"] != "open":
        raise ValueError("isolated predecessor results overstated")
    if verify_archives:
        subprocess.run([sys.executable, str(TOOLS / "cpu15-inherited-component-audit.py"),
                        "validate"], cwd=ROOT, check=True)
    record(reused, "retained_component", prior["records"])

    for scope, folder in (("backend", "inherited-backend"), ("platform", "inherited-platform")):
        runner = native_archive.load_runner(scope)
        for tier in runner.TIERS:
            p = BASE / folder / f"{tier}-evidence.zip"
            if verify_archives:
                native_archive.validate(runner, tier, p)
            record(p, scope, archive_records(p))

    _, _, single_rows = single.inventory()
    for tier in single.TIERS:
        full = CORE / f"{tier}-evidence.zip"
        compact = CORE / f"{tier}-ledger.json"
        if compact.is_file():
            ledger = n.read(compact)
            if (ledger["stage_graduation"] != "open" or ledger["archive"] != full.name
                    or not valid_sha(ledger["archive_sha256"])):
                raise ValueError("unbound compact native ledger")
            expected_names = [r["name"] for r in single_rows if r["tier"] == tier]
            if [r["name"] for r in ledger["results"]] != expected_names:
                raise ValueError("wrong compact native scope")
            if verify_archives:
                if n.sha(full) != ledger["archive_sha256"]:
                    raise ValueError("compact native archive hash mismatch")
                native_archive.validate(single, tier, full)
                by_name = {r["name"]: r for r in archive_records(full)}
                for r in ledger["results"]:
                    raw = by_name[r["name"]]
                    if any(r[k] != raw[k] for k in ("origin_contract_sha256", "log_sha256", "result")):
                        raise ValueError("compact native outcome is not the accepted archive record")
            record(compact, "single_hart_native", ledger["results"])
        else:
            if verify_archives:
                native_archive.validate(single, tier, full)
            record(full, "single_hart_native", archive_records(full))

    aggregate = BASE / "inherited-uvm/aggregate-ledger.json"
    verified_uvm = u.aggregate()
    if n.read(aggregate) != verified_uvm:
        raise ValueError("stale aggregate UVM result")
    sources[n.rel(aggregate)] = n.sha(aggregate)
    for p in range(4):
        path = BASE / "inherited-uvm" / f"profile-{p}-ledger.json"
        record(path, "inherited_uvm", n.read(path)["results"])
    if accepted.keys() != contract.keys():
        missing = sorted(contract.keys() - accepted.keys())
        raise ValueError(f"inherited compatibility not closed: {len(missing)} missing; {missing[:3]}")
    groups = {}
    for group, result in accepted.values():
        groups.setdefault(group, Counter())[result] += 1
    expected_counts = {
        "retained_component": {"pass": 162, "expected_failure": 33},
        "backend": {"pass": 24, "expected_failure": 8},
        "platform": {"pass": 192, "expected_failure": 24},
        "single_hart_native": {"pass": 280, "expected_failure": 8},
        "inherited_uvm": {"pass": 1632, "expected_failure": 88},
    }
    if groups != expected_counts:
        raise ValueError("wrong expected inherited outcome totals by original scope")
    return dict(scope="CPU15 policy inherited compatibility with CPU15 speculation disabled",
                stage_graduation="open", canonical_outcomes=len(accepted), original_core_id="CPU14",
                retained_component_outcomes=195, cpu15_canonical_outcomes=len(accepted)-195,
                additional_width_outcomes=16, combined_ordinary_per_uvm_profile=144,
                sources=sources, groups=groups)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=("publish", "validate"))
    a = p.parse_args()
    data = collect(verify_archives=a.action == "publish")
    if a.action == "publish":
        OUT.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
    elif n.read(OUT) != data:
        raise ValueError("stored inherited compatibility index changed")
    print("CPU15_INHERITED_COMPATIBILITY_PASS canonical=2451 width=16 stage_graduation=open")


if __name__ == "__main__":
    try:
        main()
    except (n.EvidenceError, OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f"CPU15_INHERITED_COMPATIBILITY_REJECT: {exc}")

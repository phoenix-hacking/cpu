#!/usr/bin/env python3
"""Revalidate unchanged isolated CPU14 evidence without crediting CPU15 RTL."""
import argparse
from collections import Counter
import importlib.util
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
THIS = Path(__file__).resolve()
OUT = ROOT / "cores/cpu15/verification/inherited-backend/component-reuse.json"
spec = importlib.util.spec_from_file_location("inherited14", ROOT / "tools/cpu14-inherited.py")
n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(n)


def audit():
    source, original = n.manifest()
    evidence = n.BASE / "evidence"
    summary_path = evidence / "summary.json"
    summary = n.read(summary_path)
    if (summary["manifest_sha256"] != n.sha(n.MANIFEST) or
            summary["origin_manifest_sha256"] != n.sha(n.ORIGIN)):
        raise ValueError("archived parent inventory mismatch")
    by_name = {r["name"]: r for r in summary["runs"]}
    if len(by_name) != len(summary["runs"]):
        raise ValueError("duplicate parent archive receipt")
    subset = [r for r in source["runs"] if source["tiers"][r["tier"]]["mapped_actual_path"]
              == "unchanged_isolated_component"]
    if len(subset) != 195 or any(r["profile"] is not None for r in subset):
        raise ValueError("wrong original isolated outcome set")
    groups = {}
    per_tier = {}
    records = []
    for run in subset:
        tier = run["tier"]
        config = n.normalized_config(source, tier)
        group = config["build_group"]
        if group not in groups:
            path = evidence / "builds" / f"{group}.build.json"
            build = n.read(path)
            inputs = build["inputs"]
            input_files = {n.rel(p): n.sha(p) for p in n.source_files(config)}
            if (summary["builds"][group] != build or inputs["configuration"] != config
                    or inputs["source_hashes"] != input_files
                    or inputs["origin_sha256"] != n.sha(n.ORIGIN)
                    or build["build_fingerprint"] != n.fingerprint(inputs)):
                raise ValueError(f"isolated build/source mismatch: {group}")
            if any(path.startswith("cores/cpu15/") for path in input_files):
                raise ValueError("cannot retain an earlier receipt for a CPU15 build")
            groups[group] = build
        record = n.validate_one(source, original, run, config, groups[group],
                                coverage=False, archive_root=evidence)
        if by_name[run["name"]] != record:
            raise ValueError("isolated parent summary differs from native receipt")
        per_tier.setdefault(tier, Counter())[record["result"]] += 1
        records.append({key: record[key] for key in (
            "name", "log_sha256", "origin_contract_sha256", "build_fingerprint", "result")})
    counts = Counter(r["result"] for r in records)
    if counts != {"pass": 162, "expected_failure": 33}:
        raise ValueError("isolated parent accepted outcome counts changed")
    return {
        "schema_version": 1,
        "status": "pass",
        "scope": "retained original isolated component fixtures only",
        "claims_cpu15_execution": False,
        "stage_graduation": "open",
        "simulation_runs": 0,
        "source_hashes": {n.rel(p): n.sha(p) for p in (THIS, n.THIS, summary_path, n.MANIFEST, n.ORIGIN)},
        "build_groups": len(groups),
        "counts": counts,
        "tiers": per_tier,
        "records": records,
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=("publish", "validate"))
    args = p.parse_args()
    audited = audit()
    if args.action == "publish":
        OUT.write_text(json.dumps(audited, sort_keys=True, indent=2) + "\n")
    elif n.read(OUT) != audited:
        raise ValueError("isolated reuse receipt is stale, missing or changed")
    print("CPU15_COMPONENT_REUSE_AUDIT_PASS positive=162 exact_negatives=33"
          " cpu15_executions=0 stage_graduation=open")


if __name__ == "__main__":
    try:
        main()
    except (n.EvidenceError, KeyError, ValueError, OSError) as exc:
        sys.exit(f"CPU15_COMPONENT_REUSE_REJECT: {exc}")

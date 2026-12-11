#!/usr/bin/env python3
"""Check the published inherited UVM and width ledgers without running tests."""
import argparse
from collections import Counter
import importlib.util
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BASE = ROOT / "cores/cpu15/verification/inherited-uvm"
WIDTH = ROOT / "cores/cpu15/verification/inherited-uvm-width/width-ledger.json"
OUTPUT = BASE / "aggregate-ledger.json"
spec = importlib.util.spec_from_file_location("aggregate_uvm", ROOT / "tools/cpu15-inherited-uvm.py")
pilot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pilot)
n = pilot.native


def sha_valid(s):
    return isinstance(s, str) and re.fullmatch(r"[0-9a-f]{64}", s) is not None


def aggregate():
    d, original, cfg, expected = pilot.inventory()
    source_hashes = {n.rel(p): n.sha(p) for p in n.source_files(cfg)}
    width = n.read(WIDTH)
    exact_rtl = {p: h for p, h in source_hashes.items() if p.startswith("cores/cpu15/rtl/")}
    if width["rtl_sources"] != exact_rtl or width["stage_graduation"] != "open":
        raise ValueError("width archive and canonical UVM do not share exact CPU15 RTL")
    if not sha_valid(width["archive_sha256"]):
        raise ValueError("unbound width archive")
    width_counts = Counter(r["exact_result"] for r in width["outcomes"])
    if width_counts != {"pass": 8, "expected_failure": 8}:
        raise ValueError("width outcome inventory changed")
    unions = {u["profile"]: u for u in width["unions"]}
    if len(unions) != 4 or len(width["unions"]) != 4 or set(unions) != set(range(4)):
        raise ValueError("missing or duplicate profile union")
    names = ("centralized", "banked", "clustered", "steered")
    profiles = {}
    build = None
    for p, name in enumerate(names):
        path = BASE / f"profile-{p}-ledger.json"
        data = n.read(path)
        reference = [row for row in expected if row["profile"] == p]
        recs = data["results"]
        if ([r["name"] for r in recs] != [r["name"] for r in reference] or
                data["profile"] != p or data["stage_graduation"] != "open"
                or data["source_hashes"] != source_hashes or not sha_valid(data["raw_archive_sha256"])):
            raise ValueError(f"{name} ledger scope, source, or case mismatch")
        this_build = (data["build_fingerprint"], data["binary_sha256"], data["archive_validator_sha256"])
        if not all(map(sha_valid, this_build)) or build not in (None, this_build):
            raise ValueError("canonical UVM profiles were not bound to the same build")
        build = this_build
        outcomes = Counter()
        for record, row in zip(recs, reference, strict=True):
            neg = n.is_negative(row)
            status = "expected_failure" if neg else "pass"
            valid_coverage = (record["raw_coverage_sha256"] is None if neg
                              else sha_valid(record["raw_coverage_sha256"]))
            if (record["result"] != status or record["original_contract"] != n.fingerprint(row["origin_contract"])
                    or not sha_valid(record["log_sha256"])
                    or not valid_coverage):
                raise ValueError(f"original UVM record binding differs: {row['name']}")
            outcomes[status] += 1
        if outcomes != {"pass": 408, "expected_failure": 22} or outcomes != data["outcomes"]:
            raise ValueError("per-profile expected counts changed")
        cov, u = data["functional_bins"], unions[p]
        if (cov["illegal"]["hit"] or u["native_ledger_sha256"] != n.sha(path)
                or u["defined"] != 144 or u["union_ordinary"] != 144 or u["unhit"]
                or u["native_ordinary"] != cov["ordinary"]["hit"] or u["stage_graduation"] != "open"):
            raise ValueError(f"{name} canonical/supplement coverage union differs")
        profiles[name] = dict(positive=outcomes["pass"], exact_negatives=outcomes["expected_failure"],
            native_ordinary=u["native_ordinary"], width_ordinary=u["width_ordinary"],
            combined_ordinary=u["union_ordinary"], illegal_hit=0, ledger_sha256=n.sha(path))
    return dict(scope="inherited CPU15 policy UVM; value prediction and runahead disabled",
                stage_graduation="open", inputs_validator_sha256=n.sha(Path(__file__)),
                build_fingerprint=build[0], binary_sha256=build[1],
                coverage_defined=144, totals=dict(canonical_positive=1632, canonical_exact_negatives=88,
                width_positive=8, width_exact_negatives=8), width_ledger_sha256=n.sha(WIDTH), profiles=profiles)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("action", choices=("publish", "validate"))
    arg = ap.parse_args()
    record = aggregate()
    if arg.action == "publish":
        OUTPUT.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
    elif n.read(OUTPUT) != record:
        raise ValueError("stored aggregate differs from the published source-bound ledger")
    print("CPU15_INHERITED_UVM_AGGREGATE_PASS canonical=1720 width=16 profiles=4 ordinary=144/144 stage_graduation=open")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError) as exc:
        sys.exit(f"CPU15_INHERITED_UVM_AGGREGATE_REJECT: {exc}")

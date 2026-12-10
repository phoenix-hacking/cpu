#!/usr/bin/env python3
"""Check qualification-software rejection using actual new campaign records.

These checks do not execute processor binaries and earn no RTL coverage credit.
Run after the new partition receipts exist; --archive also exercises the final
ZIP validator with internally rehashed semantic corruptions.
"""
from __future__ import annotations

import argparse
import copy
import importlib.util
import json
from pathlib import Path
import re
import tempfile
import zipfile

BASE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("cpu15_closure_evidence_checks", BASE / "run.py")
campaign = importlib.util.module_from_spec(spec)
spec.loader.exec_module(campaign)


def rejected(function, label, expected):
    try:
        function()
    except ValueError as error:
        if not re.search(expected, str(error)):
            raise AssertionError(label + ": wrong rejection: " + str(error)) from error
    else:
        raise AssertionError(label + ": corrupted record was accepted")


def parser_checks(manifest):
    positives = negatives = checks = 0
    for run in manifest["runs"]:
        path = campaign.BUILD / "receipts" / (run["name"] + ".json")
        if not path.is_file():
            continue
        receipt = campaign.read(path)
        text = campaign.safe(receipt["execution"]["log"]).read_text()
        config = campaign.configuration(manifest, run["build"])
        observed = campaign.outcome(text, run, config)
        assert observed == receipt["observations"], run["name"]
        begin = next(line for line in text.splitlines() if line.startswith(config["begin"] + " "))
        rejected(lambda: campaign.outcome(begin + "\n" + text, run, config),
                 "duplicate start", "Wrong or duplicate execution identity")
        bad_seed = text.replace(begin, begin.replace("seed=" + str(run["seed"]),
                                                    "seed=" + str(run["seed"] + 1)), 1)
        rejected(lambda: campaign.outcome(bad_seed, run, config),
                 "wrong seed", "Wrong or duplicate execution identity")
        rejected(lambda: campaign.outcome(text + "\n%Error: unrelated independent failure\n", run, config),
                 "unrelated native failure", "Positive execution failed|Additional unrelated native failure")
        checks += 3
        if run.get("fatal_id"):
            negatives += 1
            bad = text.replace(run["fatal_id"], "CPU15_WRONG_CHECKER", 1)
            rejected(lambda: campaign.outcome(bad, run, config),
                     "wrong negative checker", "Missing or ambiguous exact independent checker")
            bad = text + "\n" + config["pass"] + " seed=" + str(run["seed"]) + "\n"
            rejected(lambda: campaign.outcome(bad, run, config),
                     "negative also passes", "Negative execution printed a positive completion")
            checks += 2
        else:
            positives += 1
            passed = next(line for line in text.splitlines() if line.startswith(config["pass"] + " "))
            rejected(lambda: campaign.outcome(text + "\n" + passed + "\n", run, config),
                     "duplicate completion", "Missing or duplicate positive result")
            rejected(lambda: campaign.outcome(text.replace(passed, ""), run, config),
                     "missing completion", "Missing or duplicate positive result")
            exact = {**config.get("exact", {}), **run.get("exact", {})}
            key, value = next(iter(exact.items()))
            changed = re.sub(r"\b" + re.escape(key) + "=" + str(value) + r"\b",
                             key + "=" + str(value + 1), passed, count=1)
            rejected(lambda: campaign.outcome(text.replace(passed, changed), run, config),
                     "wrong exact metric", "Wrong exact observation")
            checks += 3
    assert positives > 0 and negatives > 0, "Run at least one real positive and exact negative first"
    print(f"CPU15_CLOSURE_PARSER_NEGATIVES_PASS positive_logs={positives} negative_logs={negatives} checks={checks}")


def archive_checks(manifest):
    original_certificate, original_archive = campaign.CERTIFICATE, campaign.ARCHIVE
    original = campaign.read(original_certificate)
    with zipfile.ZipFile(original_archive) as source:
        originals = {name: source.read(name) for name in source.namelist()}
    positive = next(row for row in manifest["runs"] if not row.get("fatal_id"))
    receipt_path = campaign.rel(campaign.BUILD / "receipts" / (positive["name"] + ".json"))
    source_path = next(path for path in original["source_hashes"] if path.endswith(".sv"))

    def unchanged(record, files):
        pass

    def wrong_metric(record, files):
        receipt = json.loads(files[receipt_path])
        config = campaign.configuration(manifest, positive["build"])
        exact = {**config.get("exact", {}), **positive.get("exact", {})}
        key, value = next(iter(exact.items()))
        log = receipt["execution"]["log"]
        lines = files[log].decode().splitlines()
        for i, line in enumerate(lines):
            if line.startswith(config["pass"] + " "):
                lines[i] = re.sub(r"\b" + re.escape(key) + "=" + str(value) + r"\b",
                                  key + "=" + str(value + 1), line, count=1)
        files[log] = ("\n".join(lines) + "\n").encode()
        receipt["execution"]["log_sha256"] = campaign.digest(files[log])
        receipt["observations"][key] = value + 1
        files[receipt_path] = (json.dumps(receipt, sort_keys=True) + "\n").encode()

    def missing_run(record, files):
        del files[receipt_path]

    def changed_source(record, files):
        files[source_path] += b"\n// altered source snapshot\n"

    def extra_artifact(record, files):
        files["build/cpu15-closure/unlisted.txt"] = b"unlisted artifact\n"

    def wrong_checker_software(record, files):
        receipt = json.loads(files[receipt_path])
        key = next(iter(receipt["helper_hashes"]))
        receipt["helper_hashes"][key] = "0" * 64
        files[receipt_path] = (json.dumps(receipt, sort_keys=True) + "\n").encode()

    cases = [
        ("valid-relocated", unchanged, None),
        ("self-consistent-wrong-metric", wrong_metric, "Wrong exact observation"),
        ("missing-required-run", missing_run, "Missing or extra receipt inventory"),
        ("changed-source-snapshot", changed_source, "Archived source changed"),
        ("extra-unclaimed-artifact", extra_artifact, "Altered or overstated qualification certificate"),
        ("changed-checker-software", wrong_checker_software, "Changed native run/checker identity"),
    ]
    try:
        with tempfile.TemporaryDirectory(dir=campaign.ROOT / "build", prefix="cpu15-evidence-tests-") as directory:
            temp = Path(directory)
            campaign.CERTIFICATE, campaign.ARCHIVE = temp / "evidence.json", temp / "evidence-run.zip"
            for name, alter, expected in cases:
                record, files = copy.deepcopy(original), dict(originals)
                alter(record, files)
                record["artifacts"] = {path: {"sha256": campaign.digest(data), "bytes": len(data)}
                                       for path, data in sorted(files.items())}
                with zipfile.ZipFile(campaign.ARCHIVE, "w", zipfile.ZIP_DEFLATED, compresslevel=1) as archive:
                    for path, data in files.items():
                        archive.writestr(path, data)
                record["archive"] = {"path": campaign.rel(campaign.ARCHIVE),
                                     "sha256": campaign.sha(campaign.ARCHIVE),
                                     "bytes": campaign.ARCHIVE.stat().st_size}
                campaign.save(campaign.CERTIFICATE, record)
                if expected is None:
                    campaign.validate(manifest, check_legacy=False)
                else:
                    rejected(lambda: campaign.validate(manifest, check_legacy=False), name, expected)
                print("CPU15_CLOSURE_ARCHIVE_CONTROL_PASS " + name)
    finally:
        campaign.CERTIFICATE, campaign.ARCHIVE = original_certificate, original_archive


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", action="store_true")
    args = parser.parse_args()
    manifest = campaign.manifest()
    parser_checks(manifest)
    if args.archive:
        archive_checks(manifest)


if __name__ == "__main__":
    main()

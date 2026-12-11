#!/usr/bin/env python3
"""Offline fail-closed checks for the inherited CPU15 archive validator."""
import argparse
import importlib.util
import json
from pathlib import Path
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("evidence", here / "cpu15-inherited-evidence.py")
evidence = importlib.util.module_from_spec(spec)
spec.loader.exec_module(evidence)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scope", choices=("backend", "platform"))
    parser.add_argument("tier")
    args = parser.parse_args()
    runner = evidence.load_runner(args.scope)
    if args.tier not in runner.TIERS:
        parser.error("tier does not match scope")
    archive = runner.BASE / f"{args.tier}-evidence.zip"
    evidence.validate(runner, args.tier, archive)
    with ZipFile(archive) as z:
        original = {name: z.read(name) for name in z.namelist()}

    def drop(members, ledger, name):
        members.pop(name)

    def change_top(members, ledger, name):
        build = ledger["build"]
        build["inputs"]["configuration"]["mapped_actual_path"] = "cpu14_qualified_backend"
        build["build_fingerprint"] = runner.native.fingerprint(build["inputs"])
        for rec in ledger["records"]:
            rec["build_fingerprint"] = build["build_fingerprint"]

    def change_profile(members, ledger, name):
        text = members[name]
        marker = (b"CPU15_INHERITED_BACKEND_PROFILE profile="
                  if args.scope == "backend" else b"CPU15_INHERITED_PLATFORM_PROFILE profile=")
        assert marker + b"0 " in text
        members[name] = text.replace(marker + b"0 ", marker + b"1 ", 1)
        ledger["records"][0]["log_sha256"] = evidence.sha(members[name])

    def fake_credit(members, ledger, name):
        ledger["stage_graduation"] = "pass"

    controls = ((drop, "missing"), (change_top, "configuration"),
                (change_profile, "actual"), (fake_credit, "identity"))
    with tempfile.TemporaryDirectory() as directory:
        for mutant, reason in controls:
            members = original.copy()
            ledger = json.loads(members["evidence.json"])
            first_name = ledger["records"][0]["name"]
            mutant(members, ledger, f"logs/{first_name}.log")
            members["evidence.json"] = evidence.dump(ledger)
            destination = Path(directory) / f"{mutant.__name__}.zip"
            with ZipFile(destination, "w", compression=ZIP_DEFLATED) as z:
                for name, byte_content in members.items():
                    z.writestr(name, byte_content)
            try:
                evidence.validate(runner, args.tier, destination)
            except (runner.native.EvidenceError, ValueError) as err:
                if reason not in str(err):
                    raise AssertionError(f"{mutant.__name__}: wrong rejection: {err}") from err
            else:
                raise AssertionError(f"validator accepted {mutant.__name__}")
    print(f"CPU15_INHERITED_ARCHIVE_CONTROLS_PASS {args.tier} controls={len(controls)}")


if __name__ == "__main__":
    main()

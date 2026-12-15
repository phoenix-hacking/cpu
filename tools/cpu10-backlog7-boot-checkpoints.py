#!/usr/bin/env python3
"""Retain and check finished CPU10 boot segments without claiming OS closure.

Only completed return-75 checkpoints are eligible. The original boot validator
remains the sole G009 acceptance path; these progress records always close no
requirements and never contain the private simulator state or entropy-bearing
DTB. Each completed log and snapshot is immutable after publication.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "cores/cpu10/verification/backlog7/boot"
SNAPSHOTS = OUT / "checkpoints"
SCOPE = ("Completed contiguous execution checkpoints only; CPU10-G009 remains open until complete kernel, "
         "both-hart userspace, synchronization, negative, and archive checks pass.")

spec = importlib.util.spec_from_file_location("cpu10_boot_archive", ROOT / "tools/cpu08-10-backlog7-boot.py")
boot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(boot)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(path):
    return json.loads(Path(path).read_text())


def digest(data):
    return hashlib.sha256(data).hexdigest()


def validate_run(run, directory):
    require(run["cpu"] == 10 and run["status"] == "running" and "returncode" not in run,
            "Progress archive must remain incomplete, never claim final acceptance")
    boot.check_build(10, run["build"])
    require(run["build"] == read(OUT / "build-record.json"), "Changed simulator build receipt")
    profile = run["guest_profile"]
    require(profile == "verification/backlog6/boot/guest2" and
            run["profile_source_hashes"] == boot.profile_sources(10, profile), "Changed configured SMP guest")
    boot.check_config(10, profile, (OUT / "kernel.config").read_text())
    audit = OUT / "upstream-source-audit.json"
    boot.check_upstream(read(audit))
    require(run["upstream_audit_sha256"] == digest(audit.read_bytes()), "Changed upstream source identity")
    identities = {Path(name.strip()).name: value for value, name in
                  (line.split(maxsplit=1) for line in (OUT / "guest-inputs.sha256").read_text().splitlines())}
    for field, name in (("firmware_sha256", "fw_payload.bin"), ("dtb_sha256", "board.dtb"),
                        ("kernel_sha256", "Image")):
        require(boot.HEX.fullmatch(run[field]) and identities[name] == run[field], "Changed executed guest identity")
    segments = run["segments"]
    require(bool(segments), "No completed checkpoint exists yet")
    first = segments[0]["command"]
    image_bytes, maximum, quantum = boot.command_parameters(10, first)
    raw = b""
    for index, item in enumerate(segments, 1):
        require(item["index"] == index and item["returncode"] == 75, "Missing, reordered or unfinished checkpoint")
        require(item["command"] == first + (["+RESUME"] if index > 1 else []),
                "Changed execution command or duplicate cold reset")
        previous = segments[index - 2]["saved_checkpoint_sha256"] if index > 1 else None
        require(item["resume_checkpoint_sha256"] == previous and boot.HEX.fullmatch(item["saved_checkpoint_sha256"]),
                "Broken checkpoint content chain")
        name = item["log"]
        require(re.fullmatch(r"segment-\d+\.log", name), "Unsafe segment log path")
        data = (directory / name).read_bytes()
        require(digest(data) == item["log_sha256"], "Changed completed raw output")
        text = data.decode().replace("\r", "")
        require(boot.CHECKPOINT.findall(text) == [str(index * quantum)] and text.count("BOOT_CHECKPOINT") == 1,
                "Wrong elapsed-cycle checkpoint or missing save")
        require(not any(t in text for t in ("%Fatal:", "%Error:", "Aborting", "CHECKED BACKLOG5_LINUX", "$finish")),
                "Failed or completed execution cannot be an in-progress checkpoint")
        raw += data
    require(len(segments) * quantum < maximum, "Checkpoint exceeds execution watchdog")
    require(digest(raw) == run["log_sha256"], "Wrong ordered aggregate console")
    inputs = boot.BOOT_INPUTS.findall(raw.decode().replace("\r", ""))
    require(len(inputs) == 1 and list(map(int, inputs[0][:3])) == [10, 2, image_bytes] and
            int(inputs[0][3]) >= 40, "Wrong or repeated cold-boot input record")
    return raw, len(segments) * quantum


def validate(snapshot, directory=SNAPSHOTS):
    require(snapshot["schema_version"] == 1 and snapshot["cpu"] == 10 and snapshot["status"] == "in_progress" and
            snapshot["requirements_closed"] == [] and snapshot["scope"] == SCOPE, "Wrong partial-evidence scope")
    raw, cycles = validate_run(snapshot["execution"], directory)
    count = len(snapshot["execution"]["segments"])
    require(snapshot["completed_cycles"] == cycles and snapshot["console_file"] == f"console-through-{count:06}.log" and
            snapshot["console_sha256"] == digest(raw), "Wrong checkpoint observations")
    require((directory / snapshot["console_file"]).read_bytes() == raw, "Changed retained aggregate console")
    return cycles


def retain(path, data):
    if path.exists():
        require(path.read_bytes() == data, "Finished checkpoint is immutable: " + str(path))
    else:
        path.write_bytes(data)


def archive(execution):
    run = read(execution / "run.json")
    raw, cycles = validate_run(run, execution)
    boot.check_build(10, run["build"], run["segments"][0]["command"][0])
    SNAPSHOTS.mkdir(parents=True, exist_ok=True)
    for item in run["segments"]:
        retain(SNAPSHOTS / item["log"], (execution / item["log"]).read_bytes())
    count = len(run["segments"])
    name = f"console-through-{count:06}.log"
    retain(SNAPSHOTS / name, raw)
    snapshot = {"schema_version": 1, "cpu": 10, "status": "in_progress", "requirements_closed": [],
                "completed_cycles": cycles, "execution": run, "console_file": name,
                "console_sha256": digest(raw), "scope": SCOPE}
    path = SNAPSHOTS / f"run-through-{count:06}.json"
    retain(path, (json.dumps(snapshot, sort_keys=True, indent=2) + "\n").encode())
    validate(snapshot)
    print(f"PASS CPU10 immutable checkpoint archive: {count} segments, {cycles} cycles; no requirement closed")


def check():
    files = sorted(SNAPSHOTS.glob("run-through-*.json"))
    require(bool(files), "No archived CPU10 progress snapshots")
    for path in files:
        validate(read(path))
    print(f"PASS CPU10 checkpoint archives: {len(files)} immutable snapshots; no requirement closed")
    return read(files[-1])


def self_test():
    original = check()
    variants = []
    for field, value in (("status", "pass"), ("requirements_closed", ["CPU10-G009"]),
                         ("completed_cycles", 0), ("console_sha256", "0" * 64)):
        changed = copy.deepcopy(original)
        changed[field] = value
        variants.append(changed)
    for field, value in (("status", "pass"), ("firmware_sha256", "0" * 64),
                         ("log_sha256", "0" * 64), ("segments", []), ("profile_source_hashes", {})):
        changed = copy.deepcopy(original)
        changed["execution"][field] = value
        variants.append(changed)
    for field, value in (("index", 99), ("returncode", 0), ("resume_checkpoint_sha256", "0" * 64),
                         ("log_sha256", "0" * 64), ("command", [])):
        changed = copy.deepcopy(original)
        changed["execution"]["segments"][0][field] = value
        variants.append(changed)
    for changed in variants:
        try:
            validate(changed)
        except (ValueError, KeyError, TypeError, IndexError):
            continue
        raise ValueError("Damaged checkpoint or false closure was accepted")
    print(f"PASS CPU10 checkpoint damaged-evidence controls={len(variants)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("archive", "check", "self-test"))
    parser.add_argument("--execution", type=Path)
    args = parser.parse_args()
    if args.action == "archive":
        require(args.execution, "--execution is required")
        archive(args.execution.resolve())
    elif args.action == "check":
        check()
    else:
        self_test()


if __name__ == "__main__":
    main()

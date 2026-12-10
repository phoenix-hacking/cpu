#!/usr/bin/env python3
"""Rehash-consistent negative controls for the CPU15 explorer evidence parser."""
import copy
import gzip
import importlib.util
from pathlib import Path
import re

BASE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("cpu15_explorer_validator", BASE / "run.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)

def reject(label, transform):
    record = copy.deepcopy(original_record)
    files = copy.deepcopy(original_files)
    transform(record, files)
    # Artifact hashes are recomputed so corruption is caught semantically.
    record["files"] = {name: {"sha256": runner.digest(data), "bytes": len(data)} for name, data in files.items()}
    try:
        runner.validate_record(record, files)
    except (ValueError, KeyError):
        print("CPU15_EC_VALIDATOR_REJECT " + label)
    else:
        raise SystemExit("Validator accepted corrupt evidence: " + label)

runner.validate()
_, original_record, original_files = runner.load_archive()

def missing_cell(record, files):
    data = files["logs/seed1.log"].decode()
    files["logs/seed1.log"] = re.sub(r"^CPU15_EC_CELL id=0 .*\n", "", data, count=1, flags=re.M).encode()

def changed_coordinate(record, files):
    files["logs/seed1.log"] = files["logs/seed1.log"].replace(b"coordinates=0,0,0,0 ", b"coordinates=0,0,0,1 ", 1)

def unhit_native_bin(record, files):
    path = "coverage/seed1.dat.gz"
    text = gzip.decompress(files[path]).decode()
    lines = text.splitlines()
    index = next(i for i, line in enumerate(lines) if "cells[0]" in line)
    lines[index] = lines[index][:-1] + "0"
    files[path] = gzip.compress(("\n".join(lines) + "\n").encode(), mtime=0)

def unrelated_fatal(record, files):
    path = "logs/source0_poison.log"
    files[path] = files[path].replace(b"CPU15_EC_POISON", b"CPU15_EC_CONTROL")

def ineffective_mutation(record, files):
    m = runner.manifest()
    files["variants/source0_poison.sv"] = (runner.ROOT / m["mutations"]["source0_poison"]["source"]).read_bytes()

def extra_member(record, files):
    files["unexecuted_extra.log"] = b"not part of the declared campaign\n"

def changed_invocation(record, files):
    record["runs"][0]["command"][1] = "+SEED=99"

for label, transform in [
    ("missing_product", missing_cell), ("changed_coordinate", changed_coordinate),
    ("unhit_native_bin", unhit_native_bin), ("unrelated_negative", unrelated_fatal),
    ("ineffective_mutation", ineffective_mutation), ("extra_archive_member", extra_member),
    ("changed_run_command", changed_invocation),
]:
    reject(label, transform)
print("CPU15_EC_VALIDATOR_PASS controls=7")

#!/usr/bin/env python3
"""Semantic corruption controls for actual-adapter pressure evidence."""
import copy
import gzip
import importlib.util
from pathlib import Path
import re

BASE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("cpu15_adapter_pressure_validator",BASE/"run.py")
runner=importlib.util.module_from_spec(spec);spec.loader.exec_module(runner)
runner.validate();_,original_record,original_files=runner.load_archive()

def reject(label,transform):
    record=copy.deepcopy(original_record);files=copy.deepcopy(original_files);transform(record,files)
    record["files"]={name:{"sha256":runner.digest(data),"bytes":len(data)} for name,data in files.items()}
    try:runner.validate_record(record,files)
    except (ValueError,KeyError):print("CPU15_AP_VALIDATOR_REJECT "+label)
    else:raise SystemExit("Validator accepted corruption: "+label)

def changed_bound(record,files):
    path="logs/slots4-seed1.log";files[path]=files[path].replace(b"bound=65",b"bound=999",1)
def missing_cell(record,files):
    path="logs/slots1-seed1.log";files[path]=re.sub(rb"^CPU15_AP_CELL id=0 .*\n",b"",files[path],count=1,flags=re.M)
def unhit_bin(record,files):
    path="coverage/slots2-seed1.dat.gz";lines=gzip.decompress(files[path]).decode().splitlines()
    index=next(n for n,line in enumerate(lines) if "cells[0]" in line);lines[index]=lines[index][:-1]+"0"
    files[path]=gzip.compress(("\n".join(lines)+"\n").encode(),mtime=0)
def unrelated_fatal(record,files):
    path="logs/starved-demand.log";files[path]=files[path].replace(b"CPU15_AP_DEMAND_PROGRESS",b"CPU15_AP_PROVIDER")
def ineffective_mutation(record,files):
    files["variants/starved-demand.sv"]=(runner.ROOT/runner.manifest()["mutation"]["source"]).read_bytes()
def extra_member(record,files):files["extra.log"]=b"unexecuted\n"

for name,transform in [("changed_service_bound",changed_bound),("missing_product",missing_cell),("unhit_native_bin",unhit_bin),
                       ("unrelated_negative",unrelated_fatal),("ineffective_mutation",ineffective_mutation),("extra_member",extra_member)]:reject(name,transform)
print("CPU15_AP_VALIDATOR_PASS controls=6")

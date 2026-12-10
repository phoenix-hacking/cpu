#!/usr/bin/env python3
"""Execute and validate finite reserved-service tests on the actual CPU15 adapter."""
from __future__ import annotations
import argparse
import gzip
import hashlib
import itertools
import json
from pathlib import Path, PurePosixPath
import re
import resource
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[4]
BASE = Path(__file__).resolve().parent
BUILD = ROOT / "build/cpu15-adapter-pressure"
MANIFEST = BASE / "sources.json"
ARCHIVE = BASE / "evidence-run.zip"
CERTIFICATE = BASE / "evidence.json"
TB = "cores/cpu15/verification/adapter-pressure/cpu15_adapter_pressure_tb.sv"
TOOLS = {".tools/python/verilator/bin/verilator": "d74a5f9cbe9665135fcdcfe2415894e26951d98eb5f01621c38955e6845003d9",
         ".tools/python/verilator/bin/verilator_bin": "3f70e1503cb585d761c11fbd210816b980d0e09304bf9722e8979030eb0cad22"}

def require(value, message):
    if not value: raise ValueError(message)

def digest(data): return hashlib.sha256(data).hexdigest()
def sha(path): return digest(Path(path).read_bytes())
def canonical(value): return (json.dumps(value, sort_keys=True, indent=2) + "\n").encode()
def rel(path): return str(Path(path).relative_to(ROOT))

def manifest():
    m = json.loads(MANIFEST.read_text())
    require(m["schema_version"] == 1 and m["cpu"] == 15 and m["stage_graduation"] == "open", "Changed scope")
    require(m["slots"] == [1, 2, 4] and m["seeds"] == [1, 42], "Changed native profiles")
    require(m["top"] == "cpu15_adapter_pressure_tb" and m["sources"][-1] == TB, "Wrong production fixture")
    require(m["mutation"]["fatal"] == "CPU15_AP_DEMAND_PROGRESS" and m["mutation"]["slots"] == 4 and m["mutation"]["cell"] == 0, "Changed exact negative")
    return m

def source_hashes(m):
    names = set(m["sources"]) | {rel(BASE / name) for name in ("run.py", "test_validator.py", "README.md", "sources.json")}
    return {name: sha(ROOT / name) for name in sorted(names)}

def changed_source(m):
    mutation = m["mutation"]; original = (ROOT / mutation["source"]).read_text()
    require(mutation["source"] in m["sources"] and original.count(mutation["old"]) == 1, "Mutation must replace one compiled production expression")
    changed = original.replace(mutation["old"], mutation["new"])
    require(changed != original, "Ineffective mutation")
    return changed.encode()

def build_command(m, name, jobs, workspace):
    workspace = Path(workspace); sources = list(m["sources"]); slots = 4 if name == "starved-demand" else int(name[-1])
    if name == "starved-demand":
        sources[sources.index(m["mutation"]["source"])] = str(workspace / "build/cpu15-adapter-pressure/variants/cpu15_runahead_adapter.sv")
    return [str(workspace / ".tools/python/verilator/bin/verilator"), "--binary", "--timing", "--assert", "--coverage-user",
            "--build-jobs", str(jobs), "-Wall", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM", "--top-module", m["top"],
            f"-GEXP_SLOTS={slots}", "--Mdir", str(workspace / "build/cpu15-adapter-pressure/obj" / name),
            "-o", "cpu15_adapter_pressure", *sources]

def run_command(name, build, seed, workspace):
    path = Path(workspace) / "build/cpu15-adapter-pressure"
    command = [str(path / "obj" / build / "cpu15_adapter_pressure"), f"+SEED={seed}"]
    if build != "starved-demand": command += ["+verilator+coverage+file+" + str(path / (name + ".dat"))]
    return command

def positive_log(data, slots, seed):
    text = data.decode()
    require(not re.search(r"%Fatal|%Error|Assertion failed", text), "Positive contains failure")
    require(text.count(f"CPU15_AP_BEGIN seed={seed} slots={slots} cells=12") == 1, "Missing exact run start")
    rows = re.findall(r"^CPU15_AP_CELL id=(\d+) slots=(\d+) pressure=(\d+) prefill=(\d+) cancel=(\d+) policy=(\d+) transfers=(\d+) fills=(\d+) canceled=(\d+) demand_latency=(\d+) bound=(\d+)$", text, re.M)
    require(len(rows) == 12, "Missing or extra service products")
    latencies=[]
    for index, ((pressure, cancel, policy), row) in enumerate(zip(itertools.product(range(3), range(2), range(2)), rows)):
        prefill = (0, slots - 1, slots)[pressure]
        ready, delay, consumer = (1, 1, 1) if policy == 0 else (3, 5, 3)
        bound = 4 + (slots + 3) * (ready + 2 + consumer) + delay
        latency=int(row[9]); latencies.append(latency)
        expected=(index, slots, pressure, prefill, cancel, policy, prefill+3,
                  prefill if not cancel else 0, prefill+1 if cancel else 0, latency, bound)
        require(tuple(map(int,row)) == expected and 0 < latency <= bound, "Wrong service product, ownership count or bounded progress")
    summaries=re.findall(r"^CPU15_AP_PASS (.+)$", text, re.M)
    require(len(summaries)==1,"Missing unique passing summary")
    values={key:int(value) for key,value in re.findall(r"(\w+)=(\d+)",summaries[0])}
    require(values["seed"]==seed and values["slots"]==slots and values["cells"]==12,"Wrong profile totals")
    require(values["admissions"]==values["sends"]==values["responses"]==8*slots+32,"Lost or duplicate accepted ownership")
    require(values["fills"]==4*slots-2 and values["canceled"]==4*slots+4,"Wrong fill/cancellation totals")
    require(values["max_demand_latency"]==max(latencies),"Changed measured service maximum")
    for key in ("checks","cycles","blocked_demands","stable_requests","stable_responses","full_core_admits","full_fetch_admits"):
        require(values[key]>0,"Unobserved required mechanism: "+key)
    return values

def raw_coverage(data):
    text=gzip.decompress(data).decode();require(text.startswith("# SystemC::Coverage-3\n"),"Wrong native coverage format")
    counters={}
    for line in text.splitlines()[1:]:
        match=re.fullmatch(r"C '(.*)' (\d+)",line);require(match is not None,"Malformed native bin")
        metadata=dict(item.split("\x02",1) for item in match[1].split("\x01")[1:]);name=metadata.get("B")
        require(metadata.get("t")=="covergroup" and metadata.get("f")==TB and name not in counters,"Changed native identity or duplicate bin")
        require(metadata.get("h","").endswith(".observed_service."+name),"Changed native functional hierarchy")
        require(metadata.get("Bt","")==("illegal" if name=="invalid" else ""),"Changed native bin class")
        counters[name]=int(match[2])
    require(counters==({f"cells[{n}]":1 for n in range(12)}|{"invalid":0}),"Unhit, missing or illegal native coverage")
    return {"ordinary":12,"ordinary_hit":12,"illegal":1,"illegal_hits":0,"raw_bytes":len(text.encode())}

def negative_log(data):
    text=data.decode();require("CPU15_AP_PASS" not in text and "CPU15_AP_CELL" not in text,"Mutation unexpectedly passed its first product")
    found=re.findall(r"Assertion failed[^\n]*?: (CPU15_AP_[A-Z_]+) slots=(\d+) cell=(\d+) cycle=",text)
    require(found==[("CPU15_AP_DEMAND_PROGRESS","4","0")],"Mutation failed an unrelated checker or product")
    require(text.count("CPU15_AP_BEGIN seed=1 slots=4 cells=12")==1,"Negative did not start the declared native profile")
    return "CPU15_AP_DEMAND_PROGRESS"

def validate_record(record, files):
    m=manifest();require(record["scope"]==m["scope"] and record["stage_graduation"]=="open","Changed claim")
    require(record["source_hashes"]==source_hashes(m),"Executed source bytes differ from current source")
    require(record["tools"]["sha256"]==TOOLS,"Wrong pinned native tools")
    build_names={"slots1","slots2","slots4","starved-demand"}
    run_names={f"slots{slots}-seed{seed}" for slots,seed in itertools.product(m["slots"],m["seeds"])}|{"starved-demand"}
    require(set(record["builds"])==build_names and len(record["runs"])==7 and {r["name"] for r in record["runs"]}==run_names,"Incomplete native inventory")
    expected_files={f"binaries/{name}" for name in build_names}|{f"logs/build-{name}.log" for name in build_names}|{f"logs/{name}.log" for name in run_names}
    expected_files|={f"coverage/{name}.dat.gz" for name in run_names if name!="starved-demand"}|{"variants/starved-demand.sv"}
    require(set(files)==set(record["files"])==expected_files,"Missing or extra archive member")
    for name,data in files.items():require(record["files"][name]=={"sha256":digest(data),"bytes":len(data)},"Changed archive bytes")
    require(files["variants/starved-demand.sv"]==changed_source(m),"Missing real production mutation")
    for name,build in record["builds"].items():
        require(build["returncode"]==0 and build["command"]==build_command(m,name,record["jobs"],record["workspace"]),"Changed or failed native build")
        require(build["binary_sha256"]==digest(files[build["binary"]]),"Native binary hash mismatch")
        require(b"%Error" not in files[build["log"]] and b"%Warning" not in files[build["log"]],"Native build diagnostic")
    observations={}
    for row in record["runs"]:
        name=row["name"];negative=name=="starved-demand"
        slots=4 if negative else int(name[5]);seed=1 if negative else int(name.split("seed")[1]);build="starved-demand" if negative else f"slots{slots}"
        require(row["build"]==build and row["command"]==run_command(name,build,seed,record["workspace"]),"Changed run invocation")
        require(row["binary_sha256"]==record["builds"][build]["binary_sha256"],"Execution used another binary")
        if negative:
            require(row["returncode"]!=0 and row["fatal"]==negative_log(files[row["log"]]) and "coverage" not in row,"Wrong exact negative")
        else:
            require(row["returncode"]==0,"Positive execution failed")
            values=positive_log(files[row["log"]],slots,seed);coverage=raw_coverage(files[row["coverage"]])
            require(row["observations"]==values and row["native_coverage"]==coverage,"Summary differs from native evidence")
            observations[name]=values
    return {"totals":{"positive":6,"negative":1,"product_observations":72,"parameterized_product_cells":36,"native_ordinary_per_positive":12},"observations":observations}

def certificate(record,raw,result):
    return {"schema_version":1,"cpu":15,"status":"pass","scope":record["scope"],"stage_graduation":"open",
            "source_hashes":record["source_hashes"],**result,"archive":{"path":rel(ARCHIVE),"sha256":digest(raw),"bytes":len(raw)}}

def execute(args,log):
    with log.open("wb") as stream:return subprocess.run(args,cwd=ROOT,stdout=stream,stderr=subprocess.STDOUT,timeout=600).returncode

def run(jobs):
    resource.setrlimit(resource.RLIMIT_CORE,(0,0));m=manifest();sources=source_hashes(m)
    for path,expected in TOOLS.items():require(sha(ROOT/path)==expected,"Pinned native tool changed")
    BUILD.mkdir(parents=True,exist_ok=True);files={};builds={};runs=[]
    variant=BUILD/"variants/cpu15_runahead_adapter.sv";variant.parent.mkdir(parents=True,exist_ok=True);variant.write_bytes(changed_source(m))
    files["variants/starved-demand.sv"]=variant.read_bytes()
    for name in ["slots1","slots2","slots4","starved-demand"]:
        (BUILD/"obj"/name).mkdir(parents=True,exist_ok=True)
        print("Building "+name,flush=True);cmd=build_command(m,name,jobs,ROOT);log=BUILD/("build-"+name+".log")
        code=execute(cmd,log);require(code==0,"Native build failed: "+str(log));binary=BUILD/"obj"/name/"cpu15_adapter_pressure"
        log_name=f"logs/build-{name}.log";bin_name=f"binaries/{name}";files[log_name]=log.read_bytes();files[bin_name]=binary.read_bytes()
        builds[name]={"command":cmd,"returncode":code,"log":log_name,"binary":bin_name,"binary_sha256":sha(binary)}
        for seed in ([1] if name=="starved-demand" else m["seeds"]):
            run_name=name if name=="starved-demand" else f"{name}-seed{seed}";print("Executing "+run_name,flush=True)
            args=run_command(run_name,name,seed,ROOT);log=BUILD/(run_name+".log");code=execute(args,log);log_name=f"logs/{run_name}.log"
            files[log_name]=log.read_bytes();row={"name":run_name,"build":name,"command":args,"returncode":code,"log":log_name,"binary_sha256":sha(binary)}
            if name=="starved-demand":require(code!=0,"Mutation escaped detection");row["fatal"]=negative_log(files[log_name])
            else:
                require(code==0,"Positive failed: "+str(log));row["observations"]=positive_log(files[log_name],int(name[-1]),seed)
                row["coverage"]=f"coverage/{run_name}.dat.gz";files[row["coverage"]]=gzip.compress((BUILD/(run_name+".dat")).read_bytes(),mtime=0)
                row["native_coverage"]=raw_coverage(files[row["coverage"]])
            runs.append(row)
    require(source_hashes(m)==sources,"Sources changed during execution")
    record={"scope":m["scope"],"stage_graduation":"open","source_hashes":sources,"jobs":jobs,"workspace":str(ROOT),
            "tools":{"sha256":TOOLS,"verilator":subprocess.check_output([str(ROOT/next(iter(TOOLS))),"--version"],text=True).strip(),
                     "cxx":subprocess.check_output(["g++","--version"],text=True).splitlines()[0]},"builds":builds,"runs":runs,
            "files":{name:{"sha256":digest(data),"bytes":len(data)} for name,data in sorted(files.items())}}
    result=validate_record(record,files)
    with zipfile.ZipFile(ARCHIVE,"w",compression=zipfile.ZIP_DEFLATED,compresslevel=9) as archive:
        archive.writestr("record.json",canonical(record))
        for name,data in sorted(files.items()):archive.writestr(name,data)
    CERTIFICATE.write_bytes(canonical(certificate(record,ARCHIVE.read_bytes(),result)));validate()

def load_archive():
    raw=ARCHIVE.read_bytes()
    with zipfile.ZipFile(ARCHIVE) as archive:
        names=archive.namelist();require(len(names)==len(set(names)) and all(not PurePosixPath(n).is_absolute() and ".." not in PurePosixPath(n).parts for n in names),"Unsafe archive")
        require(sum(i.file_size for i in archive.infolist())<30_000_000,"Oversized archive")
        record=json.loads(archive.read("record.json"));files={name:archive.read(name) for name in names if name!="record.json"}
    return raw,record,files

def validate():
    raw,record,files=load_archive();result=validate_record(record,files)
    require(json.loads(CERTIFICATE.read_text())==certificate(record,raw,result),"Certificate differs from accepted native products")
    print(json.dumps({"status":"pass",**result["totals"]},sort_keys=True),flush=True);return result

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument("action",choices=("run","validate"));parser.add_argument("--jobs",type=int,default=1);args=parser.parse_args()
    try:
        require(args.jobs>0,"jobs must be positive");run(args.jobs) if args.action=="run" else validate()
    except (ValueError,KeyError,OSError,subprocess.SubprocessError) as exc:raise SystemExit("CPU15 adapter pressure rejected: "+str(exc)) from exc

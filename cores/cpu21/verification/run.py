"""Replay CPU21, collect SV measurements and check the finite evidence archive."""
import argparse
import csv
from hashlib import sha256
from io import StringIO
import json
from pathlib import Path
import re
import subprocess

from mutations import EDITS, mutants

PREFIX = "cores/cpu21/"
SEEDS = (21, 42, 197)
CONFIGS = [(m, s, w) for m in range(15) for s in SEEDS for w in (0, 2)]
BOUNDARIES = [(m, 21, 1) for m in range(3)]
SYSTEM = (20, 21, 22, 23)
RESULT = Path("verification/results.json")
MEASURE = Path("verification/measurements.csv")


def require(value, reason):
    if not value:
        raise ValueError(reason)


def hashes():
    files = [Path("Makefile"), Path("tops.mk"), *Path(".").glob("*.f"),
             *Path("verification").glob("*.py"), Path("verification/hierarchy.mk")]
    for f in Path(".").glob("*.f"):
        files += [Path(line) for line in f.read_text().splitlines()]
    return {PREFIX+str(f): sha256(f.read_bytes()).hexdigest() for f in sorted(set(files))}


def run(tier, *args):
    cmd = [f"obj_dir/{tier}/sim", *args]
    r = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
    require(r.returncode == 0 and "%Error" not in r.stdout and "%Fatal" not in r.stdout,
            f"{cmd} failed\n{r.stdout[-1500:]}")
    return r.stdout


def records(log, label):
    return [{k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", line)}
            for line in log.splitlines() if line.startswith("C21_" + label + " ")]


def one(log, label):
    rows = records(log, label)
    require(len(rows) == 1, label + " missing or duplicated")
    return rows[0]


def traffic(mode, seed, work):
    log = run("fast", f"+MODE={mode}", f"+SEED={seed}", f"+WORK={work}")
    out = {"case": one(log, "PASS"), "total": one(log, "COUNTS"),
           "pressure": one(log, "PRESSURE"), "mix": one(log, "MIX"),
           "classes": records(log, "TRAFFIC")}
    if work == 1:
        out["fields"] = records(log, "FIELD")
    return out


def uvm():
    path = Path("obj_dir/uvm/joins.dat")
    path.unlink(missing_ok=True)
    log = run("uvm", "+MODE=1", "+SEED=21", "+verilator+coverage+file+" + str(path))
    for level in ("ERROR", "FATAL"):
        require(re.search(r"UVM_" + level + r"\s*:\s*0\s*$", log, re.M), level)
    native = {}
    for line in path.read_text().splitlines():
        if "transfers.geometry." not in line:
            continue
        m = re.search(r"geometry\.<ports\[(\d)\],chips\[(\d)\],units\[(\d)\],ops\[(\d)\]>' (\d+)$", line)
        require(m, "unrecognized coverage line")
        ch, rank, bank, op, hits = map(int, m.groups())
        n = ch*32 + rank*16 + bank*2 + op
        require(n not in native, "duplicate cross")
        native[n] = hits
    ledger = records(log, "UVM_BIN")
    require(len(ledger) == 64 and native == {v["n"]: v["hits"] for v in ledger}, "cross mismatch")
    return dict(one(log, "UVM_PASS"), hits=[native[i] for i in range(64)], total=one(log,"COUNTS"))


def cells_of(data):
    cells = {}
    for item in data["runs"][:3]:
        for f in item["fields"]:
            cells[f"V001.map{item['case']['mode']}.bit{f['bit']}"] = f["pairs"]
    for b in data["banks"]:
        for k in ("checks", "early", "illegal"):
            cells[f"V002.bank{b['bank']}.{k}"] = b[k]
        cells[f"V003.bank{b['bank']}.windows"] = b["windows"]
    if data["wave"] == 2:
        for r in data["runs"][3:]:
            c = r["case"]
            key = f"V011.mode{c['mode']}.load{c['work']}"
            cells[key] = cells.get(key, 0) + sum(t["requests"] for t in r["classes"])
        for k in EDITS:
            cells["V012."+k] = int(EDITS[k][3] in data["mutants"][k].split())
        for i, n in enumerate(data["uvm"]["hits"]):
            cells[f"UVM.geometry.{i}"] = n
        for key, mode in (("bounded", 1), ("baseline", 13)):
            cells["V012."+key] = sum(1 for r in data["runs"][3:] if r["case"]["mode"] == mode
                                     and r["mix"]["p99"] > 0 and r["mix"]["bytes"] > 0)
    return cells


def validate(data, wave=2):
    require(data["cpu"] == 21 and data["status"] == "pass" and data["wave"] == wave
            and data["stage_graduation"] == "open" and data["verification_closure"] == "not_claimed",
            "incorrect scope")
    require(data["source_hashes"] == hashes(), "stale CPU21 sources")
    require(data["tool"].startswith("Verilator 5.054 "), "unqualified tool")
    require(data["map"] == dict(bytes=50331648, modes=3), "map coverage")
    require(data["timing"] == dict(checks=3104, early=272, state=112, windows=192), "command probes")
    require(data["banks"] == [dict(bank=i,checks=194,early=17,illegal=7,windows=12)
                              for i in range(16)], "bank matrix")
    plan = BOUNDARIES + (CONFIGS if wave == 2 else [])
    require(len(data["runs"]) == len(plan), "campaign size")
    matched = {}
    for row, (m, seed, work) in zip(data["runs"], plan):
        c, t, p, mix = (row[k] for k in ("case", "total", "pressure", "mix"))
        require((c["mode"], c["seed"], c["work"]) == (m,seed,work), "case identity")
        depth = 4 if 6 <= m < 12 else 8
        require(t["accepted"] == t["completed"] == 1182 + depth + (10752 if work == 1 else 0)
                and t["errors"] == 5 and t["refresh"] > 0 and p["restarts"] == 4, "accounting")
        require(c["stalls"] > 0 and p["full"] == depth and p["reordered"] > 0 and p["split"] > 0
                and p["drain"] > 0 and (p["urgent"] > 0) == (m < 12), "queue pressure")
        require((p["simultaneous"] > 0) == (m % 3 != 0), "channel use")
        require(0 < mix["p50"] <= mix["p95"] <= mix["p99"] <= 2048 and
                0 < mix["beats"] <= mix["commands"] <= mix["cycles"]*(1 if m%3==0 else 2)
                and mix["turns"] > 0 and 0 <= mix["hits"] <= mix["beats"], "mix metrics")
        if m in (3,4,5,9,10,11):
            require(mix["hits"] == 0, "closed page reused a row")
        require([x["kind"] for x in row["classes"]] == list(range(4))
                and all(x["requests"] == 256 and x["latency"] > 0 for x in row["classes"])
                and sum(x["bytes"] for x in row["classes"]) == mix["bytes"], "class accounting")
        signature = (mix["bytes"], mix["beats"], [x["bytes"] for x in row["classes"]])
        require(matched.setdefault(seed, signature) == signature, "workload changed across configurations")
        if work == 1:
            require(row["fields"] == [dict(bit=i,pairs=256) for i in range(3,24)], "missing split case")
    if wave == 2:
        u = data["uvm"]
        require(len(u["hits"]) == u["bins"] == 64 and min(u["hits"]) > 0 and
                sum(u["hits"]) == u["total"]["beats"] and u["completed"] == u["total"]["completed"]
                == u["total"]["accepted"] == 1190, "UVM coverage")
        require([s["seed"] for s in data["systems"]] == list(SYSTEM), "system sweep")
        for s in data["systems"]:
            require(s["tiles"] == 32 and s["harts"] == 64 and s["retired"] >= 1536
                    and s["reads"] >= 192 and s["stores"] == 192 and s["parallel"] > 0
                    and s["completed"] == s["reads"] + s["stores"] and s["refresh"] > 0, "program accounting")
        require(data["mutants"].keys() == EDITS.keys(), "mutation set")
        for k, line in data["mutants"].items():
            require("%Fatal:" in line and EDITS[k][3] in line.split(), "wrong failure for "+k)
    require(data["cells"] == cells_of(data) and data["defined"] == len(data["cells"])
            and not data["unhit"] and min(data["cells"].values()) > 0, "evidence cells")


def measurements(data):
    output = StringIO()
    writer = csv.writer(output, lineterminator="\n")
    writer.writerow("seed mode channels hash page depth bounded load cycles useful_bytes bytes_per_tick beats hits turns commands p50 p95 p99 vector_mean scalar_mean writeback_mean shared_mean".split())
    for r in data["runs"][3:]:
        c, x = r["case"], r["mix"]
        m = c["mode"]
        writer.writerow([c["seed"],m,1 if m%3==0 else 2,int(m%3==2),
                         "closed" if (m//3)%2 else "open",4 if 6<=m<12 else 8,int(m<12),
                         "paced" if c["work"] else "continuous",x["cycles"],x["bytes"],
                         f"{x['bytes']/x['cycles']:.5f}",
                         *(x[k] for k in ("beats","hits","turns","commands","p50","p95","p99")),
                         *(f"{t['latency']/t['requests']:.3f}" for t in r["classes"])])
    return output.getvalue()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["check","wave1","wave2"])
    parser.add_argument("--verilator", default="verilator")
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    if args.action == "check":
        data = json.loads(RESULT.read_text())
        validate(data)
        require(measurements(data) == MEASURE.read_text(), "stale CSV")
        print("CPU21 archive verified. Waves 1 and 2 passed. Graduation remains open.")
        return
    wave = int(args.action[-1])
    sources = hashes()
    tool = subprocess.check_output([args.verilator,"--version"], text=True).strip()
    log = run("unit")
    data = dict(cpu=21, status="pass", wave=wave, tool=tool, stage_graduation="open",
                verification_closure="not_claimed", source_hashes=sources,
                map=one(log,"MAP_PASS"), timing=one(log,"TIMING_PASS"), banks=records(log,"BANK"),
                runs=[traffic(*case) for case in BOUNDARIES])
    print("CPU21 address, timing and split-transfer sweeps complete", flush=True)
    if wave == 2:
        data["runs"].extend(traffic(*case) for case in CONFIGS)
        data["uvm"] = uvm()
        print("CPU21 policy sweeps and UVM complete", flush=True)
        data["systems"] = []
        for seed in SYSTEM:
            row = one(run("system", f"+SEED={seed}"), "SYSTEM_PASS")
            print("CPU21 system", row, flush=True)
            data["systems"].append(row)
        data["mutants"] = mutants(args.verilator,args.jobs)
    data["cells"] = cells_of(data)
    data["defined"] = len(data["cells"])
    data["unhit"] = [k for k,v in data["cells"].items() if v <= 0]
    validate(data, wave)
    Path(f"obj_dir/wave{wave}.json").write_text(json.dumps(data,indent=2,sort_keys=True)+"\n")
    if wave == 2:
        Path("obj_dir/measurements.csv").write_text(measurements(data))
    print(f"CPU21 Wave {wave} passed with {len(data['runs'])} controller runs")


if __name__ == "__main__":
    main()

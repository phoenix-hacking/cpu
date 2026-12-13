"""Reproduce the CPU20 campaigns and verify the recorded finite obligations."""
from collections import Counter
from itertools import product
from pathlib import Path
import argparse
import hashlib
import json
import re
import subprocess

from mutations import MUTANTS, trials

ARCHIVE = Path("verification/results.json")
SEEDS = (20, 71, 2026)
TIERS = {"unit": "cpu20_policy_tb", "fast": "cpu20_tb", "uvm": "cpu20_uvm_top",
         "system": "cpu20_system_tb"}
CROSS = re.compile(r"combinations\.<agents\[(\d)\],owners\[(\d)\],operations\[(\d)\]>' (\d+)$")
GROUPS = {"access": 48, "cold": 2, "training": 32, "resize": 16, "guard": 56,
          "order": 16, "progress": 18}


def require(value, message):
    if not value:
        raise ValueError(message)


def hashes():
    files = [Path("Makefile"), Path("tops.mk"), *Path(".").glob("*.f")]
    for folder in ("rtl", "tb", "verification"):
        files.extend(p for p in Path(folder).rglob("*") if "wave3" not in p.parts and p.suffix in {".sv", ".mk", ".py"})
    return {"cores/cpu20/" + str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(files)}


def built(tier):
    directory = Path("obj_dir") / tier
    top = TIERS[tier]
    records = (directory / f"V{top}__verFiles.dat").read_text().splitlines()
    flags = next(s for s in records if s.startswith("C "))
    require("--timing" in flags and "--assert" in flags and top in flags and
            (tier != "uvm" or "--coverage-user" in flags), f"wrong options for {tier}")
    sources = Path(tier + ".f").read_text().splitlines()
    rtl = Path("rtl.f").read_text().splitlines()
    require(sources[:len(rtl)] == rtl, "RTL mismatch")
    seen = set()
    for line in records:
        if not line.startswith("S "):
            continue
        name = line.split('"')[-2]
        if name in sources:
            stat = Path(name).stat()
            fields = line.split()
            require(int(fields[1]) == stat.st_size and
                    int(fields[5])*10**9 + int(fields[6]) == stat.st_mtime_ns <=
                    (directory/"sim").stat().st_mtime_ns, f"stale input {name}")
            seen.add(name)
    require(set(sources) == seen, f"missing {tier} sources {set(sources)-seen}")


def execute(tier, *args):
    proc = subprocess.run([f"obj_dir/{tier}/sim", *args], stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=240, text=True)
    require(proc.returncode == 0 and not re.search(r"%(Fatal|Error|Warning)", proc.stdout),
            proc.stdout[-1000:])
    rows = [s for s in proc.stdout.splitlines() if s.startswith(("A20_", "UVM_ERROR", "UVM_FATAL"))]
    print(tier, *args, rows[-1], flush=True)
    return rows


def collect(wave, args):
    for tier in TIERS:
        if tier != "system" or wave == 2:
            built(tier)
    data = {"unit": execute("unit", "+CELLS"),
            "fast": [execute("fast", f"+WAVE={wave}", f"+SEED={s}", "+CELLS") for s in SEEDS]}
    db = Path("obj_dir/uvm/cache.dat")
    db.unlink(missing_ok=True)
    data["uvm"] = execute("uvm", "+verilator+coverage+file+" + str(db))
    data["native"] = sorted([list(map(int, m.groups())) for line in db.read_text().splitlines()
                             if (m := CROSS.search(line))])
    if wave == 2:
        data["system"] = [execute("system", f"+SEED={seed}", flag) for seed in SEEDS[:2]
                          for flag in ("+BASELINE", "+ADAPTIVE")]
        data["negative"] = trials(args.verilator, args.jobs)
    return data


def stats(row, name, fields):
    require(re.fullmatch("A20_" + name + "".join(" " + f + r"=\d+" for f in fields.split()), row), row)
    return {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", row)}


def extract(rows, groups, counts):
    required = {f"{key}_{n}" for key in groups for n in range(GROUPS[key])}
    other = []
    for row in rows:
        if row.startswith("A20_CELL "):
            _, cell, number = row.split()
            require(cell in required and int(number) > 0, f"missing or repeated cell {cell}")
            required.remove(cell)
            counts[cell] += int(number)
        else:
            other.append(row)
    require(not required, f"empty cells {required}")
    return other


def reconstruct(raw, wave):
    require(wave in (1, 2), "invalid wave")
    require(set(raw) == {"unit", "fast", "uvm", "native"} |
            ({"system", "negative"} if wave == 2 else set()), "missing campaign")
    counts = Counter()
    require(extract(raw["unit"], ["guard"], counts) == ["A20_POLICY states=655360 guard=12672"]
            and sum(counts.values()) == 12672, "policy sweep")
    require(len(raw["fast"]) == len(SEEDS), "seed list")
    checks = 0
    for seed, rows in zip(SEEDS, raw["fast"]):
        groups = ["access", "cold", "training", "resize"]
        if wave == 2:
            groups.extend(["order", "progress"])
        observed = extract(rows, groups, counts)
        require(len(observed) == (3 if wave == 1 else 20), "incomplete workload")
        require(observed[1] == "A20_CROSS access=48 training=32 resize=16", "cross")
        summary = stats(observed[-1], "PASS", "wave seed checks writes atomics invalidations")
        require((summary["wave"], summary["seed"]) == (wave, seed) and
                min(summary[k] for k in ("writes", "atomics", "invalidations")) > 10000, "traffic")
        checks += summary["checks"]
        for pf in range(wave):
            m = stats(observed[3*pf], "RANDOM", "pf accesses hits bypass dirty trained issued "
                      "installed late canceled useful unused pollution blocked")
            require(m["pf"] == pf and m["accesses"] > m["hits"] + m["bypass"] > 0 and
                    min(m["trained"], m["dirty"]) > 0, "cache counters")
            require(m["issued"] == m["installed"] + m["late"] + m["canceled"] and
                    m["installed"] >= m["useful"] + m["unused"] and
                    (min(m.values()) > 0 if pf else m["issued"] == 0), "hint accounting")
        if wave == 1:
            require(summary["checks"] == 100297, "wave 1 access count")
            continue
        require(observed[2] == "A20_DIRECTED stride=both temporal=1 revoked=2 mandatory=600 slots=2",
                "directed prefetch checks")
        require(summary["checks"] > 150000, "wave 2 access count")
        for index, (workload, mask) in enumerate(product(range(3), (0, 1, 2, 4, 7))):
            m = stats(observed[4+index], "METRIC", "workload mask demands hits issued useful unused pollution")
            require((m["workload"], m["mask"], m["demands"]) == (workload, mask, 256) and
                    m["useful"] <= m["hits"] <= 256 and m["useful"] + m["unused"] <= m["issued"] and
                    (mask or m["issued"] == 0), "ablation")
    require(len(raw["uvm"]) == 3 and all(re.fullmatch(r"UVM_(ERROR|FATAL)\s*:\s*0", row)
            for row in raw["uvm"][1:]) and "ERROR" in raw["uvm"][1] and "FATAL" in raw["uvm"][2], "UVM final")
    u = stats(raw["uvm"][0], "UVM", "completions bins per_bin issues")
    require((u["completions"], u["bins"], u["per_bin"]) == (3072, 24, 128) and u["issues"] > 0,
            "UVM totals")
    require(raw["native"] == [[p, d, op, 128] for p, d, op in product(range(3), range(2), range(4))],
            "native UVM cross")
    for p, d, op, n in raw["native"]:
        counts[f"uvm_{p}_{d}_{op}"] = n
    if wave == 2:
        require(len(raw["system"]) == 4, "system profiles")
        for index, (seed, enabled) in enumerate(product(SEEDS[:2], (0, 1))):
            a, b = raw["system"][index]
            bank = stats(a, "MESH", "adaptive accesses hits issued fills useful writebacks")
            sys = stats(b, "SYSTEM", "seed tiles harts retired stores reads atomic cycles sent delivered "
                        "requests probes dirty acks grants")
            require((sys["seed"], sys["tiles"], sys["harts"], sys["stores"], sys["atomic"]) ==
                    (seed, 16, 32, 96, 32) and sys["reads"] >= 96 and sys["retired"] >= 864 and
                    sys["sent"] == sys["delivered"] and sys["grants"] == sys["requests"] + 128 and
                    sys["acks"] + sys["dirty"] == sys["probes"] + sys["grants"], "mesh traffic")
            require(bank["accesses"] == sys["grants"] and bank["adaptive"] == enabled and
                    bank["useful"] <= bank["fills"] <= bank["issued"] and
                    bool(bank["fills"]) == bool(enabled), "mesh PMU")
            if enabled:
                require(b == raw["system"][index-1][1], "baseline and adaptive traffic differ")
        require(set(raw["negative"]) == set(MUTANTS), "mutation set")
        for name, failure in raw["negative"].items():
            require("%Fatal:" in failure and re.search(r": " + MUTANTS[name][-1] + r"\b", failure),
                    f"incorrect first failure {name}")
    return dict(cpu=20, wave=wave, status="pass", stage_graduation="open", verification_closure="not_claimed",
                source_hashes=hashes(), checks=checks, defined=len(counts), unhit=[], cells=dict(counts),
                raw=raw, raw_sha256=hashlib.sha256(json.dumps(raw, sort_keys=True).encode()).hexdigest())


def verify(record):
    require(record == reconstruct(record["raw"], 2), "stale or inconsistent CPU20 record")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["wave1", "wave2", "mutate", "check"])
    parser.add_argument("--verilator", default="verilator")
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    if args.action == "mutate":
        trials(args.verilator, args.jobs)
    else:
        if args.action == "check":
            record = json.loads(ARCHIVE.read_text())
            verify(record)
        else:
            wave = int(args.action[-1])
            record = reconstruct(collect(wave, args), wave)
            output = Path(f"obj_dir/wave{wave}.json")
            output.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
            print("Recorded", output)
        print(f"CPU20 wave {record['wave']} passed: {record['checks']} bank operations, "
              f"{record['defined']} measured cells, graduation open")

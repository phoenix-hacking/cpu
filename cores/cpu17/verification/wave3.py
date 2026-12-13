"""Replay two-hart shared-memory and workload experiments. All CPU behavior is in SV."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
from io import StringIO
from itertools import product
from pathlib import Path
import re
import subprocess

KERNEL = ("compute", "branch", "vector", "latency", "bandwidth")
POLICY = ("reserved_occupancy", "reserved_rr", "static_occupancy", "static_rr")
LENGTH = (22, 19, 17, 13, 19)
AMO = (0, 1, 4, 8, 12, 16, 20, 24, 28)
SCENARIOS = {"communication": [(1, t) for t in range(32)] + [(3, 0), (3, 1)],
             "pressure": [(2, t) for t in range(4)]}
MATRIX = [(bank, p, a, b) for bank, p in product(range(2), range(4))
          for a, b in product((-1, 1) if bank else range(-1, 5), repeat=2) if max(a, b) >= 0]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def execute(job):
    if job == "unit":
        name, args = "pressure", []
    elif len(job) == 2:
        name, args = "system", [f"+MODE={job[0]}", f"+TRIAL={job[1]}"]
    else:
        bank, policy, a, b = job
        name, args = "system", [f"+POLICY={policy}", f"+A={a}", f"+B={b}"]
        if bank:
            args.append("+BANK")
    cmd = [f"obj_dir/{name}/sim", "+SEED=17", *args]
    result = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
    require(result.returncode == 0 and "%Fatal" not in result.stdout, f"{cmd}\n{result.stdout[-800:]}")
    return [s for s in result.stdout.splitlines() if s.startswith("CPU17_")]


def collect(jobs, selection="all"):
    groups = dict(SCENARIOS, workloads=MATRIX)
    if selection != "workloads":
        groups["unit"] = ["unit"]
    tasks = {k: v for k, v in groups.items() if selection in ("all", k) or k == "unit"}
    results = {}
    with ThreadPoolExecutor(max_workers=min(8, max(1, jobs))) as pool:
        for name, cases in tasks.items():
            results[name] = list(pool.map(execute, cases))
            print(f"CPU17 {name} simulations={len(cases)}", flush=True)
    return results


def cell(line, name):
    require(line == f"CPU17_CELL {name} 1", f"missing or misplaced {name}")


def validate_unit(runs):
    require(len(runs) == 1 and len(runs[0]) == 57, "saturation or AMO check missing")
    lines = runs[0]
    require(lines[-1] == "CPU17_PRESSURE_PASS seed=17 full=2 atomic=54", "memory component failed")
    hits = {}
    for n in range(2):
        m = re.fullmatch(rf"CPU17_FULL order={n} held=(\d+) probes=8 returns=8", lines[n])
        require(m and int(m[1]) >= 5, "missing full response stall")
        hits[f"V010.transport.full.order{n}"] = 1
    for line, (h, part, fn) in zip(lines[2:-1], product(range(2), range(3), AMO)):
        name = f"V007.amo.h{h}.part{part}.fn{fn}"
        cell(line, name)
        hits[name] = 1
    return hits


def validate_scenarios(runs, group):
    require(len(runs) == len(SCENARIOS[group]), f"incomplete {group}")
    hits = {}
    for lines, (mode, trial) in zip(runs, SCENARIOS[group]):
        require(lines and lines[-1] == f"CPU17_SYSTEM_PASS mode={mode} seed=17", "missing core run")
        if mode == 1:
            h, same, race, peer, vec = map(int, f"{trial:05b}")
            name = f"V007.h{h}.same{same}.contend{race}.peer{peer}.vector{vec}"
            require(len(lines) == 2, name)
            cell(lines[0], name)
            hits[name] = 1
        elif mode == 3:
            require(len(lines) == 3, "missing snoop witness")
            for h in range(2):
                name = f"V007.snoop.h{h}.after_retire{trial}"
                cell(lines[h], name)
                hits[name] = 1
        else:
            require(len(lines) == 9, "missing pressure witness")
            for h in range(2):
                m = re.fullmatch(rf"CPU17_RA trial={trial} h={h} entries=(\d+) restores=(\d+) pseudo=(\d+) "
                                 rf"peak=4 adapter=4 home=(\d+) live=8 together=(\d+) probes={trial.bit_count()} "
                                 r"replies=(\d+),(\d+),(\d+) fill=(\d+) drop=(\d+)", lines[4*h])
                require(m, "missing simultaneous high-water marks")
                entry, restore, pseudo, home, overlap, core, fetch, pf, fill, drop = map(int, m.groups())
                require(entry == restore > 0 and min(pseudo, overlap, core, fetch) > 0 and 6 <= home <= 8 and
                        pf >= 2 and fill + drop == pf and (drop > 0 if trial else fill > 0),
                        "unbalanced runahead or stale fill")
                for k in range(3):
                    name = f"V010.h{h}.class{k}.peer{trial}.full.delayed"
                    cell(lines[4*h+1+k], name)
                    hits[name] = 1
    return hits


def pct(data, percentile):
    return sorted(data)[(len(data)*percentile + 99)//100-1] if data else 0


def parse_run(lines, key):
    bank, p, a, b = key
    require(len(lines) == 2 and lines[-1] == "CPU17_SYSTEM_PASS mode=0 seed=17", "incomplete kernel")
    match = re.fullmatch(rf"CPU17_RUN bank={bank} misses=(\d+) p={p} a={a} b={b} retired=(\d+),(\d+) "
                         r"cycles=(\d+),(\d+) requests=(\d+),(\d+) fetches=(\d+),(\d+) dual=(\d+) "
                         r"latency=((?:[01]/[1-9]\d*,)+)", lines[0])
    require(match, f"wrong workload or policy {key}")
    count = list(map(int, match.groups()[:-1]))
    misses, dual = count[0], count[9]
    retired, cycles, requests, fetches = count[1:3], count[3:5], count[5:7], count[7:9]
    latency = [[], []]
    for sample in match[11][:-1].split(","):
        hart, delay = map(int, sample.split("/"))
        latency[hart].append(delay)
    require(dual <= min(cycles) and (misses > 0 if bank else misses == 0), "shared event attribution")
    if bank:
        require(sum(d == 20 for ls in latency for d in ls) == misses and
                all(d in (2, 20) for ls in latency for d in ls), "wrong row-change latency")
    for h, k in enumerate((a, b)):
        require(len(latency[h]) == requests[h], "request/latency count mismatch")
        if k == -1:
            require(retired[h] == cycles[h] == requests[h] == fetches[h] == 0, "disabled hart active")
        else:
            require(retired[h] == LENGTH[k] and retired[h] <= cycles[h]*4 and
                    0 < fetches[h] <= requests[h] and max(latency[h]) <= cycles[h], "inconsistent kernel counts")
    return retired, cycles, requests, fetches, dual, latency, misses


def validate_workloads(runs):
    require(len(runs) == len(MATRIX), "missing solo or paired kernel")
    parsed = {k: parse_run(lines, k) for k, lines in zip(MATRIX, runs)}
    output = StringIO()
    writer = csv.writer(output, lineterminator="\n")
    writer.writerow(["instruction_memory", "policy", "hart0", "hart1", "retired0", "retired1", "cycles0",
                     "cycles1", "ipc0", "ipc1", "requests0", "requests1", "fetch_grants0", "fetch_grants1",
                     "dual_issue_cycles", "row_misses", "p95_0", "p99_0", "p95_1", "p99_1", "weighted_speedup",
                     "max_slowdown", "batch_speedup"])
    hits = {}
    for (bank, p, a, b), data in parsed.items():
        retired, cycles, requests, fetches, dual, latency, misses = data
        speed = [""]*3
        if min(a, b) >= 0:
            solo = [parsed[bank, p, a, -1][1][0], parsed[bank, p, -1, b][1][1]]
            ratios = [solo[h]/cycles[h] for h in range(2)]
            speed = [round(x, 6) for x in (sum(ratios), 1/min(ratios), sum(solo)/max(cycles))]
        ipc = [round(n/c, 8) if c else 0 for n, c in zip(retired, cycles)]
        tails = [pct(values, q) for values in latency for q in (95, 99)]
        names = [KERNEL[k] if k >= 0 else "off" for k in (a, b)]
        writer.writerow(["single_bank" if bank else "pipelined", POLICY[p], *names, *retired, *cycles,
                         *ipc, *requests, *fetches, dual, misses, *tails, *speed])
        hits[f"V011.bank{bank}.policy{p}.{names[0]}.{names[1]}"] = 1
    return hits, output.getvalue()


def validate(data, selection="all"):
    required = {"communication", "pressure", "unit", "workloads"} if selection == "all" else {selection}
    if selection in SCENARIOS:
        required.add("unit")
    require(set(data) == required, "missing experiment group")
    hits = {}
    table = ""
    if "unit" in data:
        hits.update(validate_unit(data["unit"]))
    for group in SCENARIOS:
        if group in data:
            hits.update(validate_scenarios(data[group], group))
    if "workloads" in data:
        counts, table = validate_workloads(data["workloads"])
        hits.update(counts)
    return hits, table


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("group", choices=["communication", "pressure", "workloads"])
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    hits, table = validate(collect(args.jobs, args.group), args.group)
    if table:
        Path("obj_dir/workloads.csv").write_text(table)
    print(f"CPU17_{args.group.upper()}_PASS cells={len(hits)}")

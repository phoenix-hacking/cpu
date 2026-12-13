"""Run CPU17 Wave 3 or revalidate a compact source-bound transcript. No CPU model."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from itertools import product
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

import wave3
from mutations import MUTANTS, run_mutations

STAGE = Path(__file__).resolve().parents[1]
ARCHIVE = Path("verification/results.json")
SEED = 17
LOOP_SEEDS = [1, 2, 3, 4, 5, 6, 17]
PROGRAMS = [(17, 1, 0, 0), (17, 1, 1, 0), (17, 0, 0, 0)] + [(s, 1, 0, 1) for s in LOOP_SEEDS]


def require(test, message):
    if not test:
        raise ValueError(message)


def hashes():
    files = [Path(f) for f in ["Makefile", "tops.mk", "rtl.f", "fast.f", "uvm.f",
                               "verification/run.py", "verification/wave3.py", "verification/mutations.py"]]
    for folder in ("rtl", "tb", "verification/uvm"):
        files.extend(p for p in Path(folder).rglob("*") if p.suffix in (".sv", ".svh"))
    return {f"cores/cpu17/{p}": sha256(p.read_bytes()).hexdigest() for p in sorted(files)}


def expected_cells():
    cells = {f"V001.class{k}.samepc{p}.sametag{t}.together{b}"
             for k, p, t, b in product(range(3), range(2), range(2), range(2))}
    cells |= {f"V005.port{p}.continuous.finite.hart{h}" for p, h in product(range(8), range(2))}
    cells |= {f"V009.tile.depth{d}.old{late}.irq{q}"
              for d, late, q in product(range(3), range(2), range(4))}
    cells |= {f"V002.events{i}.priv{a}{b}.vector{v}"
              for i, a, b, v in product(range(4), (0, 1, 3), (0, 1, 3), range(4))}
    cells |= {f"V003.h{h}.cut{k}.alloc_free_wb" for h, k in product(range(2), range(3))}
    cells |= {f"V004.h{h}.resource{r}.level{q}.active{a}"
              for h, r, q, a in product(range(2), range(6), range(3), range(2))}
    cells |= {f"V006.h{h}.same{s}.lane{l}.bank{b}.fault{f}.dirty11"
              for h, s, l, b, f in product(range(2), range(2), range(2), range(2), range(1, 8))}
    cells |= {f"V008.from{a}.to{b}.busy{q}.same{s}.allow{x}"
              for a, b, q, s, x in product(range(2), repeat=5)}
    return cells | {"V012." + name for name in MUTANTS}


def simulate(name, *args):
    result = subprocess.run([f"obj_dir/{name}/sim", *args], text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=300)
    require(result.returncode == 0 and "%Fatal" not in result.stdout, result.stdout[-1200:])
    lines = [line for line in result.stdout.splitlines() if line.startswith("CPU17_")]
    for line in lines:
        if "_PASS " in line:
            print(line, flush=True)
    if name == "uvm":
        for severity in ["UVM_ERROR", "UVM_FATAL"]:
            require(re.search(rf"^{severity}\s*:\s*0\s*$", result.stdout, re.M), severity)
    return lines


def native_cross(path):
    # The monitor and the native four-way coverage cross must agree.
    counts = {}
    for line in path.read_text().splitlines():
        if "::identity.collisions." not in line:
            continue
        match = re.search(r"collisions\.<states\[(\d)\],states\[(\d)\],classes\[(\d)\],states\[(\d)\]>' (\d+)$", line)
        require(match, "unexpected native identity cross format")
        p, t, k, b, n = map(int, match.groups())
        key = f"V001.class{k}.samepc{p}.sametag{t}.together{b}"
        require(key not in counts, "duplicate native cell")
        counts[key] = n
    return counts


def collect(verilator, jobs):
    snapshot = hashes()
    version = subprocess.check_output([verilator, "--version"], text=True).strip()
    service = simulate("service", "+SEED=17")
    pairs = simulate("pair", "+SEED=17")
    coverage = Path("obj_dir/uvm/identity.dat")
    coverage.unlink(missing_ok=True)
    uvm = simulate("uvm", "+SEED=17", f"+verilator+coverage+file+{coverage}")
    pool = simulate("pool", "+SEED=17")
    vector = simulate("vector", "+SEED=17")
    # Each group has a fixed interrupt mask and enumerates all privilege
    # pairs and vector masks. Preserve program order in the saved record.
    with ThreadPoolExecutor(max_workers=min(6, max(1, jobs))) as workers:
        groups = [workers.submit(simulate, "control", "+SEED=17", f"+GROUP={g}") for g in range(4)]
        switch_task = workers.submit(simulate, "control", "+SEED=17", "+SWITCH")
        reset_task = workers.submit(simulate, "program", "+SEED=17", "+RESET")
        runs = []
        for seed, smt, block, hot in PROGRAMS:
            options = [f"+SEED={seed}", f"+BLOCK={block}"]
            if not smt:
                options.append("+SOLO")
            if hot:
                options.append("+HOT")
            runs.append(workers.submit(simulate, "program", *options))
        traps = [line for group in groups for line in group.result()]
        switch = switch_task.result()
        reset = reset_task.result()
        programs = [line for task in runs for line in task.result()]
    negatives = run_mutations(verilator, jobs)
    experiments = wave3.collect(jobs)
    require(hashes() == snapshot, "sources changed during campaign")
    return {"verilator": version, "source_hashes": snapshot, "pairs": pairs, "uvm": uvm,
            "native_cross": native_cross(coverage), "service": service, "programs": programs,
            "traps": traps, "switch": switch, "vector": vector, "pool": pool,
            "reset": reset, "negative_seed": SEED, "failures": negatives, "experiments": experiments}


def summarize(raw):
    require(raw["source_hashes"] == hashes(), "stale source binding")
    require(raw["verilator"].startswith("Verilator 5.054 "), "use the pinned Verilator")
    require(raw["pairs"] == ["CPU17_PAIRS_PASS seed=17 pairs=24"], "pair sweep missing")
    require(raw["uvm"][-2:] == raw["pairs"] + ["CPU17_UVM_PASS pairs=24"], "UVM sweep missing")
    require(raw["reset"][-1] == "CPU17_RESET_PASS seed=17 trials=24", "reset sweep missing")
    require(re.fullmatch(r"CPU17_SERVICE_PASS seed=17 contended=1600 dual=[1-9]\d*", raw["service"][-1]),
            "no simultaneous issue under pressure")
    require(raw["pool"][-1] == "CPU17_POOL_PASS seed=17 recovery=6 quotas=72", "credit sweep missing")
    require(raw["switch"][-1] == "CPU17_SWITCH_PASS seed=17 trials=16", "switch sweep missing")
    require(re.fullmatch(r"CPU17_VECTOR_PASS seed=17 trials=112 math=1568,1568 holds=[1-9]\d*,[1-9]\d*",
                         raw["vector"][-1]), "vector grants or backpressure missing")
    for g in range(4):
        block = raw["traps"][37*g:37*g+37]
        require(len(block) == 37 and block[-1] == f"CPU17_TRAPS_PASS seed=17 group={g} pairs=36"
                and all(row.startswith(f"CPU17_CELL V002.events{g}.") for row in block[:-1]),
                "incomplete trap or interrupt group")
    require(len(raw["traps"]) == 148, "unexpected trap records")
    cells = {}
    gaps = {}
    for key, prefix in [("service", "V005."), ("reset", "V009."), ("uvm", "V001."),
                        ("traps", "V002."), ("pool", ("V003.", "V004.", "V005.port7.")),
                        ("vector", "V006."), ("switch", "V008.")]:
        for line in raw[key]:
            if line.startswith("CPU17_CELL "):
                _, cell, hits = line.split()
                require(cell.startswith(prefix) and cell not in cells, "misplaced or duplicate cell")
                cells[cell] = int(hits)
                if cell.startswith("V005."):
                    require(int(hits) >= 10, "insufficient continuous grants")
                else:
                    require(int(hits) == 1, "unexpected count")
            if line.startswith("CPU17_GAP "):
                m = re.fullmatch(r"CPU17_GAP port=(\d) hart=(\d) longest=(\d+) bound=(\d+)", line)
                require(m and key in ("service", "pool"), "invalid gap")
                p, h, gap, bound = map(int, m.groups())
                require(0 < gap <= bound == [11, 11, 141, 11, 34, 2, 2, 2][p], "unbounded grant gap")
                require((p, h) not in gaps, "duplicate grant gap")
                gaps[p, h] = gap
    require(set(gaps) == set(product(range(8), range(2))), "incomplete service checks")
    require(raw["native_cross"] == {k: v for k, v in cells.items() if k.startswith("V001.")},
            "native cross disagrees with monitor")
    require(len(raw["programs"]) == len(PROGRAMS), "missing program transcript")
    total_coissue = 0
    for line, args in zip(raw["programs"], PROGRAMS):
        m = re.fullmatch(r"CPU17_PROGRAM_PASS seed=(\d+) smt=(\d) block=(\d) hot=(\d) cycles=(\d+) "
                         r"retired=(\d+),(\d+) requests=(\d+) stale=(\d+) coissue=(\d+) progress=(\d+),(\d+),(\d+)", line)
        require(m, "invalid program transcript")
        values = list(map(int, m.groups()))
        _, smt, _, hot = args
        cycles, a, b, requests, stale, dual, *progress = values[4:]
        require(tuple(values[:4]) == args and a == (179 if hot else 114) and b == smt*a, "prefix length")
        require(0 <= dual < cycles and requests > 16 and stale == (0 if hot else 5), "transport coverage")
        require(smt or dual == 0, "solo coissue")
        if smt and not hot:
            require(all(progress), "blocked sibling made no progress")
        total_coissue += dual
    require(total_coissue > 0, "no integrated coissue")
    require(raw["negative_seed"] == SEED and set(raw["failures"]) == set(MUTANTS), "mutation set")
    for name, (_, _, _, marker, location) in MUTANTS.items():
        text = raw["failures"][name]
        require("%Fatal:" in text and location in text and text.endswith(": " + marker), "wrong mutation checker")
        cells["V012." + name] = 1
    require(set(cells) == expected_cells(), "incomplete Wave 2 cross")
    additions, table = wave3.validate(raw["experiments"])
    require(len(additions) == 268 and not set(cells).intersection(additions), "incomplete Wave 3 cross")
    cells.update(additions)
    # The curriculum reserves completion of the last wave for graduation.
    # Report the active campaign separately from the last completed milestone.
    return dict(raw, cpu=17, wave=2, active_wave=3, workload_sha256=sha256(table.encode()).hexdigest(), status="pass", verification_closure="not_claimed",
                stage_graduation="open", defined=len(cells), cells=cells, unhit=[])


def main():
    os.chdir(STAGE)
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["run", "mutate", "validate"])
    parser.add_argument("--verilator", default="verilator")
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    if args.action == "validate":
        record = json.loads(ARCHIVE.read_text())
        require(summarize(record) == record, "inconsistent results")
        require(ARCHIVE.with_name("workloads.csv").read_text() == wave3.validate(record["experiments"])[1],
                "benchmark report differs from the simulated traces")
    else:
        tool = shutil.which(args.verilator)
        require(tool, "missing Verilator")
        tool = str(Path(tool).resolve())
        if args.action == "mutate":
            simulate("service", "+SEED=17")
            run_mutations(tool, args.jobs)
            return
        record = summarize(collect(tool, args.jobs))
        Path("obj_dir/workloads.csv").write_text(wave3.validate(record["experiments"])[1])
        Path("obj_dir/results.json").write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
    print(f"CPU17_WAVE3_PASS prior_programs={len(PROGRAMS)} workload_runs={len(wave3.MATRIX)} cells={record['defined']} graduation=open")


if __name__ == "__main__":
    main()

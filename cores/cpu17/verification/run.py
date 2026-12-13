"""Run CPU17 Wave 1 or revalidate a compact source-bound transcript. No CPU model."""
import argparse
from hashlib import sha256
from itertools import product
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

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
                               "verification/run.py", "verification/mutations.py"]]
    for folder in ("rtl", "tb", "verification/uvm"):
        files.extend(p for p in Path(folder).rglob("*") if p.suffix in (".sv", ".svh"))
    return {f"cores/cpu17/{p}": sha256(p.read_bytes()).hexdigest() for p in sorted(files)}


def expected_cells():
    cells = {f"V001.class{k}.samepc{p}.sametag{t}.together{b}"
             for k, p, t, b in product(range(3), range(2), range(2), range(2))}
    cells |= {f"V005.port{p}.continuous.finite.hart{h}" for p, h in product(range(6), range(2))}
    cells |= {f"V009.tile.depth{d}.old{late}.irq{q}"
              for d, late, q in product(range(3), range(2), range(4))}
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
    reset = simulate("program", "+SEED=17", "+RESET")
    programs = []
    for seed, smt, block, hot in PROGRAMS:
        options = [f"+SEED={seed}", f"+BLOCK={block}"]
        if not smt:
            options.append("+SOLO")
        if hot:
            options.append("+HOT")
        programs.extend(simulate("program", *options))
    negatives = run_mutations(verilator, jobs)
    require(hashes() == snapshot, "sources changed during campaign")
    return {"verilator": version, "source_hashes": snapshot, "pairs": pairs, "uvm": uvm,
            "native_cross": native_cross(coverage), "service": service, "programs": programs,
            "reset": reset, "negative_seed": SEED, "failures": negatives}


def summarize(raw):
    require(raw["source_hashes"] == hashes(), "stale source binding")
    require(raw["verilator"].startswith("Verilator 5.054 "), "use the pinned Verilator")
    require(raw["pairs"] == ["CPU17_PAIRS_PASS seed=17 pairs=24"], "pair sweep missing")
    require(raw["uvm"][-2:] == raw["pairs"] + ["CPU17_UVM_PASS pairs=24"], "UVM sweep missing")
    require(raw["reset"][-1] == "CPU17_RESET_PASS seed=17 trials=24", "reset sweep missing")
    require(re.fullmatch(r"CPU17_SERVICE_PASS seed=17 contended=1600 dual=[1-9]\d*", raw["service"][-1]),
            "no simultaneous issue under pressure")
    cells = {}
    gaps = {}
    for key, prefix in [("service", "V005."), ("reset", "V009."), ("uvm", "V001.")]:
        for line in raw[key]:
            if line.startswith("CPU17_CELL "):
                _, cell, hits = line.split()
                require(cell.startswith(prefix) and cell not in cells, "misplaced or duplicate cell")
                cells[cell] = int(hits)
                require(int(hits) >= 10 if key == "service" else int(hits) == 1, "empty cell")
            if line.startswith("CPU17_GAP "):
                m = re.fullmatch(r"CPU17_GAP port=(\d) hart=(\d) longest=(\d+) bound=(\d+)", line)
                require(m and key == "service", "invalid gap")
                p, h, gap, bound = map(int, m.groups())
                require(0 < gap <= bound == [11, 11, 141, 11, 34, 2][p], "unbounded grant gap")
                require((p, h) not in gaps, "duplicate grant gap")
                gaps[p, h] = gap
    require(set(gaps) == set(product(range(6), range(2))), "incomplete service checks")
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
    require(set(cells) == expected_cells(), "incomplete Wave 1 cross")
    return dict(raw, cpu=17, wave=1, status="pass", verification_closure="not_claimed",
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
    else:
        tool = shutil.which(args.verilator)
        require(tool, "missing Verilator")
        tool = str(Path(tool).resolve())
        if args.action == "mutate":
            simulate("service", "+SEED=17")
            run_mutations(tool, args.jobs)
            return
        record = summarize(collect(tool, args.jobs))
        Path("obj_dir/results.json").write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
    print(f"CPU17_WAVE1_PASS programs={len(PROGRAMS)} cells={record['defined']} graduation=open")


if __name__ == "__main__":
    main()

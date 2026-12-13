"""Reproduce the Wave 3 measurements. Invoke from the CPU21 directory."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

from guest import HEX, SYMBOLS, run_guest

W = Path("verification/wave3")
ARCHIVE = W / "results.json"
OUT = Path("obj_dir/wave3")
PREFIX = "cores/cpu21/"
MESH = [(seed, policy) for seed in (21, 22) for policy in (0, 1)]


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def sources():
    files = {p for p in W.rglob("*") if p.is_file() and
             (p.name == "Makefile" or p.suffix in {".py", ".sv", ".f", ".c", ".sh", ".dts"})}
    for manifest in W.glob("*.f"):
        for line in manifest.read_text().splitlines():
            name = Path(line)
            require(not name.is_absolute() and ".." not in name.parts, "nonlocal input")
            files.add(name)
    files.update([Path("verification/results.json"), Path("verification/hierarchy.mk")])
    return {PREFIX+str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(files)}


def launch(*cmd):
    print("Running", *cmd, flush=True)
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, timeout=1200)
    require(result.returncode == 0 and "%Error" not in result.stdout and "%Fatal" not in result.stdout,
            result.stdout[-1500:])
    return result.stdout


def runs(guest):
    for i in range(2):
        yield f"linux{i}", run_guest(guest, i)
    yield "formal", launch(sys.executable, str(W/"prove.py"))
    yield "policy", launch("obj_dir/policy/sim")
    yield "stress", launch("obj_dir/stress/sim")
    yield "masks", launch("obj_dir/stress/sim", "+MASKS")
    for i in range(8):
        yield f"mix{i}", launch("obj_dir/mix/sim", f"+MODE={i}")
    for seed, policy in MESH:
        yield f"mesh{seed}-{policy}", launch("obj_dir/mesh/sim", f"+SEED={seed}",
                                            *([] if policy else ["+BASELINE"]))


def extract(log):
    return [s for s in log.splitlines() if s.startswith(tuple(k+"21_" for k in "FPSLMK"))]


def parse(lines, labels):
    require([s.split()[0] for s in lines] == labels, "missing, extra or unordered records")
    rows = []
    for line in lines:
        row = {}
        for pair in line.split()[1:]:
            key, value = pair.split("=")
            require(key not in row, "duplicate metric")
            row[key] = value if key in ("pc", "pyosys") else int(value)
        rows.append(row)
    return rows


def matches(row, **expected):
    require(all(row[k] == v for k, v in expected.items()), f"{row} expected {expected}")


def validate_controller(logs, cells):
    proof, = parse(logs["formal"], ["F21_PASS"])
    matches(proof, transition=2, recovery=16, witness=12, config_bits=25, pyosys="0.71.post40")
    cells["V010.symbolic_reset_pins"] = 1 << proof["config_bits"]
    rows = parse(logs["policy"], ["P21_AGE"]*16 + ["P21_BATCH"]*8 + ["P21_REFRESH"]*2 + ["P21_PASS"])
    matches(rows[-1], fairness=16, batches=8, refresh=2)
    for i, row in enumerate(rows[:16]):
        d, p, rank = i//4, i//2 % 2, i % 2
        matches(row, domain=d, pressure=p, rank=rank, hits=8, age=34+12*p, refresh=2*p)
        cells[f"V007.domain{d}.pressure{p}.rank{rank}.ages23_24_25"] = row["hits"]
    for i, row in enumerate(rows[16:24]):
        r, w, sustain = i//4, i//2 % 2, i % 2
        matches(row, rr=r, wr=w, sustained=sustain, writes=4+4*sustain, age=14+12*sustain, switches=3)
        cells[f"V005.read{r}.write{w}.sustained{sustain}.both_turns"] = row["switches"]
    for busy, row in enumerate(rows[24:26]):
        matches(row, busy=busy, pre=16*busy, rank0=97+11*busy, rank1=98+19*busy)
        for r in range(2):
            cells[f"V004.busy{busy}.rank{r}.first_eligible"] = 1
    rows = parse(logs["stress"], ["S21_RESTART"]*8 + ["S21_QUEUE"]*2 + ["S21_REFRESH", "S21_PASS"])
    for i, row in enumerate(rows[:8]):
        matches(row, phase=i//2, acknowledged=i%2, retained=1, cleared=1)
        for test in ("retained", "cleared"):
            cells[f"V009.phase{i//2}.ack{i%2}.{test}"] = row[test]
    for i, row in enumerate(rows[8:10]):
        matches(row, dependent=i, full=128, empty=128, completed=1024)
        require(row["simultaneous"] >= row["full_dual"] > 0 and row["paired_done"] > 0, "paired completions")
        cells[f"V006.dependent{i}.full_drain"] = row["empty"]
        cells[f"V006.dependent{i}.paired_final"] = row["paired_done"]
    for key in ("busy", "idle", "same_edge"):
        cells["V004.refresh."+key] = rows[-2][key]
    matches(rows[-1], returns=2088, cycles=20076)
    rows = parse(logs["masks"], ["S21_MASK"]*16 + ["S21_MASK_PASS", "S21_PASS"])
    for offset, row in enumerate(rows[:16]):
        matches(row, offset=offset, masks=65536)
        cells[f"V008.start{offset}.exact_and_aligned_neighbors"] = row["masks"]
    matches(rows[-2], completed=4194304, beats=6029312+4194304, split=4194304)
    matches(rows[-1], returns=4194304)
    require(rows[-2]["refresh"] > 0 and 0 < rows[-1]["cycles"] < 80000000, "mask duration")


def validate_traffic(logs, cells):
    for i in range(8):
        summary, *classes = parse(logs[f"mix{i}"], ["L21_PASS"]+["L21_CLASS"]*4)
        matches(summary, mode=i, bytes=20736, beats=2592, scalar=1960, vector=128,
                fills=128, wb=124, recalls=112, peak=1 if i & 4 else 8)
        for k, n in enumerate((128, 128, 124, 1960)):
            matches(classes[k], kind=k, count=n, bytes=n*(16 if k in (0, 2) else 8))
            require(classes[k]["latency"] >= n, "missing class latency")
        require(0 < summary["p99"] <= 2048, "latency")
        if i & 4:
            matches(summary, full=0, blocked=0)
            require(summary["cycles"] >= 2339*96, "paced load")
        else:
            require(summary["cycles"] >= summary["full"] >= summary["blocked"] >= summary["cycles"]/2,
                    "insufficient pressure")
        cells[f"V011.channels{1+i%2}.closed{i//2%2}.paced{i//4}"] = summary["simultaneous"]
    for seed, policy in MESH:
        d, m, s = parse(logs[f"mesh{seed}-{policy}"], ["M21_DRAM", "M21_MESH", "M21_SYSTEM"])
        matches(s, seed=seed, tiles=32, harts=64, stores=192, atomic=64, sent=s["delivered"],
                retired=1728+2*(s["reads"]-192), grants=s["requests"]+256,
                acks=s["probes"]+s["grants"]-s["dirty"])
        require(min(s["requests"], s["reads"]) >= 192 and s["dirty"] >= 64 and
                s["sent"] == 3*s["grants"] + 2*s["probes"] and 0 < s["cycles"] <= 30000, "mesh")
        matches(m, adaptive=policy, accesses=s["grants"], writebacks=d["writebacks"])
        require(m["issued"] >= m["fills"] >= m["useful"] >= 0 and bool(m["fills"]) == bool(policy)
                and 0 < m["hits"] < m["accesses"], "cache accounting")
        matches(d, beats=2*d["requests"], requests=m["accesses"]-m["hits"]+m["fills"]+m["writebacks"])
        require(2 <= d["peak"] <= 8 and min(d[k] for k in ("refresh", "parallel", "writebacks", "reloads")) > 0,
                "DRAM integration")
    for i in range(2):
        entry, run = parse(logs[f"linux{i}"], ["K21_ENTRY", "K21_PASS"])
        matches(entry, pc="ffffffff800d4650", records=1792, cycles=run["entry"])
        matches(run, mode=i, records=2099, supervisor=2083, vectors=2, atomics=2, loads=236, stores=734, user=0)
        require(0 < run["entry"] < run["probe"] < run["cycles"] and run["refresh"] > 0, "Linux entry")


def build(logs, version):
    expected = {"formal", "stress", "masks", "policy", "linux0", "linux1"}
    expected.update(f"mix{i}" for i in range(8))
    expected.update(f"mesh{s}-{p}" for s, p in MESH)
    require(set(logs) == expected and version.startswith("Verilator 5.054 "), "campaign inventory")
    cells = {}
    validate_controller(logs, cells)
    validate_traffic(logs, cells)
    require(all(v > 0 for v in cells.values()), "empty cell")
    return dict(cpu=21, wave=3, status="pass", graduation="open", verilator=version,
                scope="finite controller and coherent mesh tests plus separate one-hart early Linux entry",
                source_hashes=sources(), linux=dict(image=HEX, symbols=SYMBOLS, harts=1, release="6.12.60"),
                defined=len(cells), cells=cells, unhit=[], observations=logs)


def check(record):
    expected = build(record["observations"], record["verilator"])
    require(record == expected, "stale archive, mismatched counters or unsupported claim")


def negative_tests(record):
    from copy import deepcopy
    for path, value in [
        (("observations", "policy", 0), "P21_AGE domain=1 pressure=0 rank=0 hits=8 age=34 refresh=0"),
        (("observations", "masks", 7), "S21_MASK offset=7 masks=65535"),
        (("observations", "mix6"), []), (("observations", "mesh21-1"), []),
        (("observations", "linux0"), record["observations"]["linux1"]),
        (("observations", "formal"), []), (("linux", "harts"), 64),
        (("defined",), 0), (("source_hashes",), {}), (("graduation",), "complete")]:
        copy = deepcopy(record)
        dest = copy
        for field in path[:-1]:
            dest = dest[field]
        dest[path[-1]] = value
        try:
            check(copy)
        except (ValueError, KeyError):
            continue
        raise ValueError(f"negative test survived {path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("check", "run"))
    parser.add_argument("--guest", default="obj_dir/guest")
    parser.add_argument("--verilator", default="verilator")
    args = parser.parse_args()
    if args.action == "run":
        OUT.mkdir(parents=True, exist_ok=True)
        version = subprocess.check_output([args.verilator, "--version"], text=True).strip()
        initial = sources()
        logs = {}
        for name, text in runs(args.guest):
            (OUT/(name+".log")).write_text(text)
            logs[name] = extract(text)
        result = build(logs, version)
        require(result["source_hashes"] == initial, "inputs changed during run")
        (OUT/"results.json").write_text(json.dumps(result, sort_keys=True, indent=2)+"\n")
    else:
        result = json.loads(ARCHIVE.read_text())
    check(result)
    negative_tests(result)
    print(f'CPU21 Wave 3 finite checks passed. {result["defined"]} measured cells, '
          '4 coherent programs, 2 single-hart kernel entries, 10 archive negatives. Graduation open.')

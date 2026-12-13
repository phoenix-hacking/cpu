"""Replay CPU26 finite evidence from the simulation markers and RTL hit maps.

For a new capture use --record with the successful 'make regress' log and
leave obj_dir/uvm.dat in place. The default audit uses only committed files.
"""
import argparse
from hashlib import sha256
from itertools import product
from math import prod
import json
from pathlib import Path
import re

HERE = Path(__file__).resolve().parent
CPU = HERE.parent
TRANSCRIPT = HERE / "transcript.txt"
RESULT = HERE / "results.json"
GROUPS = {
    "ecc": (3, 72 * 73 // 2),
    "parity": (2, 32 * 33 // 2),
    "authority": (4, 4, 2, 3, 3),
    "lanes": (2, 2, 6),
    "scrub": (2, 4, 2),
    "metadata": (3, 4, 4, 4),
    "deposits": (4, 6),
    "delivery": (4, 3, 4, 5, 2),
    "log": (4, 4, 2, 2, 3),
    "authorization": (6, 8),
    "observers": (4, 3, 4),
    "reuse": (4, 4, 2),
    "reset": (2, 10),
    "saturated": (2, 7),
}
SCENARIOS = [
    "ecc properties", "parity", "authority lanes", "scrub", "storage stop",
    "metadata deposits", "delivery uvm", "log firmware", "authorization",
    "observers reuse sibling", "reset saturated", "mutants",
]
MUTANTS = {"decode": "ECC_ORACLE", "version": "STALE_SCRUB",
           "propagate": "ECC_LEDGER", "authorize": "DEBUG_POLICY"}
SUMMARY = """V001_PASS cases=7884 corrected=216 contained=7668 paths=3
V002_PASS cases=1056 odd_active=32 even_active=496 inactive=528
V003_PASS cells=288 contained=96 dirty_and_clean=1
V004_PASS races=16 second_upset=1
V005_PASS storage_cells=48
V006_PASS cells=192 sites=3 phases=4 pairs=16
V007_PASS cells=480 retry_success=96 poison=80 link_fail=240 dma_write=1 context_reject=1
V008_PASS reports=258 saturation=255 overflow=256 simultaneous=1
V009_PASS negatives=48 clean_bist=64 stuck_detected=1
V010_PASS paired_cells=48
V011_PASS reset_cells=20
DIRECTORY_STORAGE_PASS cells=24
DIRECTORY_DATA_PASS corrected=16 contained=8
REUSE_PASS pairs=32
FULL_RESET_PASS cells=14
LOG_MATRIX_PASS cells=192
SMT_PAIR_PASS public_records=105
EDAC_PASS records=2 isolate=1 overflow_stop=1 core_stop=1
CPU26_UVM_PASS transactions=64 cross=64
G17_INHERITED_PASS seed=1 pairs=21
G17_INHERITED_PASS seed=42 pairs=21
MOVE_PASS tiles=64 pre=256 post=128 generation=1 moves=1
IMAGE_PASS""".splitlines()
PREFIXES = {s.split()[0] for s in SUMMARY} | set("""
CROSS STORAGE_HIT SERVICE_PASS CORE_STOP_PASS FIRMWARE_PASS MUTANT_CAUGHT
ECC_PROVED LANE_COST SCRUB NUMA_PASS LITMUS_PASS W20_TRANSLATE EDAC_SAMPLE
CPU26_RECOVERY SYSTEM_PASS K22_ENTRY
""".split())


def require(ok, what):
    if not ok:
        raise ValueError(f"CPU26 missing, unexpected or stale evidence for {what}")


def capture(logs):
    rows = []
    for log in logs:
        for line in log.read_text().splitlines():
            if not line.strip():
                continue
            require(not re.search(r"%Error|%Fatal|^make.*\*\*\*|^Traceback ", line), log)
            # The repository may invoke a pinned Verilator by absolute path.
            line = re.sub(r"^\S*/verilator ", "verilator ", line)
            if line.split()[0] in PREFIXES or re.fullmatch(r"UVM_(WARNING|ERROR|FATAL)\s*:\s*\d+", line):
                rows.append(line)
            elif line.startswith(("verilator --lint-only -DSYNTHESIS", "verilator --cc --hierarchical --unroll-count 4 -DSYNTHESIS")):
                rows.append(line)
    data = (CPU / "obj_dir/uvm.dat").read_text()
    counters = re.findall(r"cases\.all_cells\.<auto_(\d+),auto_(\d+),auto_(\d+),auto_(\d+)>' (\d+)", data)
    for *coords, n in sorted(counters):
        rows.append("UVM_CELL " + " ".join(coords) + " " + n)
    return "\n".join(rows) + "\n"


def validate(raw):
    lines = raw.splitlines()
    for marker in SUMMARY:
        require(lines.count(marker) == 1, marker)

    def rows(key):
        return [s for s in lines if s.split()[0] == key]

    def numeric(key):
        return [{k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", s)} for s in rows(key)]

    def one(key):
        found = numeric(key)
        require(len(found) == 1, key)
        return found[0]

    def cartesian(label, observed, *axes):
        require(sorted(observed) == sorted(product(*axes)), label)
        return len(observed)

    cells = {}
    require(len(rows("CROSS")) == len(GROUPS), "cross count")
    for _, key, mask in map(str.split, rows("CROSS")):
        size = prod(GROUPS[key])
        require(key not in cells and int(mask, 16) == (1 << size) - 1, key)
        cells[key] = int(mask, 16).bit_count()
    storage = numeric("STORAGE_HIT")
    cells["storage"] = cartesian("storage", [(x["phase"], x["site"]) for x in storage if x["cycle"] > 0],
                                 range(6), range(8))
    cells["stop"] = cartesian("stop", [(x["site"], x["cycle"]) for x in numeric("CORE_STOP_PASS")],
                              range(1, 5), (10, 24, 50))
    bins = [tuple(map(int, s.split()[1:])) for s in rows("UVM_CELL")]
    require(all(b[-1] == 1 for b in bins), "zero UVM hits")
    cells["uvm"] = cartesian("uvm", [b[:-1] for b in bins], range(4), range(4), range(2), range(2))
    for level in ("UVM_FATAL", "UVM_ERROR"):
        require([int(s.split()[-1]) for s in rows(level)] == [0], level)
    cells["sibling"] = len(rows("SMT_PAIR_PASS"))
    samples = [int(s.split()[1], 16) for s in rows("EDAC_SAMPLE")]
    require(len(samples) == 2 and [n & 0xffff for n in samples] == [0xff2f, 0x0149]
            and all((n >> 60) == 2 for n in samples), "EDAC replay records")
    service = one("SERVICE_PASS")
    require(service["admitted"] == service["completed"] + service["cancelled"]
            and service["cancelled"] == 74 and service["completed"] == 5327, "conservation")
    fw = numeric("FIRMWARE_PASS")
    cells["firmware"] = cartesian("firmware", [(x["poison"],) for x in fw
        if x["acks"] == x["notifications"] == 1 and x["cycles"] > x["records"] > 0], range(2))
    expected = [f"MUTANT_CAUGHT {k} checker={v}" for k, v in MUTANTS.items()]
    require(sorted(rows("MUTANT_CAUGHT")) == sorted(expected), "checker controls")
    cells["mutants"] = len(expected)
    properties = [s.split()[1] for s in rows("ECC_PROVED") if int(s.split()[-1]) > 0]
    require(properties == "clean single double parity linear balanced".split(), "ECC proof")
    cells["properties"] = len(properties)
    cost = {s.split()[1]: {"gates": int(s.split()[3]), "levels": int(s.split()[5])}
            for s in rows("LANE_COST")}
    require(sorted(cost) == ["balanced", "parity", "secded"] and
            all(min(x.values()) > 0 for x in cost.values()), "logic cost")
    scrub = numeric("SCRUB")
    require([(x["period"], x["scans"], x["repair_latency"]) for x in scrub if x["cycles"] == 512] ==
            [(0, 0, 0), (1, 511, 17), (4, 128, 62), (16, 32, 242)], "scrub sweep")
    vm = numeric("W20_TRANSLATE")
    require([x["seed"] for x in vm if x["queries"] == 540 and x["completions"] == 506
             and x["kills"] == 34] == [22, 71, 2026], "translation")
    numa, litmus = one("NUMA_PASS"), one("LITMUS_PASS")
    require(numa["completed"] == numa["local"] + numa["remote"] == 8886 and
            numa["moves"] == 22 and numa["seed"] == 26 and litmus["amos"] == 45
            and litmus["harts"] == 8 and litmus["records"] == 446, "inherited coherence")
    systems = numeric("SYSTEM_PASS")
    require([(x["tiles"], x["leader"], x["records"], x["grants"], x["placements"]) for x in systems]
            == [(64, 0, 1408, 384, 0), (64, 0, 1408, 384, 0),
                (4, 0, 26628, 3940, 24), (4, 7, 26616, 3943, 24)], "processor runs")
    require([x["corrected"] for x in numeric("CPU26_RECOVERY")] == [0, 1, 0, 1], "recoveries")
    entries = rows("K22_ENTRY")
    syms = json.loads((CPU / "kernel/pinned.json").read_text())["symbols"]
    require(len(entries) == 16, "Linux hart count")
    for offset, leader in ((0, 0), (8, 7)):
        actual = [(int(s.split()[1][2:]), int(s.split()[-1][3:], 16)) for s in entries[offset:offset+8]]
        require(sorted(actual) == [(h, syms["start_kernel" if h == leader else "smp_callin"])
                                   for h in range(8)], f"Linux leader {leader}")
    require([x["grants"] for x in systems] == [x["local"] + x["remote"] for x in systems]
            and all(x["cycles"] > 0 and x["columns"] > 0 for x in systems), "system accounting")
    for top in ("cpu22_numa", "cpu26_ras_ctrl", "cpu26_core"):
        require(any("--top-module " + top in line and "-DSYNTHESIS" in line
                    for line in rows("verilator")), top)
    return dict(cpu=26, status="pass", wave=3, stage_graduation="open",
                scope="CPU26 finite campaigns on CPU22, CPU23 to CPU25 integration pending",
                verification_closure="not_claimed", defined=sum(cells.values()), unhit=[],
                cells=cells, dimensions=GROUPS, systems=systems, service=service, firmware=fw,
                uvm_warnings=int(rows("UVM_WARNING")[0].split()[-1]), formal=properties,
                cost=cost, scrub=scrub, vm=vm, numa=numa, litmus=litmus)


def controls(raw):
    # Test the audit itself without modifying files or any DUT input.
    changes = [
        ("CROSS scrub ffff", "CROSS scrub fffe"),
        ("UVM_CELL 0 0 0 0 1", "UVM_CELL 1 0 0 0 1"),
        ("STORAGE_HIT phase=5 site=7", "STORAGE_HIT phase=5 site=6"),
        ("checker=ECC_ORACLE", "checker=unrelated"),
        ("ECC_PROVED balanced", "ECC_SKIPPED balanced"),
        ("K22_ENTRY h=7", "K22_ENTRY h=0"),
        ("CPU26_RECOVERY corrected=1", "CPU26_RECOVERY corrected=0"),
        ("FIRMWARE_PASS poison=1", "FIRMWARE_PASS poison=0"),
    ]
    for original, changed in changes:
        require(original in raw, original)
        try:
            validate(raw.replace(original, changed, 1))
        except ValueError:
            continue
        raise ValueError(f"Invalid record accepted for {original}")
    return len(changes)


def audit(record):
    raw = capture(record) if record else TRANSCRIPT.read_text()
    report = validate(raw)
    report["audit_controls"] = controls(raw)
    requirements = json.loads((HERE / "requirements.json").read_text())["requirements"]
    for index, groups in enumerate(SCENARIOS, 1):
        row = requirements[index - 1]
        require(row["id"] == f"CPU26-V{index:03}" and row["status"] == "checked", row["id"])
        item, = row["interaction_evidence"]
        require(item["hit_cells"] == item["required_cells"] == groups.split() and
                all(g in report["cells"] for g in groups.split()), row["id"])
    require(requirements[-1]["id"] == "CPU26-G001" and requirements[-1]["status"] == "open",
            "parallel graduation boundary")
    files = [CPU / "Makefile", *CPU.glob("*.f")]
    for folder in ("rtl", "tb", "firmware", "kernel", "verification"):
        files.extend(f for f in (CPU / folder).rglob("*") if f.is_file() and
                     f not in (RESULT, TRANSCRIPT) and f.suffix != ".pyc")
    hashes = {"cores/cpu26/" + f.relative_to(CPU).as_posix(): sha256(f.read_bytes()).hexdigest()
              for f in sorted(files)}
    hashes["cores/cpu26/verification/transcript.txt"] = sha256(raw.encode()).hexdigest()
    report["source_hashes"] = hashes
    output = json.dumps(report, sort_keys=True, indent=2) + "\n"
    if record:
        TRANSCRIPT.write_text(raw)
        RESULT.write_text(output)
    require(RESULT.read_text() == output, "source, results or transcript")
    print(f'CPU26_REPORT_PASS checks={report["defined"]} sources={len(hashes)} G001=open')


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--record", nargs="+", type=Path)
    audit(parser.parse_args().record)

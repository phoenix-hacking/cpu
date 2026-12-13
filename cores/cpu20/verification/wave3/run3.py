"""Execute CPU20's local SV environments and reconstruct finite Wave 3 coverage."""
from collections import Counter
from itertools import product
from pathlib import Path
import argparse
import copy
import hashlib
import json
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import run as bank
from run import require, SEEDS

W = Path("verification/wave3")
ARCHIVE = W / "results.json"
GUEST = Path("obj_dir/kernel/linux.json")
VM = {"fence": 36, "join": 36, "perm": 192, "walk": 18, "warm": 8}
HELPER = {"pointer": 16, "policy": 32}
EXPECTED = {
    ".config": "0d7db7e25700195c541ca9357032d8ba4551f2eae262e31a666403e649e90cb8",
    "arch/riscv/boot/Image": "178dd8b653f8c1151402f967b4ae55dc06a7e7177363ed4b416d74851275deb5",
    "cpu17.dtb": "4cfab465acfe0cbc2cf9e55083d3b1ff1372441abb8b09e1bab2ff6498984deb",
    "cpu17.hex": "9140573af75722b3bdb3a8529e66aa5c87f4145e86ef804cd3b8d7c46e497cca",
    "symbols.json": "a4b1f208a6fae0b8b39609c0346ab5d1b69974ec0119d2669736d331b4185a00",
}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def sources():
    paths = [bank.ARCHIVE, *(p for p in W.rglob("*") if p.suffix in
                             {".py", ".sv", ".svh", ".c", ".dts", ".sh", ".mk"})]
    return {**bank.hashes(), **{"cores/cpu20/"+str(p): digest(p.read_bytes()) for p in paths}}


def built(name):
    """Verilator records when each input was actually read, even during long builds."""
    directory = Path("obj_dir")/name
    bank_files = Path("rtl.f").read_text().splitlines()
    full = Path("system.f").read_text().splitlines()[:-1]
    extra = str(W)+"/"
    files = {
        "remap": [extra+"cpu20_remap.sv"],
        "kernel": full+["rtl/vm/cpu17_home.sv", extra+"kernel/cpu20_kernel_tb.sv"],
        "reference": [extra+"kernel/cpu17_reference.sv", extra+"kernel/differential.svh"],
        "inherited": full+[extra+"cpu20_inherited_tb.sv"],
        "vm": [f"rtl/vm/cpu20_{x}.sv" for x in ("vm_pkg", "l2_tlb", "ptw_cluster")]+[extra+"cpu20_vm_tb.sv"],
        "helper": bank_files+["rtl/vm/cpu20_pointer.sv", extra+"cpu20_pointer_tb.sv"]
    }[name]
    records, = directory.glob("*__verFiles.dat")
    seen = set()
    for line in records.read_text().splitlines():
        if line.startswith("C "):
            require("--assert" in line and (name in ("reference", "remap") or "--timing" in line), "simulation options")
        if not line.startswith("S "):
            continue
        src = line.split('"')[-2]
        if src in files:
            stat = Path(src).stat()
            fields = line.split()
            require(int(fields[1]) == stat.st_size and int(fields[5])*10**9+int(fields[6]) ==
                    stat.st_mtime_ns <= (directory/"sim").stat().st_mtime_ns, f"stale {name} input {src}")
            seen.add(src)
    require(seen == set(files), f"missing {name} inputs {set(files)-seen}")


def run_sim(name, *args):
    proc = subprocess.run([f"obj_dir/{name}/sim", *args], text=True, timeout=240,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    require(proc.returncode == 0 and not re.search(r"%(Fatal|Warning|Error)", proc.stdout), proc.stdout[-1200:])
    rows = [s for s in proc.stdout.splitlines() if s.startswith(("G17_", "W20_", "A20_"))]
    print(name, *args, rows[-1], flush=True)
    return rows


def remap():
    data = []
    for scope, delay in product(range(4), (0, 7)):
        with tempfile.TemporaryDirectory(dir="obj_dir/remap") as tmp:
            image, trace = Path(tmp)/"guest.hex", Path(tmp)/"events"
            args = [f"+IMAGE={image}", f"+LOG={trace}", f"+SCOPE={scope}"]
            reference = ["obj_dir/remap/sim", *args]
            subprocess.run([*reference, "+GENERATE"], check=True, stdout=subprocess.DEVNULL)
            summary = [s for s in run_sim("kernel", *args, "+DIFF", f"+DELAY={delay}")
                       if s.startswith(("A20_VM ", "G17_DRAIN "))]
            checked = run_sim("remap", *args)
            negative = subprocess.run([*reference, "+STALE"], text=True, stdout=subprocess.PIPE,
                                      stderr=subprocess.STDOUT, timeout=30)
            first = next((s for s in negative.stdout.splitlines() if "%Fatal:" in s), "")
            require(negative.returncode != 0 and first.endswith(": W20_REMAP_DATA"), "stale remap control")
            data.append(dict(scope=scope, delay=delay, trace=digest(trace.read_bytes()),
                             image=digest(image.read_bytes()), summary=summary,
                             checked=checked, negative=first))
    return data


def validate_remap(cases, hits):
    images = {}
    require(len(cases) == 8 and len({c["trace"] for c in cases}) == 8, "remap matrix")
    for (scope, delay), case in zip(product(range(4), (0, 7)), cases):
        require((case["scope"], case["delay"]) == (scope, delay) and
                images.setdefault(scope, case["image"]) == case["image"] and
                case["negative"].endswith(": W20_REMAP_DATA") and "%Fatal:" in case["negative"],
                "remap order or negative")
        test, = case["checked"]
        s, harts, splits, loads, cycles = values(test, "W20_REMAP", "scope harts split loads cycles")
        require((s, harts, splits, loads) == (scope, 2, 2, 4) and cycles > 0, "remap summary")
        v0, v1, drain = case["summary"]
        require(drain == f"G17_DRAIN cycles={cycles} retired=24,24", "remap retirement")
        for h, row in enumerate((v0, v1)):
            owner, cached, walks, pwc, reads, merged, huge = values(row, "A20_VM",
                "hart hits walks pwc reads merged large")
            require(owner == h and cached > 0 and walks >= 3 and reads >= 6 and
                    huge >= 2 and merged == 0, "remap walk totals")
        hits[f"remap_{scope}_{delay}"] += 1
    require(len(set(images.values())) == 4, "missing fence operand encoding")


def mutation(verilator, jobs):
    # Removing only the epoch comparison must make a stale, readable PTE
    # visible on the response port, before the replacement can be installed.
    files = [Path("rtl/vm/cpu20_"+s+".sv") for s in ("vm_pkg", "l2_tlb", "ptw_cluster")]
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = files.pop()
        bad = root / src.name
        needle = "wire stale=snapshot[h]!=generation || wrapped[h];"
        text = src.read_text()
        require(text.count(needle) == 1, "ambiguous generation mutation")
        bad.write_text(text.replace(needle, "wire stale=wrapped[h];"))
        build = subprocess.run([verilator, "--binary", "--timing", "--assert", "-j", str(jobs),
                                "-MAKEFLAGS", "OPT_FAST=-O0 OPT_SLOW=-O0", "--top-module", "cpu20_vm_tb",
                                *files, bad, W/"cpu20_vm_tb.sv", "--Mdir", root/"build", "-o", "sim"],
                               text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        require(build.returncode == 0, build.stdout[-1000:])
        proc = subprocess.run([root/"build/sim", "+SEED=20"], text=True, timeout=60,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        failure = next((s for s in proc.stdout.splitlines() if "%Fatal:" in s), "")
        require(proc.returncode != 0 and failure.endswith(": VM_REVOKED_READ"), proc.stdout[-800:])
        print("generation", failure, flush=True)
        return failure


def values(row, title, fields):
    parts = row.split()
    keys = fields.split()
    require(parts[0] == title and [p.split("=")[0] for p in parts[1:]] == keys, "malformed "+title)
    return [int(p.split("=")[1]) for p in parts[1:]]


def cross(rows, groups, hits):
    wanted = {f"{key}_{i}" for key, n in groups.items() for i in range(n)}
    require(sorted(rows) == sorted("W20_CELL "+key for key in wanted), "missing or repeated SV bin")
    hits.update(wanted)


def validate_guest(g, hits):
    require(g["artifacts"] == EXPECTED and g["linux"] == "6.12.60" and len(g["boots"]) == 2 and
            set(g["toolchain"]) == {"compiler", "linker", "dtc"}, "unrecognized guest")
    labels = [f"{s}-{d}" for s, d in product((1, 2, 17, 42), (0, 7))]
    require(set(g["differential"]) == set(labels), "differential matrix")
    traces = set()
    images = {}
    for key, case in [*enumerate(g["boots"]), *g["differential"].items()]:
        boot = type(key) is int
        expected = {0: ["G17_VECTOR_DATA", "G17_KERNEL_PRIV"],
                    "17-7": ["G17_RETURN_ID", "G17_RETURN_VALUE", "G17_ARCH_REGISTER",
                             "G17_ACQUIRE", "G17_FENCED_SB"]}.get(key, [])
        require(case["negative"] == expected and re.fullmatch("[a-f0-9]{64}", case["trace"]) and
                case["trace"] not in traces and re.fullmatch("[a-f0-9]{64}", case["image"]),
                "kernel identity or negative")
        traces.add(case["trace"])
        if boot:
            require(case["image"] == EXPECTED["cpu17.hex"], "kernel image")
        else:
            seed = int(key.split("-")[0])
            require(images.setdefault(seed, case["image"]) == case["image"], "differential image drift")
        v0, v1, drain = case["summary"]
        a0, a1, passed = case["checked"]
        cycles, req, rsp, fetches, reads, writes = values(passed, "G17_REFERENCE_PASS",
            "cycles requests responses fetches reads writes")
        # The reference counts normal reads separately from LR. The
        # differential test retires one LR and one successful SC per hart.
        reservations = 0 if boot else 2
        require(req == rsp == fetches+reads+writes+reservations and
                min(fetches, reads, writes) > 0, "memory totals")
        totals = []
        for h, (v, a) in enumerate(((v0, a0), (v1, a1))):
            owner, cached, walks, pwc, pte, merged, huge = values(v, "A20_VM",
                "hart hits walks pwc reads merged large")
            require(owner == h and pte >= walks and min(cached, pwc, merged, huge) >= 0, "walk PMU")
            if boot:
                hart, primary, m, s, u, high, reloc, entry, probe, vec, stores = values(a, "G17_KERNEL",
                    "hart primary m s u high relocation entry_cycle probe_cycle vector stores")
                require((hart, primary, m, u, reloc, vec, stores) == (h, int(key == h), 16, 0, 1, 4, 4)
                        and min(high, s, cached, huge) > 0 and 0 < entry < probe < cycles and pte >= 2,
                        "incomplete supervisor boot")
                totals.append(m+s)
            else:
                record = re.fullmatch(r"G17_ARCH hart=(\d) records=(\d+) loops=(\d+) polls=(\d+) first=(\d+) payload=([\da-f]+)", a)
                require(record and int(record[1]) == h and int(record[3]) == 7+seed%19 and
                        int(record[4]) > 0, "differential record")
                totals.append(int(record[2]))
        require(drain == f"G17_DRAIN cycles={cycles} retired={totals[0]},{totals[1]}", "retirement totals")
        hits[("linux_" if boot else "diff_")+str(key)] += 1
        hits.update(expected)


def reconstruct(raw):
    prior = json.loads(bank.ARCHIVE.read_text())
    bank.verify(prior)
    hits = Counter()
    require(set(raw) == {"vm", "helper", "inherited", "mesh", "generation", "guest", "remap"}, "campaign fields")
    require(len(raw["vm"]) == 3, "seed count")
    for seed, rows in zip(SEEDS, raw["vm"]):
        cross(rows[:-1], VM, hits)
        s, n, done, killed, reads, stalls, restarts, merged, pwc = values(rows[-1], "W20_TRANSLATE",
            "seed queries completions kills reads stalls restarts merged pwc")
        require(s == seed and n == done+killed and n > 500 and killed == 34 and reads > n and
                stalls > 0 and restarts >= 37 and merged >= 39 and pwc > 0, "translation accounting")
    cross(raw["helper"][:-1], HELPER, hits)
    require(raw["helper"][-1] == "W20_HELPER checked=60 chains=16 transitions=32", "helper summary")
    require(len(raw["inherited"]) == 2 and len(raw["mesh"]) == 4, "workload count")
    for seed, rows in zip((1, 42), raw["inherited"]):
        require(rows[-1] == f"G17_INHERITED_PASS seed={seed} pairs=21", "inherited result")
        seen = []
        for line in rows[:-1]:
            h, k, n, loops, stores, records, requests, cycles = values(line, "G17_CELL",
                "hart kernel n loops stores records requests cycles")
            require(min(loops, records, requests, cycles) > 0 and stores >= 0, "inherited progress")
            seen.append((h, k, n))
            hits[f"work_{h}_{k}_{n}"] += 1
        require(sorted(seen) == list(product(range(2), range(7), (1, 8, 19))), "inherited matrix")
    for i, (s, enabled) in enumerate(product(SEEDS[:2], (0, 1))):
        rows = raw["mesh"][i]
        require(rows[:-1] == prior["raw"]["system"][i] and rows[-1] ==
                f"A20_RESTART seed={s} adaptive={enabled} harts=32 retained=32 epoch=21 pointers={32*enabled}",
                "warm handoff")
        hits[f"restart_{s}_{enabled}"] += 1
        hits[f"ablation_{s}"] += 1
    require("%Fatal:" in raw["generation"] and raw["generation"].endswith(": VM_REVOKED_READ"),
            "stale permission negative")
    hits["mutant_generation"] = 1
    hits.update("mutant_"+name for name in prior["raw"]["negative"])
    validate_remap(raw["remap"], hits)
    validate_guest(raw["guest"], hits)
    return dict(cpu=20, wave=3, status="pass", stage_graduation="open", verification_closure="not_claimed",
                source_hashes=sources(), raw=raw, raw_sha256=digest(json.dumps(raw, sort_keys=True).encode()),
                defined=len(hits), cells=dict(hits), unhit=[])


def verify(record):
    require(record == reconstruct(record["raw"]), "inconsistent CPU20 Wave 3 evidence")


def archive_checks(record):
    verify(record)
    for edit in (lambda x: x["raw"]["vm"][0].pop(0),
                 lambda x: x["raw"]["guest"]["boots"][1]["checked"].pop(),
                 lambda x: x["raw"]["inherited"][0].pop(6),
                 lambda x: x["raw"]["mesh"][2].pop(),
                 lambda x: x["raw"].update(generation="%Fatal: unrelated"),
                 lambda x: x["raw"]["guest"]["differential"]["17-7"]["negative"].pop(),
                 lambda x: x["source_hashes"].popitem()):
        changed = copy.deepcopy(record)
        edit(changed)
        try:
            verify(changed)
        except ValueError:
            continue
        raise ValueError("accepted damaged Wave 3 evidence")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("action", choices=("check", "measure", "kernel-check", "replay", "mutate"))
    ap.add_argument("--verilator", default="verilator")
    ap.add_argument("--jobs", type=int, default=2)
    args = ap.parse_args()
    if args.action == "mutate":
        mutation(args.verilator, args.jobs)
        sys.exit()
    if args.action != "measure":
        archived = json.loads(ARCHIVE.read_text())
        archive_checks(archived)
        print(f"CPU20 Wave 3 archive passed, {archived['defined']} cells, seven rejection tests")
        if args.action == "check":
            sys.exit()
        if args.action == "kernel-check":
            built("reference")
            built("kernel")
            require(json.loads(GUEST.read_text()) == archived["raw"]["guest"], "kernel replay drift")
            print("Both supervisor boots and all eight differential runs match the archive")
            sys.exit()
    bank.built("system")
    for tier in ("helper", "vm", "inherited", "remap", "kernel"):
        built(tier)
    if args.action == "measure":
        built("reference")
    raw = dict(vm=[run_sim("vm", f"+SEED={s}") for s in SEEDS], helper=run_sim("helper"), remap=remap(),
               inherited=[run_sim("inherited", f"+SEED={s}") for s in (1, 42)],
               mesh=[run_sim("system", f"+SEED={s}", flag, "+WARM")
                     for s, flag in product(SEEDS[:2], ("+BASELINE", "+ADAPTIVE"))],
               generation=mutation(args.verilator, args.jobs))
    raw["guest"] = json.loads(GUEST.read_text()) if args.action == "measure" else archived["raw"]["guest"]
    Path("obj_dir/wave3-raw.json").write_text(json.dumps(raw, indent=2, sort_keys=True)+"\n")
    result = reconstruct(raw)
    if args.action == "replay":
        require(result == archived, "Wave 3 replay drift")
    Path("obj_dir/wave3.json").write_text(json.dumps(result, indent=2, sort_keys=True)+"\n")
    print(f"CPU20 Wave 3 passed, {result['defined']} measured cells, graduation open")

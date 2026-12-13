"""Run CPU18's SV checkers and reconstruct their finite coverage from the logs."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess

from mutations import MUTANTS, mutations

SEEDS = (18, 73)
SCALES = (3, 8)
ARCHIVE = Path("verification/results.json")
DATABASE = Path("obj_dir/uvm/joins.dat")
EXTRA = {2: 8, 4: 8, 5: 16, 7: 8, 6: 12, 11: 8}
NATIVE = re.compile(r"ownership\.<tiles\[(\d)\],locality\[(\d)\],prior\[(\d)\],mask\[(\d)\]>' (\d+)$")


def require(ok, why):
    if not ok:
        raise ValueError(why)


def hashes():
    paths = [Path(x) for x in ("Makefile", "tops.mk", "rtl.f", "fast.f", "uvm.f",
                              "verification/extended.mk", "verification/run.py",
                              "verification/mutations.py", "verification/test_archive.py")]
    for folder in ("rtl", "tb", "verification/uvm"):
        paths.extend(sorted(Path(folder).rglob("*.sv")))
    return {"cores/cpu18/" + str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}


def built(target, top, sources):
    directory = Path("obj_dir") / target
    manifest = (directory / f"V{top}__verFiles.dat").read_text().splitlines()
    require(any(s.startswith("C ") and "--assert" in s and "--timing" in s and top in s
                for s in manifest), f"wrong build flags for {target}")
    seen = set()
    for row in manifest:
        if not row.startswith("S "):
            continue
        name = row.split('"')[-2]
        if name in sources:
            stat = Path(name).stat()
            fields = row.split()
            require(int(fields[1]) == stat.st_size and
                    int(fields[5])*10**9 + int(fields[6]) == stat.st_mtime_ns and
                    stat.st_mtime_ns <= (directory/"sim").stat().st_mtime_ns, f"stale {target}/{name}")
            seen.add(name)
    require(set(sources) == seen, f"missing inputs in {target}: {set(sources)-seen}")


def run(target, *args):
    proc = subprocess.run([f"obj_dir/{target}/sim", *args], text=True, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=120)
    require(proc.returncode == 0 and "%Fatal" not in proc.stdout and "%Error" not in proc.stdout,
            proc.stdout[-1000:])
    return [s for s in proc.stdout.splitlines() if s.startswith(("C18_", "UVM_ERROR", "UVM_FATAL"))]


def directed(lines):
    """Encode consecutive cell events losslessly as [requirement, first, length]."""
    rows, spans = [], []
    for line in lines:
        match = re.fullmatch(r"C18_CELL v=(\d+) n=(\d+)", line)
        if match:
            v, n = map(int, match.groups())
            if spans and spans[-1][0] == v and sum(spans[-1][1:]) == n:
                spans[-1][2] += 1
            else:
                spans.append([v, n, 1])
        else:
            require(line.startswith("C18_PASS "), line)
            rows.append({"events": spans, "summary": line})
            spans = []
    require(not spans and len(rows) == 2, "missing home-map result")
    return rows


def collect(wave, args):
    rtl = Path("rtl.f").read_text().splitlines()
    for key, top in (("fast", "cpu18_tb"), ("uvm", "cpu18_uvm_top")):
        sources = Path(key+".f").read_text().splitlines()
        require(sources[:len(rtl)] == rtl, "inconsistent RTL")
        built(key, top, sources)
    built("system", "cpu18_system_tb", rtl + ["tb/cpu18_system_tb.sv"])
    raw = {"directed": [], "system": []}
    for w in range(1, wave+1):
        for agents in SCALES:
            for seed in SEEDS:
                raw["directed"].extend(directed(run("fast", f"+WAVE={w}", f"+AGENTS={agents}", f"+SEED={seed}")))
    for seed in SEEDS:
        raw["system"].extend(run("system", f"+SEED={seed}"))
    DATABASE.unlink(missing_ok=True)
    raw["uvm"] = run("uvm", "+verilator+coverage+file+"+str(DATABASE))
    raw["native"] = [m[0] for line in DATABASE.read_text().splitlines() if (m := NATIVE.search(line))]
    if wave == 2:
        subprocess.run(["make", "-f", "verification/extended.mk", "build", "VERILATOR="+args.verilator,
                        f"JOBS={args.jobs}"], check=True)
        for key in ("stress", "wrap"):
            built(key, f"cpu18_{key}_tb", rtl + ["tb/cpu18_monitor.sv", f"tb/cpu18_{key}_tb.sv"])
        raw["wrap"] = run("wrap")
        raw["stress"] = []
        for agents in SCALES:
            for seed in SEEDS:
                raw["stress"].extend(run("stress", f"+AGENTS={agents}", f"+SEED={seed}"))
        raw["negative"] = mutations(args.verilator, args.jobs)
    return raw


def fields(line, header, names):
    require(re.fullmatch(header+"".join(" "+key+r"=\d+" for key in names.split()), line), line)
    return {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", line)}


def traffic(m, n, seed, hashed):
    require((m['seed'], m['agents'], m['hash']) == (seed, n, hashed), "wrong traffic configuration")
    require(m["accepted"] == m["completed"] == m["grants"] + m["retry"] and
            0 < m["dirty"] <= m["acks"] == m["probes"] and m["direct"] < m["dirty"] and
            0 < m["max_age"] <= 512 and m["cycles"] > m["grants"] > 0, "traffic conservation")


def check_matrix(rows, wave, cells):
    configs = [(w, n, s, h) for w in range(1, wave+1) for n in SCALES for s in SEEDS for h in (0, 1)]
    require(len(rows) == len(configs), "missing directed campaign")
    for row, (w, n, seed, h) in zip(rows, configs):
        spans = [] if h else [[1, 0, 136*n], [3, 0, 128]]
        spans.append([10, 512*h, 512])
        if w == 2:
            spans.extend([v, 0, size] for v, size in EXTRA.items())
        require(row["events"] == spans, "missing, duplicate or out-of-order SV cell")
        m = fields(row["summary"], "C18_PASS", "seed agents hash wave cells accepted completed grants retry "
                   "probes acks dirty direct discarded blocked cycles peak queued full held max_age")
        traffic(m, n, seed, h)
        require(m["wave"] == w and m["cells"] == sum(x[2] for x in spans), "wrong cell count")
        if w == 1:
            require(m["peak"] == m["queued"] == 1 and m["retry"] == m["discarded"] ==
                    m["full"] == m["held"] == m["blocked"] == 0 and
                    m["accepted"] == 5120 + (0 if h else 896+612*n) and (m["direct"] > 0) == (h == 0),
                    "invalid serial sweep")
        else:
            require(m["peak"] == m["queued"] == n and m["discarded"] == 48 and
                    m["retry"] == (8 if n == 3 else 10) and m["full"] == 108 and m["held"] == 168 and
                    m["blocked"] > 0 and m["direct"] > 0, "pressure or response hole")
        for v, first, size in row["events"]:
            for i in range(first, first+size):
                cells[f"V{v:03d}.{i:04d}"] += 1


def check_system(rows, cells):
    require(len(rows) == len(SEEDS), "missing system run")
    for seed, line in zip(SEEDS, rows):
        m = fields(line, "C18_SYSTEM_PASS", "seed tiles harts retired stores reads cycles grants transfers invalidations")
        require((m["seed"], m["tiles"], m["harts"], m["stores"]) == (seed, 8, 16, 48)
                and m["reads"] >= 48 and m["retired"] == 384 + 2*(m["reads"]-48)
                and 96 <= m["grants"] <= 48 + m["reads"] and m["transfers"] >= 16
                and m["invalidations"] >= 8 and 0 < m["cycles"] < 15000, "incomplete SMT exchange")
        cells[f"V001.system.seed{seed}"] += 1


def check_uvm(raw, cells):
    log = raw["uvm"]
    require(len(log) == 67 and log[64] == "C18_UVM_PASS completions=160 writes=96 bins=64"
            and re.fullmatch(r"UVM_ERROR\s*:\s*0", log[65]) and re.fullmatch(r"UVM_FATAL\s*:\s*0", log[66]),
            "UVM summary")
    native = {}
    for sample in raw["native"]:
        match = NATIVE.fullmatch(sample)
        require(match, "malformed cross")
        t, r, d, b, count = map(int, match.groups())
        n = 8*t + 4*r + 2*d + b
        require(t < 8 and max(r, d, b) <= 1 and n not in native, "duplicate or invalid cross")
        native[n] = count
    require(len(native) == 64 and sum(native.values()) == 96, "incomplete native database")
    for i, line in enumerate(log[:64]):
        m = fields(line, "C18_UVM_BIN", "n count")
        require(m["n"] == i and m["count"] == native[i] == (3 if i % 4 == 0 else 1), "cross mismatch")
        cells[f"V001.uvm.{i:02d}"] += native[i]


def check_mutants(negative, cells):
    require(negative.keys() == MUTANTS.keys(), "mutation list")
    for name, failures in negative.items():
        require(set(failures) == {"3", "8"}, "mutant scale")
        for n, first in failures.items():
            require(re.fullmatch(r"\[\d+\] %Fatal: cpu18_\w+.sv:\d+: Assertion failed in cpu18_tb\..+: "
                                 + MUTANTS[name][-1] + r"( slot=\d+)?", first), name + " failure signature")
            prefix = {"lose_sharers": "V011", "ignore_generation": "V007", "omit_snoop": "V001"}.get(name, "V012")
            cells[f"{prefix}.{name}.agents{n}"] += 1


def check_extended(raw, cells):
    require(raw["wrap"] == ["C18_WRAP_PASS identities=262143 wraps=65535 saturation=32"], "identity exhaustion")
    cells["V007.saturation"] += 1
    rows = raw["stress"]
    configs = [(n, s) for n in SCALES for s in SEEDS]
    require(len(rows) == len(configs), "missing stress run")
    for line, (n, seed) in zip(rows, configs):
        m = fields(line, "C18_STRESS_PASS", "seed agents hash accepted completed grants retry dirty direct "
                   "probes acks hot cycles concurrent peak max_age")
        traffic(m, n, seed, seed % 2)
        require(m["accepted"] == n*2049 and m["peak"] == n and m["direct"] > 0 and
                0 < m["hot"] < 2048*n and 0 < m["retry"] < m["grants"] and
                0 < m["concurrent"] <= m["cycles"], "stress coverage")
        cells[f"V006.stress.agents{n}.seed{seed}"] += 1
    check_mutants(raw["negative"], cells)


def report(raw, wave, version):
    require(wave in (1, 2) and version.startswith("Verilator 5.054 "), "unsupported wave or toolchain")
    expected = {"directed", "system", "uvm", "native"}
    if wave == 2:
        expected.update(("stress", "wrap", "negative"))
    require(raw.keys() == expected, "incomplete run")
    cells = Counter()
    check_matrix(raw["directed"], wave, cells)
    check_system(raw["system"], cells)
    check_uvm(raw, cells)
    if wave == 2:
        check_extended(raw, cells)
    return dict(cpu=18, status="pass", wave=wave, stage_graduation="open", verification_closure="not_claimed",
                source_hashes=hashes(), tool=version, raw=raw, cells=dict(cells), defined=len(cells), unhit=[])


def validate(record, wave=2):
    expected = report(record["raw"], wave, record["tool"])
    require(record == expected, "evidence or source mismatch")


def mapping(record, requirements):
    checked = {f"V{x:03d}" for x in (1, 3, 10, 12, *EXTRA)}
    rows = {row["id"].split("-")[1]: row for row in requirements["requirements"]}
    require(set(rows) == checked | {"V008", "V009", "G001"}, "scenario enumeration")
    for label, row in rows.items():
        if label not in checked:
            # These are independently reconstructed by the Wave 3 validator.
            require(row["status"] == "checked" and not row["open"] and
                    any(e.get("path") == "cores/cpu18/verification/graduation.json"
                        for e in row["evidence"]), "missing Wave 3 evidence")
            continue
        keys = sorted(key for key in record["cells"] if key.startswith(label+"."))
        require(row["status"] == "checked" and row["interaction_evidence"] ==
                [dict(interaction=x, required_cells=keys, hit_cells=keys, path="cores/cpu18/"+str(ARCHIVE))
                 for x in row["required_interactions"]], "incomplete mapping for " + label)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("check", "mutate", "wave1", "wave2"))
    parser.add_argument("--verilator", default="verilator")
    parser.add_argument("--jobs", type=int, default=3)
    args = parser.parse_args()
    if args.action == "mutate":
        check_mutants(mutations(args.verilator, args.jobs), Counter())
        return
    if args.action == "check":
        record = json.loads(ARCHIVE.read_text())
        validate(record)
        mapping(record, json.loads(Path("verification/requirements.json").read_text()))
    else:
        wave = int(args.action[-1])
        destination = Path("obj_dir/results.json" if wave == 2 else "obj_dir/wave1.json")
        destination.unlink(missing_ok=True)
        before = hashes()
        tool = subprocess.check_output([args.verilator, "--version"], text=True).strip()
        record = report(collect(wave, args), wave, tool)
        require(record["source_hashes"] == before, "source changed during execution")
        validate(record, wave)
        destination.write_text(json.dumps(record, indent=2, sort_keys=True)+"\n")
    print(f"CPU18 Wave {record['wave']} PASS, {record['defined']} measured cells, graduation open")


if __name__ == "__main__":
    main()

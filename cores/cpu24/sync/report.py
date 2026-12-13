"""Reconstruct the cumulative gate from compact Verilator transcripts."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re

HERE = Path(__file__).resolve().parent
CORE = HERE.parent
CPU = 24
PREFIX = f"cores/cpu{CPU}/"
MODES = {24: ("host", "compact", "paired"), 25: ("host", "retry"),
         26: ("host", "paired", "retry")}[CPU]
CASES = ("hardware", "uvm", "handoff", "profiles", *MODES)
OBS = HERE/"observations.json"
RESULT = HERE/"results.json"
REQ = HERE/"requirements.json"
MARKERS = re.compile(r"^(?:PASS CPU\d+ cumulative |UVM_(?:ERROR|FATAL)\s*:|UVM\d+_PASS |"
                     r"G17_INHERITED_PASS |W20_TRANSLATE |CPU26_UVM_PASS |HANDOFF_PASS |RETRAIN_PASS |POISON_PASS |"
                     r"K22_ENTRY |HOST_KERNEL |MATRIX_PASS |PAIRED_PASS |DRIVER_PASS |"
                     r"LINK_PASS |RAS_PASS |CPU23_BOOT |SYSTEM_PASS )")


def require(test, message):
    if not test:
        raise ValueError(f"CPU{CPU} cumulative gate: {message}")


def digest(p):
    return sha256(p.read_bytes()).hexdigest()


def dump(obj):
    return json.dumps(obj, indent=2, sort_keys=True) + "\n"


def read_logs(directory):
    out = {}
    for case in CASES:
        text = (directory / (case+".log")).read_text()
        require(not re.search(r"^%Error|%Fatal:|^Aborting|^make.*\*\*\*", text, re.M), case)
        out[case] = [line for line in text.splitlines() if MARKERS.match(line)]
    return out


def score(observations):
    require(set(observations) == set(CASES), "case inventory")
    cells, metrics = {}, {}
    for case in CASES:
        lines = list(observations[case])
        def take(pattern):
            hits = [m for line in lines if (m := re.fullmatch(pattern, line))]
            require(len(hits) == 1, f"{case} missing or duplicate {pattern}")
            lines.remove(hits[0][0])
            return hits[0]
        def fields(marker):
            m = take(marker+r"(?: [a-zA-Z_]+=[0-9]+)+")
            return {k: int(v) for k,v in re.findall(r"([a-zA-Z_]+)=(\d+)", m[0])}
        def hit(key, count=1):
            require(count > 0, case+"."+key)
            cells[case+"."+key] = count
        if case == "hardware":
            m = take(rf"PASS CPU{CPU} cumulative 64-tile hardware view, (\d+) bounded loops, top cpu{CPU}_sync")
            hit("bounded_loops", int(m[1]))
        elif case == "uvm":
            take(r"UVM_ERROR\s*:\s*0")
            take(r"UVM_FATAL\s*:\s*0")
            info = fields(f"UVM{CPU}_PASS" if CPU != 26 else "CPU26_UVM_PASS")
            require(info["cross"] == 64, "UVM cross")
            hit("cross", info["cross"])
            hit("items", info["commands" if CPU == 24 else "transactions"])
        elif case == "profiles":
            for seed in (1, 42):
                for compact in (0, 1):
                    take(f"G17_INHERITED_PASS seed={seed} pairs=21 compact={compact}")
                    hit(f"seed{seed}.compact{compact}", 21)
            for seed in (22, 71, 2026):
                take(rf"W20_TRANSLATE seed={seed} queries=540 completions=506 kills=34 .+")
                hit(f"translation{seed}", 506)
        elif case == "handoff":
            m = take(r"HANDOFF_PASS mailbox=1 generation=1 pte=(\d+) stores=1")
            require(int(m[1]) >= 6, "retranslation")
            hit("migration")
            hit("shootdown_pte", int(m[1]))
            if CPU >= 25:
                m = take(r"RETRAIN_PASS crc=1 resent=(\d+) resets=1")
                hit("replayed", int(m[1]))
            if CPU == 26:
                take("POISON_PASS scratch=1 directory=1 restart=1 stores=2")
                hit("scratch_poison")
                hit("directory_poison_restart")
        else:
            host = case == "host"
            leader = 7 if case in ("host", "compact") else 0
            retry = case == "retry"
            runs = fields("SYSTEM_PASS")
            require(runs["tiles"] == 4 and runs["leader"] == leader and runs["placements"] == 24,
                    "topology or placement")
            require(runs["local"] + runs["remote"] == runs["grants"], "unaccounted traffic")
            for key in ("local", "remote", "walks", "refresh", "columns", "forwards", "records"):
                require(runs[key] > 0, key)
            for h in range(8):
                pc = "ffffffff800df8b0" if h == leader else "ffffffff80006498"
                cycle = int(take(rf"K22_ENTRY h={h} cycle=(\d+) pc={pc}")[1])
                require(0 < cycle < runs["cycles"], "entry cycle")
                if h == leader:
                    runs["entry"] = cycle
                hit(f"hart{h}")
            boot = fields("CPU23_BOOT")
            require(boot["guest"] == int(not host) and boot["sbi"] == boot["guest_faults"] ==
                    (0 if host else 8) and (boot["g_root_reads"] > 0) == (not host), "HS/VS boundary")
            if not host:
                take("MATRIX_PASS revocations=1 stale_msi=1 delivered=1 epoch=2 reads=3 writes=1 macs=1")
                for event in ("revoke", "reject_stale_msi", "claim", "masked_result"):
                    hit(event)
                driver = fields("DRIVER_PASS")
                require(driver["commands"] == 2 and driver["pte"] == 6 and driver["sbi_cycles"] > 0,
                        "invalidation and completion")
                hit("iofence")
                runs.update(driver)
                if case != "compact":
                    hs = int(take(r"HOST_KERNEL cycle=(\d+) pc=ffffffff800df8b0")[1])
                    pair = fields("PAIRED_PASS")
                    require(pair["HS"] == hs < pair["launch"] < pair["VS"] == runs["entry"] and
                            pair["returns"] == 3 and pair["denied"] == 8, "host launch sequence")
                    hit("launch")
            if CPU >= 25:
                link = fields("LINK_PASS")
                require((link["crc"] > 0) == retry and link["resent"] >= link["crc"], "retry profile")
                hit("delivered", link["delivered"])
                if retry:
                    hit("crc", link["crc"])
                runs.update(link)
            if CPU == 26:
                take(f"RAS_PASS directory={int(retry)} scratch={int(retry)}")
                hit("corrected" if retry else "clean")
            metrics[case] = runs
        require(not lines, f"extra observations {lines}")
    return cells, metrics


def paths():
    rtl = (HERE/"rtl.f").read_text().splitlines()
    inputs = {CORE/name for name in rtl}
    require(len({p.name for p in inputs}) == len(rtl), "duplicate RTL")
    require(set((HERE/"rtl").rglob("*.sv")) <= inputs, "unlisted RTL")
    inputs.update(HERE/name for name in ("Makefile", "handoff.mk", "profiles.mk", "replay.py", "report.py", "rtl.f", "lineage.json"))
    inputs.update(CORE/"verification"/name for name in
                  ("results.json", "requirements.json", "hierarchy.mk"))
    for folder in ("tb", "kernel"):
        inputs.update(p for p in (HERE/folder).iterdir() if p.is_file())
    inputs.add(CORE/"tb/cpu21_smp_vm_tb.sv")
    inputs.add(OBS)
    for p in sorted(inputs):
        require(p.resolve() == p and p.is_relative_to(CORE), f"nonlocal path {p}")
        yield p


def check_parent(previous):
    """Optional repository-level check. Detached builds need no other CPU."""
    record = json.loads((HERE/"lineage.json").read_text())
    require(record["from"] == CPU-1, "incorrect prerequisite")
    if previous:
        parent = CORE.parent / f"cpu{CPU-1}"
        files = parent / ("rtl.f" if CPU == 24 else "sync/rtl.f")
        parent_hashes = {Path(f).name: digest(parent/f) for f in files.read_text().splitlines()}
        require(record["parent_rtl"] == parent_hashes, "predecessor RTL changed, review the handoff")
    actual = {Path(f).name: digest(CORE/f) for f in (HERE/"rtl.f").read_text().splitlines()}
    diff = {k for k,v in record["parent_rtl"].items() if actual.get(k) != v}
    require(diff == set(record["adapted_or_replaced"]), "unexpected RTL change")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--record", type=Path, help="directory with one successful log per case")
    parser.add_argument("--parent", action="store_true", help="also compare the predecessor's local files")
    args = parser.parse_args()
    check_parent(args.parent)
    obs = read_logs(args.record) if args.record else json.loads(OBS.read_text())
    cells, metrics = score(obs)
    # Prove the checker rejects each omitted observation before accepting the record.
    omitted = 0
    for case, lines in obs.items():
        for i in range(len(lines)):
            try:
                score({**obs, case: lines[:i]+lines[i+1:]})
            except ValueError:
                omitted += 1
            else:
                raise ValueError(f"unnoticed omission {case} {lines[i]}")
    if args.record:
        OBS.write_text(dump(obs))
    data = dict(cpu=CPU, status="pass", scope="cumulative_early_kernel",
                verification_closure="not_claimed", metrics=metrics, cells=cells, defined=len(cells),
                unhit=[], omission_controls=omitted,
                source_hashes={PREFIX+str(p.relative_to(CORE)): digest(p) for p in paths()})
    ledger = json.loads((CORE/"verification/requirements.json").read_text())
    gate = ledger["requirements"][-1]
    require(gate["id"] == f"CPU{CPU}-G001", "gate position")
    gate.update(status="checked", open=[])
    gate["evidence"].append(dict(kind="coverage", path=PREFIX+"sync/results.json",
                                 detail="Cumulative kernel, translation, DMA and handoff observations in sync/README.md"))
    for path, expected in ((RESULT, data), (REQ, ledger)):
        if args.record:
            path.write_text(dump(expected))
        require(path.read_text() == dump(expected), f"stale {path.name}")
    print(f"CPU{CPU}_SYNC_PASS cells={len(cells)} omission_controls={omitted} kernel_runs={len(metrics)}")


if __name__ == "__main__":
    main()

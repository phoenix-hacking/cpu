#!/usr/bin/env python3
"""Reproduce and validate CPU2's scoped, placed-design physical timing evidence.

This is orchestration of production RTL synthesis and OpenROAD/OpenSTA. It is
not a CPU model, a replacement for formal proof, or manufacturing signoff.
"""
from __future__ import annotations

import argparse
import collections
import copy
import csv
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
SELF = Path(__file__).resolve()
BASE = ROOT / "cores/cpu02/verification/backlog5/physical"
REPORT = BASE / "results.json"
SCENARIOS = ["nominal", "tight-clock", "missing-io", "four-times-wire-rc", "repaired"]
PORTS = {
    "clk_i": ("input", 1), "rst_ni": ("input", 1),
    "imem_req_valid_o": ("output", 1), "imem_req_ready_i": ("input", 1),
    "imem_req_addr_o": ("output", 32), "imem_rsp_valid_i": ("input", 1),
    "imem_rsp_ready_o": ("output", 1), "imem_rsp_rdata_i": ("input", 32),
    "imem_rsp_error_i": ("input", 1), "dmem_req_valid_o": ("output", 1),
    "dmem_req_ready_i": ("input", 1), "dmem_req_addr_o": ("output", 32),
    "dmem_req_write_o": ("output", 1), "dmem_req_wdata_o": ("output", 32),
    "dmem_req_wstrb_o": ("output", 4), "dmem_rsp_valid_i": ("input", 1),
    "dmem_rsp_ready_o": ("output", 1), "dmem_rsp_rdata_i": ("input", 32),
    "dmem_rsp_error_i": ("input", 1), "halted_o": ("output", 1),
    "trap_pc_o": ("output", 32), "trap_cause_o": ("output", 32),
    "trap_value_o": ("output", 32), "cycle_o": ("output", 64),
    "instret_o": ("output", 64), "retire_o": ("output", 368),
    "debug_o": ("output", 1144),
}
SCOPE = (
    "Full production cpu02_core, RESET_PC=0, all architectural and trace/debug ports, "
    "standard-cell mapped registers, Nangate45 typical 1.10 V/25 C, detailed legal "
    "placement and placement-estimated signal-wire RC. Normal post-reset mode; "
    "20 ns ideal clock, 0.10 ns setup/0.02 ns hold uncertainty, 0.05 ns transition; "
    "70 data inputs with 0.20/0.50 ns min/max delays; all 1842 output bits with "
    "0.00/0.50 ns min/max delays and 5 fF loads. Reset is the only false-path input. "
    "58 synthesis-proven constant-zero output bits have no timing path. No formal "
    "cutpoints, disabled data paths, or substituted core. This non-manufacturable "
    "research technology, single corner, ideal clock and estimated parasitics do "
    "not establish routed/CTS/multicorner/OCV/reset-release or fabrication signoff."
)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def rel(path):
    return str(Path(path).relative_to(ROOT))


def config():
    return json.loads((BASE / "technology.json").read_text())


def rtl_files():
    return [ROOT / "cores/cpu02" / line.strip()
            for line in (ROOT / "cores/cpu02/rtl.f").read_text().splitlines()
            if line.strip() and not line.lstrip().startswith("#")]


def sources():
    paths = [SELF, ROOT / "cores/cpu02/rtl.f", *rtl_files(),
             *(BASE / p for p in ["technology.json", "constraints.sdc", "place.tcl", "sta.tcl"])]
    return {rel(p): sha(p) for p in sorted(paths)}


def bootstrap(cache):
    """Download pinned, public tool/PDK files into an isolated external cache."""
    cache.mkdir(parents=True, exist_ok=True)
    for item in config()["downloads"]:
        path = cache / item["path"]
        if not path.exists() or sha(path) != item["sha256"]:
            path.parent.mkdir(parents=True, exist_ok=True)
            with urllib.request.urlopen(item["url"], timeout=120) as response:
                path.write_bytes(response.read())
        if sha(path) != item["sha256"] or path.stat().st_size != item["bytes"]:
            raise ValueError("Pinned public download mismatch: " + item["path"])
        if "extract" in item:
            subprocess.run(["dpkg-deb", "-x", str(path), str(cache / item["extract"])], check=True)
    exe = cache / "openroad/usr/bin/openroad"
    if sha(exe) != config()["openroad"]["binary_sha256"]:
        raise ValueError("Unexpected OpenROAD binary")
    return exe


def tool_env(cache):
    return {"LD_LIBRARY_PATH": ":".join(str(cache / p) for p in [
        "openroad/opt/or-tools/lib", "deps/usr/lib/x86_64-linux-gnu", "deps/usr/lib"])}


def synth_worker(cache, work):
    from pyosys import libyosys as ys
    print("CPU2_SYNTH_TOOL " + ys.yosys_maybe_version(), flush=True)
    if "Yosys 0.71+40" not in ys.yosys_maybe_version():
        raise ValueError("Use pinned pyosys==0.71.post40")
    tool_files = {name: sha(Path(ys.__file__).parent / name) for name in ['libyosys.so', 'yosys-abc']}
    if tool_files != config()['yosys']['native_file_sha256']:
        raise ValueError('Unexpected native Yosys/ABC build')
    print('CPU2_SYNTH_TOOL_FILES ' + json.dumps(tool_files, sort_keys=True), flush=True)
    lib = cache / "nangate45/NangateOpenCellLibrary_typical.lib"
    design = ys.Design()
    command = "read_slang -D SYNTHESIS --top cpu02_core " + " ".join(rel(p) for p in rtl_files())
    print("CPU2_SYNTH_COMMAND " + command, flush=True)
    ys.run_pass(command, design)
    before = {str(w.name).lstrip("\\"): ("input" if w.port_input else "output", w.width)
              for w in design.top_module().wires_.values() if w.port_id}
    if before != PORTS:
        raise ValueError("Production top interface changed or was reduced")
    for command in ["synth -top cpu02_core -flatten -noabc", "dfflibmap -liberty " + str(lib),
                    "abc -liberty " + str(lib), "clean -purge", "read_liberty -lib " + str(lib),
                    "check -assert", "stat -liberty " + str(lib),
                    "write_verilog -noattr -noexpr " + str(work / "cpu02-mapped.v"),
                    "write_json " + str(work / "cpu02-mapped.json")]:
        print("CPU2_SYNTH_COMMAND " + command, flush=True)
        ys.run_pass(command, design)
    mapped = json.loads((work / "cpu02-mapped.json").read_text())["modules"]["cpu02_core"]
    after = {n: (p["direction"], len(p["bits"])) for n, p in mapped["ports"].items()}
    if after != PORTS:
        raise ValueError("Synthesis removed an interface")
    cells = dict(sorted(collections.Counter(c["type"] for c in mapped["cells"].values()).items()))
    if any(c.startswith("$") for c in cells) or cells.get("DFFR_X1", 0) < 3000:
        raise ValueError("Unmapped or missing production state")
    constants = []
    for n, p in mapped["ports"].items():
        if p["direction"] == "output":
            for bit, connection in enumerate(p["bits"]):
                if not isinstance(connection, int):
                    if connection != "0":
                        raise ValueError("Unknown or unexpected constant output")
                    constants.append(n if len(p["bits"]) == 1 else f"{n}[{bit}]")
    summary = dict(ports={n: dict(direction=d, width=w) for n, (d, w) in sorted(PORTS.items())},
                   cell_counts=cells, cell_count=sum(cells.values()),
                   register_count=cells.get("DFFR_X1", 0), constant_zero_outputs=sorted(constants))
    (work / "mapped-summary.json").write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n")
    print("CPU2_MAPPED_SUMMARY " + json.dumps(summary, sort_keys=True), flush=True)
    print("CPU2_SYNTH_COMPLETE", flush=True)


def execute(name, command, environment, bound, marker):
    log = BASE / (name + ".log")
    header = ("COMMAND " + json.dumps(command) + "\nSOURCE_HASHES " + json.dumps(bound, sort_keys=True)
              + "\nENV " + json.dumps(environment, sort_keys=True) + "\n")
    with log.open("w") as stream:
        stream.write(header)
        stream.flush()
        result = subprocess.run(command, cwd=ROOT, env=dict(os.environ, **environment),
                                stdout=stream, stderr=subprocess.STDOUT, timeout=1800)
    text = log.read_text()
    if result.returncode or marker not in text or re.search(r"^ERROR:|^Error:|^\[ERROR|^Traceback", text, re.M):
        raise ValueError("Unsuccessful physical process; inspect " + rel(log))
    return dict(name=name, command=command, environment=environment, cwd=str(ROOT),
                exit_code=result.returncode, log=rel(log), log_sha256=sha(log), source_hashes=bound)


def archive(source, filename):
    path = BASE / filename
    raw = Path(source).read_bytes()
    path.write_bytes(gzip.compress(raw, mtime=0) if filename.endswith(".gz") else raw)
    return dict(sha256=sha(path), bytes=path.stat().st_size,
                uncompressed_sha256=hashlib.sha256(raw).hexdigest(), uncompressed_bytes=len(raw))


def text_artifact(name):
    path = BASE / name
    return (gzip.decompress(path.read_bytes()) if name.endswith(".gz") else path.read_bytes()).decode()


def setup_warnings(text):
    section = text.split("CPU2_CHECK_SETUP_BEGIN\n", 1)[1].split("CPU2_CHECK_SETUP_END", 1)[0]
    result = []
    for line in section.splitlines():
        if line.startswith("Warning: "):
            result.append(dict(message=line[9:], objects=[]))
        elif line.strip():
            if not result or not line.startswith("  "):
                raise ValueError("Unexpected check_setup diagnostic: " + line)
            result[-1]["objects"].append(line.strip())
    for item in result:
        item["objects"].sort()
    return result


def scenario_metrics(name, summary):
    text = (BASE / (name + ".log")).read_text()
    if text.count("CPU2_STA_COMPLETE " + name + "\n") != 1:
        raise ValueError("Incomplete or wrong STA scenario")
    slack = [float(x) for x in re.findall(r"^worst slack ([-\d.]+)$", text, re.M)]
    if len(slack) != 2:
        raise ValueError("Missing setup/hold slack")
    rows = list(csv.DictReader(io.StringIO(text_artifact(name + "-paths.tsv.gz")), delimiter="\t"))
    coverage = {}
    for delay in ["max", "min"]:
        paths = [r for r in rows if r["delay"] == delay]
        endpoints = {r["endpoint"] for r in paths}
        if len(endpoints) != len(paths):
            raise ValueError("Duplicate endpoint in timing coverage")
        reported = re.findall(r"^CPU2_PATH_COUNT " + delay + r" (\d+)$", text, re.M)
        if reported != [str(len(paths))] or not paths:
            raise ValueError("Missing per-endpoint timing coverage")
        worst = min(float(r["slack_ns"]) for r in paths)
        if abs(worst - slack[0 if delay == "max" else 1]) > 0.00002:
            raise ValueError("Summary slack disagrees with individual endpoints")
        coverage[delay] = dict(endpoints=len(endpoints),
                               register_endpoints=sum(p.endswith("/D") for p in endpoints),
                               output_endpoints=sum("/" not in p for p in endpoints),
                               violations=sum(float(r["slack_ns"]) < -1e-6 for r in paths))
    rules = text.split("CPU2_DESIGN_RULE_CHECKS_BEGIN\n", 1)[1].split("CPU2_DESIGN_RULE_CHECKS_END", 1)[0]
    parasitics = text.split('CPU2_PARASITIC_ANNOTATION_BEGIN\n', 1)[1].split('CPU2_PARASITIC_ANNOTATION_END', 1)[0]
    annotation = re.fullmatch(r'Found (\d+) unannotated drivers\.\n(.*?)Found (\d+) partially unannotated drivers\.\n', parasitics.strip() + '\n', re.S)
    if annotation is None or int(annotation[3]) != 0:
        raise ValueError('Missing or partially unannotated wire parasitics')
    unannotated = sorted(line.strip() for line in annotation[2].splitlines() if line.strip())
    if len(unannotated) != int(annotation[1]) or unannotated.count('clk_i') != 1:
        raise ValueError('Unexpected ideal-clock parasitic inventory')
    def_nets = text_artifact('placed.def.gz').split('\nNETS ', 1)[1].split('\nEND NETS', 1)[0]
    connections = {}
    for net in def_nets.split(';'):
        pins = re.findall(r'\(\s+(\S+)\s+(\S+)\s+\)', net)
        for pin in pins:
            connections[pin] = len(pins)
    for driver in unannotated:
        if driver == 'clk_i':
            continue
        pair = tuple(driver.rsplit('/', 1))
        if len(pair) != 2 or connections.get(pair, 0) > 1:
            raise ValueError('A loaded signal driver has no estimated parasitics: ' + driver)
    values = {label: int(re.findall("^CPU2_" + label + r" (\d+)$", text, re.M)[0])
              for label in ["DATA_INPUT_BITS", "OUTPUT_BITS", "REGISTER_DATA_PINS", "CLOCKED_REGISTER_DATA_PINS", "ASYNC_RESET_PINS"]}
    return dict(period_ns=float(re.findall(r"^CPU2_CLOCK_PERIOD_NS ([\d.]+)$", text, re.M)[0]),
                setup_slack_ns=slack[0], hold_slack_ns=slack[1],
                tns_ns=float(re.findall(r"^tns ([-\d.]+)$", text, re.M)[0]),
                design_rule_violations=rules.count("(VIOLATED)"),
                parasitics=dict(unannotated_ideal_clock_drivers=1,
                                unloaded_output_drivers=len(unannotated) - 1,
                                partially_unannotated_drivers=0,
                                unannotated_inventory_sha256=hashlib.sha256('\n'.join(unannotated).encode()).hexdigest()),
                setup_warnings=setup_warnings(text), port_and_register_counts=values,
                coverage=coverage)


def assess(summary):
    metrics = {name: scenario_metrics(name, summary) for name in SCENARIOS}
    nominal = metrics["nominal"]
    expected_warning = [dict(message="There are 58 unconstrained endpoints.",
                             objects=summary["constant_zero_outputs"])]
    if len(summary["constant_zero_outputs"]) != 58:
        raise ValueError("Constant-output exclusion inventory changed")
    expected_counts = dict(DATA_INPUT_BITS=70, OUTPUT_BITS=1842,
                           REGISTER_DATA_PINS=summary["register_count"],
                           CLOCKED_REGISTER_DATA_PINS=summary["register_count"],
                           ASYNC_RESET_PINS=summary["register_count"])
    for name in ["nominal", "tight-clock", "four-times-wire-rc", "repaired"]:
        m = metrics[name]
        if m["setup_warnings"] != expected_warning or m["port_and_register_counts"] != expected_counts:
            raise ValueError("Unreviewed unconstrained ports or missing register clocks in " + name)
        for coverage in m["coverage"].values():
            if coverage["register_endpoints"] != summary["register_count"] or coverage["output_endpoints"] != 1784:
                raise ValueError("Incomplete register/output endpoint coverage in " + name)
    for name in ["nominal", "repaired"]:
        m = metrics[name]
        if m["period_ns"] != 20 or min(m["setup_slack_ns"], m["hold_slack_ns"]) < 0 or m["tns_ns"] != 0:
            raise ValueError("Declared physical timing target failed")
        if m["design_rule_violations"] or any(c["violations"] for c in m["coverage"].values()):
            raise ValueError("Timing/characterization-bound violation in qualified design")
    tight = metrics["tight-clock"]
    if tight["period_ns"] != .2 or tight["setup_slack_ns"] >= 0 or not tight["coverage"]["max"]["violations"]:
        raise ValueError("Tight-clock physical negative was not detected")
    if abs(nominal["setup_slack_ns"] - tight["setup_slack_ns"] - 19.8) > .0001:
        raise ValueError("Clock sensitivity does not follow the changed clock constraint")
    if metrics["missing-io"]["setup_warnings"] == expected_warning or not any(
            "set_input_delay" in w["message"] or "set_output_delay" in w["message"]
            for w in metrics["missing-io"]["setup_warnings"]):
        raise ValueError("Missing I/O timing constraints were not detected")
    if nominal["setup_slack_ns"] - metrics["four-times-wire-rc"]["setup_slack_ns"] < .01:
        raise ValueError("Physical wire-RC sensitivity was not observed")
    if metrics["repaired"] != nominal:
        raise ValueError("Restored constraints did not reproduce original timing")
    return metrics


def expected_cells():
    return {name: 1 for name in [
        "physical/full-production-top-synthesis", "physical/legal-detailed-placement",
        "physical/characterized-slew-capacitance", "physical/setup-all-endpoints",
        "physical/hold-all-endpoints", "physical/explicit-clock-and-io-budget",
        "physical/reviewed-constant-output-exclusions", "physical/tight-clock-negative",
        "physical/missing-io-negative", "physical/wire-rc-sensitivity", "physical/repaired-replay"]}


def validate_commands(runs):
    first = runs[0]
    command = first['command']
    if (len(command) != 7 or Path(command[0]).name not in ('python', 'python3') or
            command[1:4] != [rel(SELF), 'synth-worker', '--cache'] or command[5] != '--work'):
        raise ValueError('Wrong native synthesis command')
    cache, work = Path(command[4]), Path(command[6])
    if not cache.is_absolute() or not work.is_absolute():
        raise ValueError('Physical build/cache provenance must be absolute')
    if set(first['environment']) != {'PYTHONPATH'} or not Path(first['environment']['PYTHONPATH']).is_absolute():
        raise ValueError('Missing exact Yosys import provenance')
    for item in runs[1:]:
        if item['cwd'] != first['cwd']:
            raise ValueError('Physical pipeline changed working tree')
        source = Path(item['cwd']) / rel(BASE)
        environment = dict(tool_env(cache), CPU2_PDK=str(cache / 'nangate45'),
                           CPU2_BUILD=str(work), CPU2_PHYSICAL_SOURCE=str(source))
        script = 'place.tcl' if item['name'] == 'placement' else 'sta.tcl'
        if item['name'] != 'placement':
            environment['CPU2_SCENARIO'] = item['name']
        expected = [str(cache / 'openroad/usr/bin/openroad'), '-no_init', '-exit', '-threads', '2', rel(BASE / script)]
        if item['command'] != expected or item['environment'] != environment:
            raise ValueError('Changed physical flow command or timing scenario')


def check(record=None, quiet=False):
    r = json.loads(REPORT.read_text()) if record is None else record
    if r["schema_version"] != 1 or r["status"] != "pass" or r["scope"] != SCOPE:
        raise ValueError("Changed physical scope/status")
    if r["source_hashes"] != sources() or r["technology"] != config():
        raise ValueError("Stale physical source/tool/technology binding")
    if r["cells"] != expected_cells() or r["defined"] != len(expected_cells()) or r["unhit"]:
        raise ValueError("Incomplete physical obligations")
    expected_artifacts = {"cpu02-mapped.v.gz", "placed.v.gz", "placed.def.gz", "mapped-summary.json"}
    expected_artifacts.update(n + "-paths.tsv.gz" for n in SCENARIOS)
    if set(r["artifacts"]) != expected_artifacts:
        raise ValueError("Missing reproducible physical artifact")
    for name, expected in r["artifacts"].items():
        path = BASE / name
        raw = gzip.decompress(path.read_bytes()) if name.endswith(".gz") else path.read_bytes()
        actual = dict(sha256=sha(path), bytes=path.stat().st_size,
                      uncompressed_sha256=hashlib.sha256(raw).hexdigest(), uncompressed_bytes=len(raw))
        if expected != actual:
            raise ValueError("Changed physical artifact: " + name)
    names = ["synthesis", "placement", *SCENARIOS]
    if [x["name"] for x in r["runs"]] != names:
        raise ValueError("Missing or reordered physical process")
    validate_commands(r['runs'])
    for item in r["runs"]:
        if item["exit_code"] != 0 or item["source_hashes"] != sources():
            raise ValueError("Failed or stale physical process")
        path = ROOT / item["log"]
        header = ("COMMAND " + json.dumps(item["command"]) + "\nSOURCE_HASHES "
                  + json.dumps(item["source_hashes"], sort_keys=True) + "\nENV "
                  + json.dumps(item["environment"], sort_keys=True) + "\n")
        text = path.read_text()
        if path != BASE / (item["name"] + ".log") or sha(path) != item["log_sha256"] or not text.startswith(header):
            raise ValueError("Wrong raw command/log provenance")
        if not Path(item["cwd"]).is_absolute() or re.search(r"^ERROR:|^Error:|^\[ERROR|^Traceback", text, re.M):
            raise ValueError("Unsuccessful recorded physical process")
        if item["name"] != "synthesis" and "OpenROAD v2.0-17598-ga008522d8" not in text:
            raise ValueError("Unexpected physical tool build")
    synth = (BASE / "synthesis.log").read_text()
    summary = json.loads((BASE / "mapped-summary.json").read_text())
    if synth.count("CPU2_SYNTH_COMPLETE\n") != 1 or "Yosys 0.71+40" not in synth:
        raise ValueError("Missing actual native synthesis completion")
    if 'CPU2_SYNTH_TOOL_FILES ' + json.dumps(config()['yosys']['native_file_sha256'], sort_keys=True) + '\n' not in synth:
        raise ValueError('Missing exact native Yosys/ABC provenance')
    if "CPU2_MAPPED_SUMMARY " + json.dumps(summary, sort_keys=True) + "\n" not in synth:
        raise ValueError("Synthesis summary not emitted by executed worker")
    if summary["ports"] != {n: dict(direction=d, width=w) for n, (d, w) in sorted(PORTS.items())}:
        raise ValueError("Production interface was reduced")
    placement = (BASE / "placement.log").read_text()
    if placement.count("CPU2_PLACEMENT_COMPLETE\n") != 1 or "Placement Analysis" not in placement:
        raise ValueError("No executed physical legalization")
    if r["metrics"] != assess(summary):
        raise ValueError("Physical measurements do not match the raw evidence")
    if not quiet:
        m = r["metrics"]["nominal"]
        print(f"PASS CPU02 full-core placed timing: setup={m['setup_slack_ns']:.6f} ns; "
              f"hold={m['hold_slack_ns']:.6f} ns; all endpoints, two negatives, wire-RC sensitivity and repair")
    return r


def run(cache, work, pythonpath):
    exe = bootstrap(cache)
    work.mkdir(parents=True, exist_ok=True)
    bound = sources()
    environment = tool_env(cache)
    common = dict(environment, CPU2_PDK=str(cache / "nangate45"), CPU2_BUILD=str(work), CPU2_PHYSICAL_SOURCE=str(BASE))
    runs = [execute("synthesis", [sys.executable, rel(SELF), "synth-worker", "--cache", str(cache), "--work", str(work)],
                    {"PYTHONPATH": str(pythonpath)}, bound, "CPU2_SYNTH_COMPLETE\n")]
    runs.append(execute("placement", [str(exe), "-no_init", "-exit", "-threads", "2", rel(BASE / "place.tcl")],
                        common, bound, "CPU2_PLACEMENT_COMPLETE\n"))
    for name in SCENARIOS:
        runs.append(execute(name, [str(exe), "-no_init", "-exit", "-threads", "2", rel(BASE / "sta.tcl")],
                            dict(common, CPU2_SCENARIO=name), bound, "CPU2_STA_COMPLETE " + name + "\n"))
    if sources() != bound:
        raise ValueError("Physical inputs changed during execution")
    artifacts = {name + ".gz": archive(work / name, name + ".gz")
                 for name in ["cpu02-mapped.v", "placed.v", "placed.def"]}
    artifacts["mapped-summary.json"] = archive(work / "mapped-summary.json", "mapped-summary.json")
    for name in SCENARIOS:
        artifacts[name + "-paths.tsv.gz"] = archive(work / (name + "-paths.tsv"), name + "-paths.tsv.gz")
    summary = json.loads((BASE / "mapped-summary.json").read_text())
    report = dict(schema_version=1, status="pass", scope=SCOPE, source_hashes=bound,
                  technology=config(), artifacts=artifacts, runs=runs, metrics=assess(summary),
                  cells=expected_cells(), defined=len(expected_cells()), unhit=[])
    REPORT.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    check()


def self_test():
    original = check(quiet=True)
    variants = []
    for key, value in [("status", "open"), ("scope", "signoff"), ("source_hashes", {}),
                       ("technology", {}), ("cells", {}), ("defined", 0),
                       ("unhit", ["missing"]), ("runs", original["runs"][:-1]), ("artifacts", {})]:
        bad = copy.deepcopy(original); bad[key] = value; variants.append(bad)
    for key, value in [("exit_code", 1), ("log_sha256", "wrong"), ("command", ["unrelated"]), ("source_hashes", {})]:
        bad = copy.deepcopy(original); bad["runs"][0][key] = value; variants.append(bad)
    for scenario, key, value in [("nominal", "setup_slack_ns", 1000), ("tight-clock", "setup_slack_ns", 1),
                                 ("missing-io", "setup_warnings", []), ("nominal", "coverage", {})]:
        bad = copy.deepcopy(original); bad["metrics"][scenario][key] = value; variants.append(bad)
    for bad in variants:
        try:
            check(bad, quiet=True)
        except (ValueError, KeyError, TypeError):
            pass
        else:
            raise ValueError("Damaged physical timing archive was accepted")
    print(f"PASS CPU02 physical archive controls={len(variants)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["bootstrap", "synth-worker", "run", "check", "self-test"])
    parser.add_argument("--cache", type=Path, default=Path("/tmp/cpu2-physical-tools"))
    parser.add_argument("--work", type=Path, default=Path("/tmp/cpu2-physical-final"))
    parser.add_argument("--yosys-pythonpath", type=Path, default=Path("/tmp/cpu2-pyosys"))
    args = parser.parse_args()
    cache, work, pythonpath = args.cache.resolve(), args.work.resolve(), args.yosys_pythonpath.resolve()
    if args.action == "bootstrap":
        print(bootstrap(cache))
    elif args.action == "synth-worker":
        synth_worker(cache, work)
    elif args.action == "run":
        run(cache, work, pythonpath)
    elif args.action == "check":
        check()
    else:
        self_test()


if __name__ == "__main__":
    main()

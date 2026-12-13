"""Three disposable home mutations. Reject tool failures and unrelated first diagnostics."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

STAGE = Path(__file__).resolve().parents[1]
SIM = "obj_dir/pressure/sim"
CASES = {
    "lost_probe": ("(grant[1] || (grant[0] &&", "((grant[1] && occupancy_o!=8) || (grant[0] &&",
                   "CPU17_FULL_PROBE"),
    "corrupt_snapshot": ("'{old_data,1'b0,op.kind", "'{old_data^64'd1,1'b0,op.kind",
                         "CPU17_FULL_REPLY"),
    "amo_xor_as_or": ("4:z=x^y;", "4:z=x|y;", "CPU17_ATOMIC_RESULT"),
}


def files():
    return ["Makefile", "rtl.f", "tb/cpu17_pressure_tb.sv", "verification/check_home.py",
            *Path("rtl.f").read_text().splitlines()]


def binding():
    return {"cores/cpu17/" + name: sha256(Path(name).read_bytes()).hexdigest() for name in files()}


def check(record):
    if (record.get("source_hashes") != binding() or record.get("seed") != 17 or
            not record.get("verilator", "").startswith("Verilator 5.054 ") or
            record.get("baseline") != "CPU17_PRESSURE_PASS seed=17 full=2 atomic=54" or
            set(record.get("diagnostics", {})) != set(CASES)):
        raise ValueError("invalid home mutation campaign")
    for name, (_, _, expected) in CASES.items():
        message = record["diagnostics"][name]
        task = "atomic_check" if name == "amo_xor_as_or" else "saturate"
        if not re.search(rf"%Fatal: cpu17_pressure_tb.sv:\d+: Assertion failed in cpu17_pressure_tb\.{task}(?:\.unnamedblk\d+)*: "
                         + expected + r"(?: |$)", message):
            raise ValueError(f"{name} unexpected diagnostic {message}")


def simulate(cwd):
    return subprocess.run([SIM, "+SEED=17"], cwd=cwd, text=True, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=45)


def run(options):
    path = shutil.which(options.verilator)
    if not path:
        raise ValueError("missing simulator")
    tool = str(Path(path).resolve())
    version = subprocess.check_output([tool, "--version"], text=True).strip()
    sources = binding()
    diagnostics = {}
    baseline = ""
    for name in ["baseline", *CASES]:
        with tempfile.TemporaryDirectory(prefix="cpu17-home-") as temp:
            root = Path(temp)
            for src in files():
                (root / src).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, root / src)
            if name in CASES:
                old, new, _ = CASES[name]
                rtl = root / "rtl/cpu17_home.sv"
                text = rtl.read_text()
                if text.count(old) != 1:
                    raise ValueError(f"ambiguous {name} injection")
                rtl.write_text(text.replace(old, new))
            build = subprocess.run(["make", SIM, f"VERILATOR={tool}", f"JOBS={options.jobs}"], cwd=temp,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=240)
            if build.returncode:
                raise RuntimeError(build.stdout[-1200:])
            test = simulate(temp)
            passed = [x for x in test.stdout.splitlines() if x.startswith("CPU17_PRESSURE_PASS")]
            if name == "baseline":
                if test.returncode or len(passed) != 1 or "%Fatal" in test.stdout:
                    raise ValueError(test.stdout[-600:])
                baseline = passed[0]
            else:
                if not test.returncode or passed:
                    raise ValueError(f"undetected {name}")
                diagnostics[name] = next((x for x in test.stdout.splitlines() if "%Fatal" in x), "")
                print(name, diagnostics[name], flush=True)
    return dict(seed=17, source_hashes=sources, verilator=version, baseline=baseline, diagnostics=diagnostics)


if __name__ == "__main__":
    os.chdir(STAGE)
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["run", "check"])
    parser.add_argument("--verilator", default="verilator")
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    if args.action == "run":
        data = run(args)
        check(data)
        Path("obj_dir").mkdir(exist_ok=True)
        Path("obj_dir/home-negatives.json").write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
    else:
        check(json.loads(Path("verification/home-negatives.json").read_text()))
    print("CPU17_HOME_MUTATIONS_PASS baseline=1 detected=3")

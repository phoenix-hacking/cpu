"""Collect CPU18 simulation records. HDL owns the stimulus and oracles."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from run import built, hashes, require, validate
from faults import negatives

OBJ = Path("obj_dir")
BASE = Path("verification")
ARCHIVE = BASE/"graduation.json"
PHASE = OBJ/"wave3.json"
GUEST = OBJ/"linux.json"
PROOF = BASE/"wave3/prove.py"
SEEDS = (18, 73)
LINUX = "a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8"
ARTIFACTS = ("arch/riscv/boot/Image", "cpu18.dtb", "cpu18.hex", ".config", "symbols.json",
             *(f"h{m}-{h}.hex" for m in range(2) for h in range(8)))


def read(path):
    return json.loads(path.read_text())


def save(path, obj):
    path.write_text(json.dumps(obj, sort_keys=True, indent=2)+"\n")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sources():
    files = [BASE/"wave3.mk"]
    for folder in [HERE, HERE.parent/"kernel"]:
        files.extend(p.relative_to(HERE.parents[1]) for p in folder.iterdir()
                     if p.suffix in {".py", ".sv", ".mk", ".c", ".dts", ".sh"})
    return {**hashes(), **{"cores/cpu18/"+str(p): digest(p) for p in files}}


def simulate(tier, *args):
    top = "cpu18_"+tier+"_tb"
    tb = f"verification/{'kernel' if tier=='kernel' else 'wave3'}/{top}.sv"
    built(tier, top, Path("rtl.f").read_text().splitlines()+[tb])
    command = [str(OBJ/tier/"sim"), *args]
    result = subprocess.run(command, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=900)
    require(result.returncode == 0 and all(x not in result.stdout for x in ("%Error", "%Warning", "%Fatal")),
            result.stdout[-1000:])
    rows = [line for line in result.stdout.splitlines() if line.startswith(("W18_", "K18_"))
            and not line.startswith("K18_PROGRESS")]
    print(rows[-1], flush=True)
    return rows


def run(args):
    PHASE.unlink(missing_ok=True)
    validate(read(OBJ/"results.json"))
    data = {"protocol": simulate("protocol"), "architecture": {}, "inherited": {}}
    for n in SEEDS:
        data["architecture"][str(n)] = simulate("arch", f"+SEED={n}")
        data["inherited"][str(n)] = simulate("inherited", f"+SEED={n}")
    data["proof"] = subprocess.check_output([sys.executable, str(PROOF)], text=True).strip()
    data["negative"] = negatives(args.verilator, args.jobs)
    return data


def kernel(path):
    GUEST.unlink(missing_ok=True)
    path = path.resolve()
    config = (path/".config").read_text().splitlines()
    for flag in ("CONFIG_NR_CPUS=16", "CONFIG_SMP=y", "CONFIG_RISCV_BOOT_SPINWAIT=y", "CONFIG_MMU=y",
                 "CONFIG_RISCV_ISA_V=y", "# CONFIG_BLK_DEV_INITRD is not set"):
        require(flag in config, flag)
    subprocess.run([sys.executable, "verification/kernel/image.py", str(path)], check=True)
    symbols = read(path/"symbols.json")
    data = {"linux": "6.12.60", "linux_sha256": LINUX, "symbols": symbols,
            "artifacts": {name:digest(path/name) for name in ARTIFACTS},
            "compilers": {n:(path/n).read_text().strip() for n in ("compiler", "linker", "dtc")}, "boots": []}
    args = [f"+DIR={path}"]
    for arg, key in (("START","start_kernel"), ("CALLIN","smp_callin"), ("PRIMARY","cpu18_primary"),
                     ("SECONDARY","cpu18_secondary"), ("ARRIVED","cpu18_arrived"), ("LOTTERY","hart_lottery")):
        value = symbols[key]
        if arg in ("ARRIVED","LOTTERY"):
            value = value - symbols["_start"] + 0x80200000
        args.append(f"+{arg}={value:x}")
    for m, leader in enumerate((0, 15)):
        data["boots"].append(simulate("kernel", *args, f"+LEADER={leader}", f"+MAP={m}"))
    require(all(digest(path/n)==d for n,d in data["artifacts"].items()), "guest input changed")
    return data


def main():
    import audit
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["run", "kernel", "check", "bind", "compare"])
    parser.add_argument("--guest", type=Path)
    parser.add_argument("--jobs", type=int, default=3)
    parser.add_argument("--verilator", default="verilator")
    args = parser.parse_args()
    if args.action in ("run", "kernel"):
        initial = sources()
        version = subprocess.check_output([args.verilator,"--version"], text=True).strip()
        require(version.startswith("Verilator 5.054 "), "toolchain mismatch")
        if args.action == "run":
            data = run(args)
            audit.phase(data)
            output = PHASE
        else:
            data = kernel(args.guest)
            audit.boots(data)
            output = GUEST
        require(sources()==initial, "inputs changed during run")
        save(output, dict(sources=initial, verilator=version, raw=data))
        print("CPU18 validated", output)
        return
    if args.action != "check":
        regular, guest = read(PHASE), read(GUEST)
        require(regular["sources"]==guest["sources"]==sources() and
                regular["verilator"]==guest["verilator"], "inconsistent runs")
        require(digest(OBJ/"results.json")==digest(BASE/"results.json"), "prior waves changed")
        record = audit.result(regular["raw"], guest["raw"], guest["verilator"])
        matches = audit.csv_text(record["raw"])
        if args.action == "bind":
            save(ARCHIVE, record)
            (BASE/"measurements.csv").write_text(matches)
        require(read(ARCHIVE)==record and (BASE/"measurements.csv").read_text()==matches, "fresh evidence differs")
    record = read(ARCHIVE)
    audit.check(record, read(BASE/"requirements.json"))
    print(f"CPU18 Wave 3 PASS, {record['defined']} additional cells, two 16-hart kernel boots, user=0")


if __name__ == "__main__":
    main()

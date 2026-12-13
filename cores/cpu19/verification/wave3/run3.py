"""Collect only successful runs from current local Verilator builds."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from run import ARCHIVE as PRIOR, ROOT, SEEDS, built, hashes, require

BASE = Path("verification")
OBJ = Path("obj_dir")
ARCHIVE = BASE/"graduation.json"
PHASE = OBJ/"wave3.json"
GUEST = OBJ/"linux.json"
LINUX = "a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8"
ARTIFACTS = ("arch/riscv/boot/Image", "cpu19.dtb", "cpu19.hex", ".config", "symbols.json",
             *(f"h{h}.hex" for h in range(16)))
LOADS = [(19, p, g, 0) for p in range(1, 5)
         for g in ((1536, 512, 1) if p == 2 else (256, 64, 1))] + [(73, 1, 1, 120)]


def read(path):
    return json.loads(path.read_text())


def save(path, obj):
    path.write_text(json.dumps(obj, sort_keys=True, indent=2)+"\n")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sources():
    files = [BASE/"wave3.mk"]
    for folder in [BASE/"wave3", BASE/"kernel"]:
        files.extend(p for p in folder.iterdir() if p.suffix in {".py", ".sv", ".mk", ".c", ".dts", ".sh"})
    return {**hashes(), **{ROOT+str(p):digest(p) for p in files}}


def check_build(tier):
    if tier=="system":
        built(tier)
        return
    top = "cpu19_"+tier+"_tb"
    tb = BASE/("kernel" if tier=="kernel" else "wave3")/(top+".sv")
    rtl = Path("system.f").read_text().splitlines()[:-1]
    if tier=="restart":
        rtl = Path("rtl.f").read_text().splitlines()+["rtl/cpu19_retrain.sv"]
    built(tier, top, rtl+[str(tb)])


def extract(output):
    require(not any(x in output for x in ("%Error", "%Warning", "%Fatal")), output[-900:])
    lines = [line for line in output.splitlines() if line.startswith(("W19_","K19_","S19_","P19_","R19_"))
             and not line.startswith("K19_PROGRESS")]
    require(lines, "no measurements")
    return lines


def simulate(tier, *args):
    check_build(tier)
    cmd = [str(OBJ/tier/"sim"), *args]
    proc = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=3600)
    require(proc.returncode==0,proc.stdout[-1200:])
    lines = extract(proc.stdout)
    print(lines[-1],flush=True)
    return lines


def run():
    data = {"restart":simulate("restart"), "loads":[], "pressure":{}, "inherited":{}}
    for n in SEEDS:
        for tier in ("pressure","inherited"):
            data[tier][str(n)] = simulate(tier,f"+SEED={n}")
    for seed, p, gap, turn in LOADS:
        data["loads"].append(simulate("system",f"+PATTERN={p}",f"+GAP={gap}",f"+SEED={seed}",f"+TURN={turn}"))
    proof = subprocess.check_output([sys.executable, "verification/wave3/prove.py"],text=True)
    data["proof"] = extract(proof)
    return data


def guest_inputs(path):
    config = (path/".config").read_text().splitlines()
    for flag in ("CONFIG_NR_CPUS=32", "CONFIG_SMP=y", "CONFIG_RISCV_BOOT_SPINWAIT=y", "CONFIG_MMU=y",
                 "CONFIG_RISCV_ISA_V=y", "# CONFIG_BLK_DEV_INITRD is not set"):
        require(flag in config, flag)
    return {"linux":"6.12.60", "linux_sha256":LINUX, "symbols":read(path/"symbols.json"),
            "artifacts":{name:digest(path/name) for name in ARTIFACTS},
            "compilers":{n:(path/n).read_text().strip() for n in ("compiler","linker","dtc")}}


def kernel(path):
    path = path.resolve()
    subprocess.run([sys.executable,"verification/kernel/image.py",str(path)],check=True)
    data = guest_inputs(path)
    symbols = data["symbols"]
    args = [f"+DIR={path}"]
    for arg,key in (("START","start_kernel"),("CALLIN","smp_callin"),("PRIMARY","cpu19_primary"),
                    ("SECONDARY","cpu19_secondary"),("ARRIVED","cpu19_arrived"),("LOTTERY","hart_lottery")):
        value = symbols[key]
        if arg in ("ARRIVED","LOTTERY"):
            value = value-symbols["_start"]+0x80200000
        args.append(f"+{arg}={value:x}")
    boots = [simulate("kernel",*args,f"+LEADER={h}") for h in (0,31)]
    require(guest_inputs(path)==data,"guest changed during simulation")
    return dict(data,boots=boots)


def main():
    import audit
    parser = argparse.ArgumentParser()
    parser.add_argument("action",choices=("run","kernel","check","compare","bind"))
    parser.add_argument("--guest",type=Path)
    parser.add_argument("--verilator",default="verilator")
    args = parser.parse_args()
    if args.action in ("run","kernel"):
        initial = sources()
        tool = subprocess.check_output([args.verilator,"--version"],text=True).strip()
        target = GUEST if args.action=="kernel" else PHASE
        target.unlink(missing_ok=True)
        if args.action=="kernel":
            raw = kernel(args.guest)
            audit.boots(raw)
        else:
            raw = run()
            audit.phase(raw,read(OBJ/"results.json"))
        require(sources()==initial,"sources changed")
        save(target,dict(source_hashes=initial,tool=tool,raw=raw))
    else:
        ledger = read(BASE/"requirements.json")
        if args.action=="check":
            audit.check(read(ARCHIVE),ledger,read(PRIOR))
        else:
            sim,guest = read(PHASE),read(GUEST)
            prior = read(OBJ/"results.json")
            require(sim["source_hashes"]==guest["source_hashes"]==sources() and
                    sim["tool"]==guest["tool"]==prior["tool"],"stale build")
            result = audit.result(sim["raw"],guest["raw"],prior)
            if args.action=="bind":
                ledger = audit.bind(ledger,result)
                audit.check(result,ledger,prior)
                save(PRIOR,prior)
                save(ARCHIVE,result)
                save(BASE/"requirements.json",ledger)
            else:
                audit.check(result,ledger,prior)
                require(result==read(ARCHIVE) and prior==read(PRIOR),"replay differs from archive")
        print("CPU19 Wave 3 PASS, 32 harts, two kernel-only boot orders, finite stage contract")


if __name__=="__main__":
    main()

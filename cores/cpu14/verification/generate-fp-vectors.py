#!/usr/bin/env python3
"""Package official TestFloat results as static inputs for the SV checker.

No expected arithmetic is calculated here. The external oracle is Berkeley
TestFloat linked to Berkeley SoftFloat's RISCV specialization. Neither is a
runtime simulation dependency. Use the pinned commits in fp/manifest.json.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument("--generator", required=True, type=Path)
parser.add_argument("--softfloat", required=True, type=Path)
parser.add_argument("--testfloat", required=True, type=Path)
parser.add_argument("--count", type=int, default=96)
args = parser.parse_args()
out = Path(__file__).parent / "vectors" / "fp"
out.mkdir(parents=True, exist_ok=True)
rounds = ["-rnear_even", "-rminMag", "-rmin", "-rmax", "-rnear_maxMag"]
MASK = (1 << 64) - 1

def revision(path):
    return subprocess.check_output(["git", "-C", str(path), "rev-parse", "HEAD"], text=True).strip()

def box(x, kind):
    if kind == "f32":
        return x | 0xffffffff00000000
    if kind in ("i32", "ui32") and x & 0x80000000:
        return x | 0xffffffff00000000
    return x & MASK

manifest = {"softfloat_commit": revision(args.softfloat),
            "testfloat_commit": revision(args.testfloat),
            "softfloat_specialization": "RISCV", "tininess": "after_rounding",
            "generator_sha256": hashlib.sha256(args.generator.read_bytes()).hexdigest(),
            "seed": 1, "cases_per_operation_and_rounding_mode": args.count,
            "selection": "first N level-1 mixed structured/pseudorandom cases; no rejection sampling",
            "source_urls": ["https://github.com/ucb-bar/berkeley-softfloat-3", "https://github.com/ucb-bar/berkeley-testfloat-3"],
            "files": {}, "total_vectors": 0}
specs = []
for precision in (32, 64):
    ft = f"f{precision}"
    fmt = int(precision == 64)
    for op, group, count in (("add", 0, 2), ("sub", 1, 2), ("mul", 2, 2),
                             ("div", 3, 2), ("sqrt", 11, 1), ("mulAdd", None, 3)):
        specs.append((f"{ft}_{op}", [ft]*count, ft, group, fmt, 0, None))
    for op, rm in (("le", 0), ("lt", 1), ("eq", 2)):
        specs.append((f"{ft}_{op}", [ft, ft], "bool", 20, fmt, 2, rm))
    for it, selector in (("i32", 0), ("ui32", 1), ("i64", 2), ("ui64", 3)):
        specs.append((f"{ft}_to_{it}", [ft], it, 24, fmt, selector, None))
        specs.append((f"{it}_to_{ft}", [it], ft, 26, fmt, selector, None))
    other = "f64" if precision == 32 else "f32"
    specs.append((f"{other}_to_{ft}", [other], ft, 8, fmt, int(other == "f64"), None))

for function, inputs, output, group, fmt, selector, fixed_rm in specs:
    records = []
    commands = []
    for rm in (range(5) if fixed_rm is None else (fixed_rm,)):
        command = [str(args.generator.resolve()), "-seed", "1", "-level", "1",
                   rounds[rm], "-tininessafter", "-exact", function]
        commands.append(command[1:])
        proc = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        try:
            for _ in range(args.count):
                line = proc.stdout.readline()
                if not line:
                    raise RuntimeError(f"short oracle output for {function}")
                fields = [int(x, 16) for x in line.split()]
                assert len(fields) == len(inputs) + 2
                operands = [box(x, t) for x, t in zip(fields, inputs)]
                a, b, c, iv = (operands+[0,0,0])[:3]+[0]
                if inputs[0].startswith(("i", "u")):
                    iv, a, b, c = operands[0], 0, 0, 0
                result = box(fields[-2], output)
                flags = fields[-1]
                is_int = int(not output.startswith("f"))
                if group is None:
                    insn = (3<<27)|(fmt<<25)|(2<<20)|(1<<15)|(rm<<12)|(4<<7)|0x43
                else:
                    rs2 = selector if group in (8,24,26) else (2 if len(inputs)==2 else 0)
                    insn = (group<<27)|(fmt<<25)|(rs2<<20)|(1<<15)|(rm<<12)|(3<<7)|0x53
                records.append(f"{insn:08x} {a:016x} {b:016x} {c:016x} {iv:016x} {rm:x} {result:016x} {flags:02x} {is_int:x} 0\n")
                if group is None:
                    sign = 1 << (63 if fmt else 31)
                    # Algebraic operand sign transformations exercise all four
                    # architectural FMA opcodes against the same external result.
                    for opcode, ax, cx in ((0x47,a,c^sign),(0x4b,a^sign,c),(0x4f,a^sign,c^sign)):
                        inst = (insn & ~0x7f) | opcode
                        records.append(f"{inst:08x} {ax:016x} {b:016x} {cx:016x} {iv:016x} {rm:x} {result:016x} {flags:02x} 0 0\n")
        finally:
            # TestFloat handles SIGTERM itself; a full stdout pipe can prevent
            # that handler from completing. We have consumed the selected prefix.
            proc.kill()
            proc.wait(timeout=10)
            proc.stdout.close()
    path = out / f"{function}.hex"
    path.write_text("".join(records))
    manifest["files"][path.name] = {"sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
                                   "vectors":len(records), "commands":commands}
    manifest["total_vectors"] += len(records)
(out / "index.txt").write_text("".join(name+"\n" for name in sorted(manifest["files"])))
(out / "manifest.json").write_text(json.dumps(manifest, indent=2)+"\n")
print(f"Packaged {manifest['total_vectors']} official TestFloat vectors in {len(manifest['files'])} files")

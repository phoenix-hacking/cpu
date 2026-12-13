"""Verify the exact previously built Linux 6.12.60 guest before executing it."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys

HEX = "87c1a6a0365eff9c2b12eaadb421cff000f551de71cc021ce6e1caf43ec47a85"
SYMBOLS = "743cc0de27fb46a1562dfdd634b11c815d1bb8e0d81ab25e75b0da98d0e59d65"


def run_guest(folder, mode):
    path = Path(folder)
    for file, expected in (("cpu18.hex", HEX), ("symbols.json", SYMBOLS)):
        if hashlib.sha256((path/file).read_bytes()).hexdigest() != expected:
            raise ValueError("unexpected Linux input " + file)
    sym = json.loads((path/"symbols.json").read_text())
    cmd = ["obj_dir/boot/sim", f"+IMAGE={path/'cpu18.hex'}", f"+MAP={mode}",
           f"+START={sym['start_kernel']:x}", f"+PROBE={sym['cpu18_primary']:x}"]
    for name, field in [("LOTTERY","hart_lottery"),("OUTPUT","cpu18_output"),("ARRIVED","cpu18_arrived")]:
        cmd.append(f"+{name}={sym[field]-sym['_start']+0x80200000:x}")
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=360)
    if result.returncode or "K21_PASS " not in result.stdout:
        raise ValueError(result.stdout[-1500:])
    return result.stdout


if __name__ == "__main__":
    for i in range(2):
        print(run_guest(sys.argv[1], i), flush=True)

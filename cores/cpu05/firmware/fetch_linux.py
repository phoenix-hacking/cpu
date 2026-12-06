#!/usr/bin/env python3
"""Fetch the optional, pinned external OpenSBI/Linux/initramfs integration guest.

The guest is not part of the authored RTL and is not an ISA-correctness oracle.
No binary is committed to this repository. This command verifies its SHA-256.
"""
from pathlib import Path
import hashlib,urllib.request
ROOT=Path(__file__).resolve().parents[3]
URL='https://github.com/WadeGao/rv64_emulator/releases/download/v1.0.0/fw_payload.bin'
SHA='35a4a94915094551a3e9b368afb900f66b38bce9ed24c45bf4f2c2eab96fbe80'
path=ROOT/'.tools/cpu05-linux/fw_payload.bin'
path.parent.mkdir(parents=True,exist_ok=True)
if not path.exists():
    temporary=path.with_suffix('.partial')
    try:
        with urllib.request.urlopen(URL,timeout=45) as source,temporary.open('wb') as target:
            while block:=source.read(1024*1024):target.write(block)
        if hashlib.sha256(temporary.read_bytes()).hexdigest()!=SHA:raise ValueError('External guest hash mismatch')
        temporary.replace(path)
    finally:temporary.unlink(missing_ok=True)
if path.stat().st_size!=19651624 or hashlib.sha256(path.read_bytes()).hexdigest()!=SHA:
    raise SystemExit('External guest size/hash mismatch; refusing to run it')
print(f'Linux guest verified: {SHA} {path}')

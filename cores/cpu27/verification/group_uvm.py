"""Batch small Verilator class translation units for a memory-limited build."""
from pathlib import Path
import re
import sys

folder = Path(sys.argv[1])
mk = folder / "Vcpu27_uvm_top_classes.mk"
original = mk.read_text()
groups = 0

def pack(match):
    global groups
    names = match[2].replace("\\", "").split()
    chunks = []
    current = []
    size = 0
    for name in names:
        length = (folder / (name + ".cpp")).stat().st_size
        if size and size + length > 420000:
            chunks.append(current)
            current = []
            size = 0
        current.append(name)
        size += length
    if current:
        chunks.append(current)
    new = []
    for chunk in chunks:
        if len(chunk) == 1:
            new.append(chunk[0])
            continue
        name = f"window_batch_{groups:03d}"
        groups += 1
        (folder / (name + ".cpp")).write_text("".join(f'#include "{n}.cpp"\n' for n in chunk))
        new.append(name)
    return match[1] + ' ' + ' '.join(new) + '\n'

updated = re.sub(r'^(VM_(?:CLASSES|SUPPORT)_(?:FAST|SLOW) \+=)(.*?)(?=\n\n)', pack, original, flags=re.M | re.S)
if not groups:
    raise ValueError("Expected generated class groups")
mk.write_text(updated)
print("UVM compilation batches", groups)

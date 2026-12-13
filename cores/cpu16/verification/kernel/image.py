"""Pack an unmodified linked Image and DTB for the SV loader."""
import json
from pathlib import Path
import sys

obj = Path(sys.argv[1])
image = obj/'arch/riscv/boot/Image'
dtb = obj/'cpu16.dtb'
symbols = {}
for line in (obj/'System.map').read_text().splitlines():
    cols = line.split()
    if len(cols) == 3 and cols[2] in ('_start', 'start_kernel', 'cpu16_probe', 'cpu16_images', 'cpu16_exception', 'riscv_v_setup_vsize'):
        symbols[cols[2]] = cols[0]
if len(symbols) != 6 or symbols['_start'] != 'ffffffff80000000':
    raise ValueError('Missing kernel symbols')
if image.stat().st_size > 0xc00000 or dtb.stat().st_size > 0x200000:
    raise ValueError('Image exceeds memory map')
with (obj/'cpu16.hex').open('w') as out:
    for path, offset in ((image, 0x200000), (dtb, 0xe00000)):
        data = path.read_bytes()
        out.write(f'@{offset//8:x}\n')
        for i in range(0, len(data), 8):
            out.write(f"{int.from_bytes(data[i:i+8], 'little'):016x}\n")
(obj/'symbols.json').write_text(json.dumps(symbols, sort_keys=True)+'\n')
print(' '.join('+'+key+'='+symbols[name] for key, name in
               [('START','start_kernel'),('PROBE','cpu16_probe'),('HANDLER','cpu16_exception'),('SIZE','riscv_v_setup_vsize')]))

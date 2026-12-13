"""Load the linked Image and FDT intact behind a 16-instruction M-mode stub."""
import json
from pathlib import Path
import struct
import sys

# Compute entry and FDT addresses, read mhartid, set mepc, allow RAM via
# TOR, delegate synchronous exceptions and STIP, select MPP=S, then mret.
FIRMWARE = struct.pack('<16I', 0x00200297, 0x00e00597, 0xffc58593, 0xf1402573,
                       0x34129073, 0xfff00313, 0x3b031073, 0x30231073,
                       0x00f00313, 0x3a031073, 0x02000313, 0x30331073,
                       0x00100313, 0x00b31313, 0x30031073, 0x30200073)


def pack(obj):
    image = (obj/'arch/riscv/boot/Image').read_bytes()
    dtb = (obj/'cpu18.dtb').read_bytes()
    names = {'_start', 'start_kernel', 'smp_callin', 'cpu18_primary', 'cpu18_secondary',
             'cpu18_output', 'hart_lottery', 'boot_cpu_hartid', 'release_group',
             'cpu18_arrived', '__bss_start', 'swapper_pg_dir', 'early_pg_dir', '__bss_stop'}
    symbols = {}
    for line in (obj/'System.map').read_text().splitlines():
        cols = line.split()
        if len(cols) == 3 and cols[2] in names:
            if cols[2] in symbols:
                raise ValueError('ambiguous kernel symbol ' + cols[2])
            symbols[cols[2]] = int(cols[0], 16)
    if names != symbols.keys() or symbols['_start'] != 0xffffffff80000000:
        raise ValueError(f'Missing kernel symbols {names - symbols.keys()}')
    if max(len(image), symbols['__bss_stop'] - symbols['_start']) > 0xc00000 or len(dtb) > 0x200000:
        raise ValueError('Image exceeds memory map')
    with (obj/'cpu18.hex').open('w') as out:
        for data, offset in ((FIRMWARE, 0), (image, 0x200000), (dtb, 0xe00000)):
            out.write(f'@{offset//8:x}\n')
            for i in range(0, len(data), 8):
                out.write(f"{int.from_bytes(data[i:i+8], 'little'):016x}\n")
    if symbols['__bss_start'] - symbols['_start'] < len(image):
        raise ValueError("BSS overlaps the flat kernel image")
    # Explicitly zero all 16 MiB including Linux BSS, then stripe into
    # eight physical banks. Both address mappings use the same image.
    ram = bytearray(1 << 24)
    for data, base in ((FIRMWARE, 0), (image, 0x200000), (dtb, 0xe00000)):
        ram[base:base+len(data)] = data
    for mode in (0, 1):
        for home in range(8):
            with (obj/f'h{mode}-{home}.hex').open('w') as out:
                for index in range(1 << 17):
                    byte = 128 * index + 16 * (home ^ ((index//4) % 8 if mode else 0))
                    out.write(f"{int.from_bytes(ram[byte:byte+16], 'little'):x}\n")
    (obj/'symbols.json').write_text(json.dumps(symbols, sort_keys=True)+'\n')


if __name__ == '__main__':
    pack(Path(sys.argv[1]))

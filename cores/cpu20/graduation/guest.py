"""Run the instrumented 32-hart test with the CPU19 firmware ABI."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess
import sys

G = Path('graduation')
OUT = Path('obj_dir')
FILES = ('arch/riscv/boot/Image', 'cpu19.dtb', 'cpu19.hex', '.config', 'symbols.json',
         *(f'h{h}.hex' for h in range(16)))


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def metadata(directory):
    data = {'artifacts': {name: digest(directory/name) for name in FILES},
            'symbols': json.loads((directory/'symbols.json').read_text()),
            'compilers': {name: (directory/name).read_text().strip() for name in ('compiler', 'linker', 'dtc')}}
    pinned = json.loads((G/'kernel/pinned.json').read_text())
    if any(data[key] != pinned[key] for key in ('artifacts', 'symbols')):
        raise ValueError('The guest differs from the pinned 32-hart Linux 6.12.60 build')
    return data


def boot(directory, leader, symbols):
    flags = [f'+DIR={directory}', f'+LEADER={leader}']
    for flag, key in [('START','start_kernel'), ('CALLIN','smp_callin'), ('PRIMARY','cpu19_primary'),
                      ('SECONDARY','cpu19_secondary'), ('ARRIVED','cpu19_arrived'), ('LOTTERY','hart_lottery')]:
        value = symbols[key]
        if flag in ('ARRIVED','LOTTERY'):
            value = value-symbols['_start']+0x80200000
        flags.append(f'+{flag}={value:x}')
    log = OUT/f'mesh-boot-{leader}.log'
    with log.open('w') as f:
        proc = subprocess.run([OUT/'platform/sim', *flags], stdout=f, stderr=subprocess.STDOUT, timeout=5400)
    text = log.read_text()
    if proc.returncode or any(t in text for t in ('%Warning', '%Fatal', '%Error')):
        raise ValueError(text[-1400:])
    lines = [s for s in text.splitlines() if s.startswith(('K19_ENTRY ', 'K19_HART ', 'K19_PASS ', 'G20_BANK '))]
    print(lines[-1], flush=True)
    return lines


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('directory', type=Path)
    args = parser.parse_args()
    directory = args.directory.resolve()
    data = metadata(directory)
    with ThreadPoolExecutor(max_workers=2) as pool:
        boots = list(pool.map(lambda leader: boot(directory, leader, data['symbols']), (0,31)))
    if metadata(directory) != data:
        raise ValueError('Guest changed during simulation')
    (OUT/'mesh-linux.json').write_text(json.dumps(dict(**data, boots=boots), indent=2, sort_keys=True)+'\n')

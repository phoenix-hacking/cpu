"""Run the instrumented 32-hart test with the CPU19 firmware ABI."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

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



def flags(directory, leader):
    symbols = metadata(directory)['symbols']
    args = [f'+DIR={directory}', f'+LEADER={leader}', f'+MAP={int(leader != 0)}']
    for flag, key in [('START','start_kernel'), ('CALLIN','smp_callin'), ('PRIMARY','cpu19_primary'),
                      ('SECONDARY','cpu19_secondary'), ('ARRIVED','cpu19_arrived'), ('LOTTERY','hart_lottery')]:
        value = symbols[key]
        if flag in ('ARRIVED','LOTTERY'):
            value = value-symbols['_start']+0x80200000
        args.append(f'+{flag}={value:x}')
    return args


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('directory', type=Path)
    parser.add_argument('leader', type=int, choices=(0, 31))
    args = parser.parse_args()
    subprocess.run([OUT/'g21/sim', *flags(args.directory.resolve(), args.leader)], check=True, timeout=5400)
    metadata(args.directory.resolve())

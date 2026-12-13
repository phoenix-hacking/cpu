"""Run the instrumented 8-hart test with the CPU22 firmware ABI."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

G = Path("sync")
OUT = Path('obj_dir')
FILES = ('arch/riscv/boot/Image', 'cpu22.dtb', 'cpu22.hex', '.config', "symbols.json")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def metadata(directory):
    data = {'artifacts': {name: digest(directory/name) for name in FILES},
            'symbols': json.loads((directory/'symbols.json').read_text()),
            'compilers': {name: (directory/name).read_text().strip() for name in ('compiler', 'linker', 'dtc')}}
    pinned = json.loads((G/'kernel/pinned.json').read_text())
    if any(data[key] != pinned[key] for key in ('artifacts', 'symbols')):
        raise ValueError('The guest differs from the pinned 8-hart Linux 6.12.60 build')
    return data



def flags(directory, leader):
    symbols = metadata(directory)['symbols']
    args = [f'+DIR={directory}', f'+LEADER={leader}']
    for flag, key in [('START','start_kernel'), ('CALLIN','smp_callin'), ('PRIMARY','cpu22_primary'),
                      ('SECONDARY','cpu22_secondary'), ('ARRIVED','cpu22_arrived'), ('LOTTERY','hart_lottery')]:
        value = symbols[key]
        if flag in ('ARRIVED','LOTTERY'):
            value = value-symbols['_start']+0x80200000
        args.append(f'+{flag}={value:x}')
    return args


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('directory', type=Path)
    parser.add_argument('leader', type=int, choices=(0, 7))
    parser.add_argument('--vs',action='store_true')
    parser.add_argument('--trace',action='store_true')
    parser.add_argument('--driver',action='store_true')
    parser.add_argument('--paired',action='store_true')
    args = parser.parse_args()
    if args.paired:
        if args.leader != 0:
            parser.error('--paired requires leader 0')
        args.vs = args.driver = True
    if args.driver and not args.vs:
        parser.error('--driver requires --vs')
    options = [flag for enabled,flag in (
        (args.vs, '+VS'), (args.driver, '+DRIVER'), (args.paired, '+PAIRED'),
        (args.trace, '+TRACE')) if enabled]
    options = [flag for enabled,flag in (
        (args.vs, '+VS'), (args.driver, '+DRIVER'), (args.paired, '+PAIRED'),
        (args.trace, '+TRACE')) if enabled]
    subprocess.run([OUT/'sync/sim', *flags(args.directory.resolve(), args.leader), *options],
                   check=True, timeout=5400)
    metadata(args.directory.resolve())

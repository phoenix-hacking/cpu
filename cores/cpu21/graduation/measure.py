"""Build inventory and collectors for CPU21's local SystemVerilog campaigns."""
from pathlib import Path
import json
import re
import subprocess
import sys

from guest import flags, metadata
from mutate import BANK, G, HOME, SOURCES, VM

OBJ = Path('obj_dir')
SEEDS = (19, 73)
VM_SEEDS = (20, 71, 2026)
LOADS = [(19, p, g, 0) for p in range(1, 5) for g in
         ((1536, 512, 1) if p == 2 else (256, 64, 1))] + [(73, 1, 1, 120)]
MIX = [(spread, adaptive, retrain) for spread, retrain in ((0, 0), (1, 0), (1, 1))
       for adaptive in (0, 1)]
CROSS = re.compile(r"combinations\.<outcomes\[(\d)\],tags\[(\d)\],owners\[(\d)\],delays\[(\d)\]>' (\d+)$")
FABRIC = [f'graduation/rtl/cpu21_smp_{s}.sv' for s in
          ('net_pkg', 'adapter', 'switch', 'link', 'router', 'node', 'fabric', 'retrain')]
TOPS = dict(g21='platform', gpressure='pressure', gload='load', gvm='vm', ghelper='pointer', gclaim='claim', gsc='sc',
            grestart='restart', ginherit='inherited', guvm='full_uvm', gbank='bank')


def built(tier):
    name = TOPS[tier]
    top = 'cpu21_' + ('' if tier == 'gbank' else 'smp_') + name + ('' if tier == 'guvm' else '_tb')
    directory = OBJ/tier
    helper = [p for p in BANK if p.startswith('rtl/mesh/') or p.endswith('_pointer.sv')]
    helper.append('rtl/mesh/cpu21_mesh_cache.sv')
    files = set(dict(gvm=VM, gsc=HOME, gclaim=BANK, ghelper=helper, grestart=FABRIC, guvm=BANK, gbank=BANK).get(tier, SOURCES))
    files.add(f'graduation/tb/{top}.sv')
    if tier in ('g21', 'gpressure', 'gload', 'guvm'):
        files.add('tb/cpu21_history.sv')
        if tier != 'guvm':
            files.add('graduation/tb/dram.svh')
    if tier == 'g21':
        files.add('graduation/tb/mixed.svh')
    data = (directory/f'V{top}__verFiles.dat').read_text().splitlines()
    cmd = next(line for line in data if line.startswith('C '))
    if not all(flag in cmd for flag in ('--timing', '--assert', top)):
        raise ValueError('compile options for '+tier)
    if tier == 'guvm' and '--coverage-user' not in cmd:
        raise ValueError('missing native UVM coverage')
    observed = set()
    for line in data:
        if line.startswith('S '):
            path = line.split('"')[-2]
            if path in files:
                parts = line.split()
                current = Path(path).stat()
                stamp = 10**9*int(parts[5])+int(parts[6])
                if (int(parts[1]) != current.st_size or stamp != current.st_mtime_ns or
                        stamp > (directory/'sim').stat().st_mtime_ns):
                    raise ValueError(f'stale {tier} build for {path}')
                observed.add(path)
    if files != observed:
        raise ValueError(f'{tier} missing {files-observed}')


def parse(text):
    if any(tag in text for tag in ('%Fatal', '%Error', '%Warning')):
        raise ValueError(text[-950:])
    return [s for s in text.splitlines() if s.startswith((
        'P19_', 'N19_', 'R19_', 'S19_', 'G20_', 'G21_', 'G17_', 'W20_', 'B21_',
        'K19_ENTRY ', 'K19_HART ', 'K19_PASS ', 'UVM_ERROR', 'UVM_FATAL'))]


def execute(tier, *args):
    built(tier)
    p = subprocess.run([OBJ/tier/'sim', *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, timeout=5400)
    if p.returncode:
        raise ValueError(p.stdout[-950:])
    rows = parse(p.stdout)
    print(rows[0] if tier == 'guvm' else rows[-1], flush=True)
    return rows


def uvm_data(lines, path):
    cross = sorted([list(map(int, m.groups())) for row in path.read_text().splitlines()
                    if (m := CROSS.search(row))])
    return dict(lines=lines, native=cross)


def run(name):
    if name == 'uvm':
        runs = []
        for mode in ('BASELINE', 'ADAPTIVE'):
            path = OBJ/'guvm'/(mode+'.dat')
            path.unlink(missing_ok=True)
            lines = execute('guvm', '+'+mode, '+verilator+coverage+file+'+str(path))
            runs.append(uvm_data(lines, path))
        return runs
    if name == 'mix':
        return [execute('g21', '+MIX', f'+MAP={retrain}', *(['+SPREAD'] if spread else []),
                        *(['+RETRAIN'] if retrain else []),
                        '+ADAPTIVE' if adaptive else '+BASELINE') for spread, adaptive, retrain in MIX]
    if name == 'load':
        return [execute('gload', f'+SEED={s}', f'+PATTERN={p}', f'+GAP={gap}', f'+TURN={turn}')
                for s, p, gap, turn in LOADS]
    if name == 'fabric':
        proof = subprocess.check_output([sys.executable, G/'tb/prove.py'], text=True, timeout=900)
        safety = subprocess.check_output([sys.executable, G/'bank_proof.py'], text=True, timeout=420)
        arb = subprocess.check_output([sys.executable, G/'arb_proof.py'], text=True, timeout=260)
        return dict(bank_proof=safety.strip(), arb_proof=arb.strip(), pressure=[execute('gpressure', f'+SEED={s}') for s in SEEDS],
                    restart=execute('grestart'), proof=proof.strip())
    if name == 'inherit':
        return dict(vm=[execute('gvm', f'+SEED={s}') for s in VM_SEEDS],
                    programs=[execute('ginherit', f'+SEED={s}') for s in (1, 42)],
                    peer=[execute('gload', '+PATTERN=0', f'+SEED={s}') for s in VM_SEEDS[:2]],
                    helper=execute('ghelper'), claim=execute('gclaim'), sc=execute('gsc'), bank=execute('gbank'))
    if name == 'guest':
        directory = Path(sys.argv[2]).resolve()
        data = metadata(directory)
        boots = [execute('g21', *flags(directory, leader)) for leader in (0, 31)]
        if metadata(directory) != data:
            raise ValueError('guest changed during execution')
        return dict(**data, boots=boots)
    raise ValueError(name)


if __name__ == '__main__':
    for name in (['guest'] if sys.argv[1:2] == ['guest'] else sys.argv[1:]):
        (OBJ/f'g21-{name}.json').write_text(json.dumps(run(name), indent=2, sort_keys=True)+'\n')

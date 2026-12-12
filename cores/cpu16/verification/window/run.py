"""Build CPU16's optional issue window or verify its archived measurements."""
import argparse
import hashlib
from itertools import product
import json
from pathlib import Path
import re
import resource
import subprocess

import mutate

HERE = Path(__file__).resolve().parent
STAGE = mutate.STAGE
ARCHIVE = HERE/'results.json'
UVM_RECIPE = 'verification/window/uvm.mk'
UVM_SRC = 'verification/window/cpu16_window_uvm.sv'
SHAPES = tuple(product((1, 2, 4), repeat=2))
DIGEST = {1: 'd669621d168ffa88', 42: 'fcf5e7d91112edfd'}
OPS = ('vwaddu', 'vwadd', 'vwsubu', 'vwsub')
CUTS = ('first', 'middle', 'last')
REASONS = ('branch', 'value', 'memory')
CHILDREN = ('vfadd', 'addi')


def require(condition, why):
    if not condition:
        raise ValueError(why)


def inputs():
    files = (*mutate.SOURCES, mutate.RECIPE, UVM_RECIPE, UVM_SRC, 'verification/window/run.py',
             'verification/window/mutate.py')
    return {'cores/cpu16/'+p: hashlib.sha256((STAGE/p).read_bytes()).hexdigest() for p in files}


def verify_build(folder, lanes, banks, uvm=False):
    top = 'cpu16_window_uvm_top' if uvm else 'cpu16_window_tb'
    manifest = (folder/f'V{top}__verFiles.dat').read_text().splitlines()
    command = next(line[3:-1].split() for line in manifest if line.startswith('C "'))
    opts = ({'--coverage-user', '+define+UVM_NO_DPI'} if uvm else
            {f'-GLANES={lanes}', f'-GBANKS={banks}'})
    require({'--binary', '--assert', '--timing', 'rtl.f', top} | opts <= set(command)
            and '-DSYNTHESIS' not in command, 'Unexpected window build')
    stamps = {}
    for line in manifest:
        if line.startswith('S '):
            row = line.split(maxsplit=7)
            stamps[line.split('"')[-2]] = int(row[1]), int(row[5])*10**9 + int(row[6])
    sources = (*mutate.SOURCES, UVM_SRC) if uvm else mutate.SOURCES
    for name in sources:
        item = (STAGE/name).stat()
        require(stamps.get(name) == (item.st_size, item.st_mtime_ns), 'Rebuild for '+name)
    for recipe in ([mutate.RECIPE, UVM_RECIPE] if uvm else [mutate.RECIPE]):
        require((folder/'sim').stat().st_mtime_ns >= (STAGE/recipe).stat().st_mtime_ns,
                'Obsolete window recipe')


def native_counts(path):
    hits = {}
    prefix = 'cpu16_window_uvm::window_scoreboard::'
    for line in path.read_text().splitlines():
        if '\x01t\x02covergroup' not in line or prefix not in line:
            continue
        name, value = line.split('\x01h\x02')[-1].rsplit("' ", 1)
        name = name.removeprefix(prefix)
        if name.startswith(('banked.ports.', 'replayed.kills.')):
            require(name not in hits, 'Duplicate native bin')
            hits[name] = int(value)
    return hits


def uvm_runs(verilator, jobs, uvm_home, runs):
    subprocess.run(['make', '-f', UVM_RECIPE, 'window-uvm', f'JOBS={jobs}', f'UVM_HOME={uvm_home}',
                    f'VERILATOR={verilator}'], cwd=STAGE, check=True)
    folder = STAGE/'obj_dir/window-uvm'
    verify_build(folder, 4, 1, uvm=True)
    records = {}
    for seed in DIGEST:
        path = folder/f'seed-{seed}.dat'
        path.unlink(missing_ok=True)
        log = subprocess.check_output([folder/'sim', f'+SEED={seed}', '+verilator+coverage+file+'+str(path)],
                                      cwd=STAGE, text=True, stderr=subprocess.STDOUT, timeout=300)
        path.with_suffix('.log').write_text(log)
        lines = [s for s in log.splitlines() if s.startswith('WINDOW_')]
        require(lines[:-1] == runs[f'l4/b1/s{seed}'] and log.count('Verilog $finish') == 1,
                'UVM stimulus differs from standalone run')
        records[str(seed)] = dict(summary=lines[-1], hits=native_counts(path),
                                  reports=re.findall(r'^UVM_(?:ERROR|FATAL)\s*:\s*\d+ *$', log, re.M))
        print(lines[-1], flush=True)
    return records


def check_native(records, runs):
    require(set(records) == {'1', '42'}, 'UVM inventory')
    for seed, record in records.items():
        expected = {}
        # Compare native cross counts to the independently collected
        # physical conflict observations from the non-UVM executable.
        lines = runs[f'l4/b1/s{seed}']
        for line, (w, op, side, held) in zip(lines[1:49], product(range(3), range(4),
                                                              range(2), range(2)), strict=True):
            for lane, value in enumerate(re.findall(r'(?:one|two|all)=(\d+)', line)):
                name = (f'banked.ports.<widths[{w}],ops[{op}],dirs[{side}],'
                        f'holds[{held}],lanes[{lane}]>')
                expected[name] = int(value)
        conflicts = sum(expected.values())
        for cut, why, path in product(range(3), range(3), range(2)):
            expected[f'replayed.kills.<beats[{cut}],reasons[{why}],paths[{path}]>'] = 1
        require(len(expected) == 162 and min(expected.values()) > 0 and record['hits'] == expected,
                'Native cross differs from independent scoreboard')
        require(record['summary'] == f'WINDOW_UVM_PASS cuts=18 approvals=20 slots=50 conflicts={conflicts}'
                and [s.replace(' ', '') for s in record['reports']] == ['UVM_ERROR:0', 'UVM_FATAL:0'],
                'UVM totals or errors')


def execute(verilator, jobs, uvm_home):
    hashes = inputs()
    version = subprocess.check_output([verilator, '--version'], text=True).strip()
    runs = {}
    for lanes, banks in SHAPES:
        subprocess.run(['make', '-f', mutate.RECIPE, 'lint', 'build', f'JOBS={jobs}',
                        f'LANES={lanes}', f'BANKS={banks}', f'VERILATOR={verilator}'],
                       cwd=STAGE, check=True)
        folder = STAGE/f'obj_dir/window-{lanes}-{banks}'
        verify_build(folder, lanes, banks)
        for seed in DIGEST:
            log = subprocess.check_output([folder/'sim', f'+SEED={seed}'], cwd=STAGE,
                                          stderr=subprocess.STDOUT, timeout=120, text=True)
            (folder/f'seed-{seed}.log').write_text(log)
            require(log.count('Verilog $finish') == 1 and not re.search('%(Error|Fatal)', log),
                    'Incomplete simulation')
            lines = [s for s in log.splitlines() if s.startswith('WINDOW_')]
            runs[f'l{lanes}/b{banks}/s{seed}'] = lines
            print(lines[-1], flush=True)
    cells = decode(runs)
    native = uvm_runs(verilator, jobs, uvm_home, runs)
    check_native(native, runs)
    failures = mutate.run(verilator, jobs, runs['l4/b1/s1'])
    require(inputs() == hashes, 'Window sources changed during simulation')
    return dict(status='pass', simulator=version, source_hashes=hashes, runs=runs,
                cells=cells, defined=len(cells), unhit=[], failures=failures, native=native)


def decode(runs):
    require(set(runs) == {f'l{l}/b{b}/s{s}' for l, b in SHAPES for s in DIGEST},
            'Window run inventory')
    cells = {}
    for lanes, banks in SHAPES:
        for seed, digest in DIGEST.items():
            key = f'l{lanes}/b{banks}/s{seed}'
            lines = runs[key]
            require(len(lines) == 68 and lines[0] == 'WINDOW_KERNELS count=48',
                    'Missing workload or incomplete run '+key)
            # Require actual oversubscription at the bank, separately with
            # its port available and denied. A single lane competes for
            # two rows (two sources or two narrow halves of a wide result).
            cases = product((8, 16, 32), range(4), range(2), range(2))
            for line, (bits, op, write, held) in zip(lines[1:49], cases, strict=True):
                prefix = f'WINDOW_BANK sew={bits} op={op} write={write} stalled={held} '
                m = re.fullmatch(prefix + r'one=(\d+) two=(\d+) all=(\d+)', line)
                require(m, 'Bank observation order '+key)
                counts = tuple(map(int, m.groups()))
                for count, hits in zip((1, 2, 4), counts, strict=True):
                    require(count <= lanes or hits == 0, 'Impossible lane count')
                    # Demand on the four-lane design must independently
                    # hit the full cross on 4, 2 and 1 physical banks.
                    if lanes == 4 and count*banks == 4:
                        require(hits > 0, 'Missing bank conflict '+key)
                    side = 'write' if write else 'read'
                    pressure = 'held' if held else 'ready'
                    cell = f'bank/e{bits}/{OPS[op]}/{side}/{pressure}/lanes{count}'
                    cells[cell] = cells.get(cell, 0)+hits
            cuts = product(range(3), range(3), range(2))
            for line, (beat, reason, scalar) in zip(lines[49:67], cuts, strict=True):
                require(line == f'WINDOW_CHAIN cut={beat} reason={reason+1} scalar={scalar} count=1',
                        'Missing or duplicate squash '+key)
                cell = f'chain/{CUTS[beat]}/{REASONS[reason]}/{CHILDREN[scalar]}'
                cells[cell] = cells.get(cell, 0)+1
            prefix = (f'WINDOW_PASS lanes={lanes} banks={banks} seed={seed} wide=240 kills=18 '
                      'approvals=20 drains=1 resets=1 ')
            m = re.fullmatch(prefix + r'stalls=(\d+) stale=(\d+) work=(\d+) cycles=(\d+) '
                             + 'digest='+digest, lines[-1])
            require(m, 'Signature or totals '+key)
            stalls, stale, work, cycles = map(int, m.groups())
            require(0 < stale < work < cycles < 2000000 and 0 < stalls <= 2*lanes*work,
                    'Invalid progress '+key)
    require(len(cells) == 162 and min(cells.values()) > 0, 'Incomplete coverage')
    return cells


def validate(record):
    require(record['status'] == 'pass' and record['simulator'].startswith('Verilator 5.054 ')
            and record['source_hashes'] == inputs(), 'Stale window evidence')
    cells = decode(record['runs'])
    require(record['cells'] == cells and record['defined'] == len(cells) and record['unhit'] == [],
            'Derived coverage differs')
    check_native(record['native'], record['runs'])
    require(set(record['failures']) == set(mutate.FAULTS), 'Control inventory')
    for key, (_, _, _, marker) in mutate.FAULTS.items():
        line = record['failures'][key]
        require('%Fatal' in line and re.search(': '+marker+r'( |$)', line), 'Wrong first failure '+key)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'validate'))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--uvm-home', default=str(STAGE.parents[1]/'.tools/uvm'))
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    result = execute(args.verilator, args.jobs, args.uvm_home) if args.action == 'run' else json.loads(ARCHIVE.read_text())
    validate(result)
    if args.action == 'run':
        ARCHIVE.write_text(json.dumps(result, sort_keys=True, indent=2)+'\n')
    print('CPU16 window verified 4,320 widening trials, 864 dependent kernels, '
          '324 squashes, 360 approvals, 162 interaction cells, two UVM runs and 10 RTL controls')

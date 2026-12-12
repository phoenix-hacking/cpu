"""Measure legal RV32I load, store and load-fault cells on CPU1."""
import argparse
import collections
import hashlib
import json
import re
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve()
STAGE = HERE.parents[1]
ROOT = STAGE.parents[1]
TOP = 'cpu01_byte_memory_tb'
BENCH = f'tb/{TOP}.sv'
OUT = ROOT / 'build/cpu01/byte-memory'
EVIDENCE = STAGE / 'verification/evidence/byte-memory.json'
# Enumerate legal encodings directly rather than mirroring the bench's shifts.
LOADS = {0: ('lb', [0, 1, 2, 3]), 1: ('lh', [0, 2]), 2: ('lw', [0]),
         4: ('lbu', [0, 1, 2, 3]), 5: ('lhu', [0, 2])}
STORES = {0: ('sb', {0: 1, 1: 2, 2: 4, 3: 8}), 1: ('sh', {0: 3, 2: 12}), 2: ('sw', {0: 15})}
CLASSES = ['zero', 'one', 'max-positive', 'sign-bit', 'ones']


def inventory():
    cells = {}
    for kind, (load, lanes) in LOADS.items():
        for lane in lanes:
            tag = f'{load}.{lane}'
            cells[f'BYTE_FAULT kind={kind} lane={lane}'] = f'fault.{tag}'
            for i, value in enumerate(CLASSES):
                cells[f'BYTE_LOAD kind={kind} lane={lane} class={i}'] = f'load.{tag}.{value}'
            for sk, (store, masks) in STORES.items():
                for offset, mask in masks.items():
                    for same, reg in enumerate(['distinct', 'same']):
                        marker = (f'BYTE_STORE kind={sk} lane={offset} mask={mask} '
                                  f'load={kind} offset={lane} alias={same}')
                        cells[marker] = f'store.{store}.{offset}.0x{mask:x}.{tag}.{reg}'
    if len(cells) != 260 or len(set(cells.values())) != 260:
        raise ValueError('Incorrect CPU1 byte-memory inventory')
    return cells


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def measure(verilator, jobs):
    matrix = inventory()
    hits = collections.Counter()
    sources = [HERE, STAGE / BENCH, STAGE / 'rtl.f']
    sources += [STAGE / s for s in (STAGE / 'rtl.f').read_text().splitlines()]
    hashes = {str(f.relative_to(ROOT)): digest(f) for f in sources}
    records = []
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as temp:
        command = [verilator, '--binary', '--timing', '--assert', '-Wall', '-Wno-UNUSEDSIGNAL',
                   '-Wno-UNUSEDPARAM', '--output-split-cfuncs', '500', '-j', str(jobs),
                   '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0', '--top-module', TOP,
                   '-f', 'rtl.f', BENCH, '--Mdir', temp, '-o', 'sim']
        with (OUT / 'compile.log').open('w') as stream:
            subprocess.run(command, cwd=STAGE, check=True, stdout=stream, stderr=subprocess.STDOUT)
        for flag, reject in [('+DELAY=0', None), ('+DELAY=3', None),
                             ('+CORRUPT_READ', 'BYTE_RETIRE'), ('+CORRUPT_NEIGHBOR', 'BYTE_NEIGHBOR')]:
            result = subprocess.run([Path(temp) / 'sim', flag], cwd=STAGE, timeout=60,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            log = OUT / (flag[1:] + '.log')
            log.write_text(result.stdout)
            lines = result.stdout.splitlines()
            errors = [line for line in lines if '%Error:' in line or '%Fatal:' in line]
            summary = [line for line in lines if line.startswith('CPU01_BYTE_PASS')]
            if reject:
                fatal = re.fullmatch(rf'\[\d+\] %Fatal: {TOP}\.sv:(\d+): Assertion failed in '
                                     rf'{TOP}\.[^:]+: {reject}(?: .*|)', errors[0]) if errors else None
                if (result.returncode != 1 or summary or not fatal or
                        errors[1:] != [f'%Error: {BENCH}:{fatal[1]}: Verilog $stop']):
                    raise ValueError(f'Incorrect rejection for {flag} in {log}')
            else:
                expected = f'CPU01_BYTE_PASS delay={flag[-1]} reads=260 writes=182 faults=13'
                observed = [line for line in lines if line.startswith('BYTE_')]
                if (result.returncode or errors or summary != [expected] or
                        sorted(observed) != sorted(matrix)):
                    raise ValueError(f'Incomplete CPU1 memory observations in {log}')
                hits.update(matrix[line] for line in observed)
            records.append(dict(flag=flag, exit=result.returncode, expected_rejection=reject,
                                log_sha256=digest(log)))
    if any(digest(ROOT / f) != sha for f, sha in hashes.items()):
        raise ValueError('Input changed during measurement')
    return dict(status='pass', defined=len(matrix), cells=dict(sorted(hits.items())), unhit=[],
                source_hashes=hashes, outcomes=records)


def publish(record):
    requirements = STAGE / 'verification/requirements.json'
    data = json.loads(requirements.read_text())
    evidence = str(EVIDENCE.relative_to(ROOT))
    for number in (5, 6):
        row = next(r for r in data['requirements'] if r['id'] == f'CPU01-V{number:03}')
        names = sorted(cell for cell in record['cells'] if cell.startswith('store.') == (number == 6))
        if len(names) != (78 if number == 5 else 182) or len(row['required_interactions']) != 1:
            raise ValueError('Interaction inventory changed')
        if any(not item.startswith('Enumerate, measure and close every reachable cell')
               for item in row['open']):
            raise ValueError('Review additional obligations before publishing')
        row['evidence'] = [e for e in row['evidence'] if e['path'] != evidence]
        row['evidence'].append(dict(kind='coverage', path=evidence,
                                    detail='Two timing schedules and exact read and neighboring-byte negative controls.'))
        row['interaction_evidence'] = [dict(interaction=row['required_interactions'][0],
                                            path=evidence, required_cells=names, hit_cells=names)]
        row.update(status='checked', open=[])
    EVIDENCE.write_text(json.dumps(record, indent=2) + '\n')
    requirements.write_text(json.dumps(data, indent=2) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--update', action='store_true', help='Refresh the two measured requirements')
    args = parser.parse_args()
    report = measure(args.verilator, args.jobs)
    (OUT / 'coverage.json').write_text(json.dumps(report, indent=2) + '\n')
    if args.update:
        publish(report)
    print('PASS CPU1 byte memory, 65 extension cases, 13 load faults, 182 store/reload cases, '
          'two delay schedules and two exact checker rejections')

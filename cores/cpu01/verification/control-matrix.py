"""Execute CPU1 control transfers, including legal and misaligned targets."""
import argparse
import hashlib
import json
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

SCRIPT = Path(__file__).resolve()
STAGE = SCRIPT.parents[1]
ROOT = STAGE.parents[1]
BUILD = ROOT / 'build'
OUT = BUILD / 'cpu01/control'
TOP = 'cpu01_control_tb'
BENCH = f'tb/{TOP}.sv'
RECORD = STAGE / 'verification/evidence/control-matrix.json'
sys.path.insert(0, str(ROOT / 'tools'))
from evidence import check_coverage  # noqa: E402


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inventory():
    jumps = {}
    # JAL has no source operand or odd target. For JALR, x5 is the source.
    for indirect, registers, alignments in [(0, (0, 6), (0, 2)), (1, (0, 5, 6), range(4))]:
        for rd in registers:
            for low in alignments:
                for sign in (0, 1):
                    trap = int(low in (2, 3))
                    marker = f'JUMP kind={indirect} negative={sign} rd={rd} low={low} trap={trap}'
                    op = 'jalr' if indirect else 'jal'
                    jumps[marker] = f'{op}.negative{sign}.rd{rd}.low{low}.trap{trap}'
    return jumps


def execute(verilator, jobs):
    sources = [SCRIPT, STAGE / 'rtl.f', STAGE / BENCH]
    sources += [STAGE / name for name in (STAGE / 'rtl.f').read_text().splitlines()]
    hashes = {str(p.relative_to(ROOT)): sha(p) for p in sources}
    jumps = inventory()
    cells = {}
    runs = []
    OUT.mkdir(parents=True, exist_ok=True)
    for pc in (0, 2):
        log = OUT / f'reset-{pc}.log'
        db = log.with_suffix('.dat')
        db.unlink(missing_ok=True)
        with tempfile.TemporaryDirectory(dir=OUT) as temp:
            cmd = [verilator, '--binary', '--timing', '--assert', '--coverage', f'-GRESET_PC={pc}',
                   '-Wall', '-Wno-UNUSEDPARAM', '-Wno-UNUSEDSIGNAL', '-j', str(jobs), '-MAKEFLAGS',
                   'OPT_FAST=-O0 OPT_SLOW=-O0', '--output-split-cfuncs', '500', '--top-module', TOP,
                   '-f', 'rtl.f', BENCH, '--Mdir', temp, '-o', 'sim']
            with (OUT / f'compile-{pc}.log').open('w') as stream:
                subprocess.run(cmd, cwd=STAGE, stdout=stream, stderr=subprocess.STDOUT, check=True)
            with log.open('w') as stream:
                subprocess.run([Path(temp) / 'sim', '+verilator+coverage+file+' + str(db)], cwd=STAGE,
                               stdout=stream, stderr=subprocess.STDOUT, timeout=60, check=True)
        text = log.read_text()
        summary = 'CPU01_BAD_RESET_PASS' if pc else 'CPU01_CONTROL_PASS jumps=32 branches=12 exceptions=6'
        if [line for line in text.splitlines() if line.startswith('CPU01_')] != [summary] or any(
                token in text for token in ('%Fatal:', '%Error:')):
            raise ValueError(f'Unexpected control result in {log}')
        observed = [line for line in text.splitlines() if line.startswith('JUMP ')]
        if sorted(observed) != ([] if pc else sorted(jumps)):
            raise ValueError(f'Jump inventory mismatch in {log}')
        cells.update({jumps[line]: 1 for line in observed})
        runs.append(dict(reset_pc=pc, log_sha256=sha(log), coverage_sha256=sha(db)))
    if len(cells) != 32 or any(sha(ROOT / name) != value for name, value in hashes.items()):
        raise ValueError('Incomplete matrix or changed sources')
    return dict(status='pass', source_hashes=hashes, defined=len(jumps),
                cells=dict(sorted(cells.items())), unhit=[], runs=runs)


def coverage_review():
    # Only combine the same source location and point kind across harnesses.
    check_coverage(BUILD / 'uvm/cpu01_uvm', BUILD / 'coverage')
    canonical = sorted((BUILD / 'coverage').glob('*.dat'))
    expected = {f'cpu01_{test}_test-seed-{seed}' for seed in (1, 42)
                for test in ('random', 'smoke', 'fault', 'reset', 'latency')}
    if {p.stem for p in canonical} != expected:
        raise ValueError('Missing or unexpected CPU1 UVM databases')
    points = defaultdict(Counter)
    review = {}
    for group, files in [('canonical_uvm', canonical), ('with_control', [OUT / 'reset-0.dat', OUT / 'reset-2.dat'])]:
        for path in files:
            for line in path.read_text().splitlines():
                if not line.startswith("C '"):
                    continue
                key, value = line[3:].rsplit("' ", 1)
                fields = dict(x.split(chr(2), 1) for x in key.split(chr(1)) if chr(2) in x)
                name = fields['f'].removeprefix('cores/cpu01/')
                if not name.startswith('rtl/') or fields['t'] not in ('line', 'branch', 'expr', 'toggle'):
                    continue
                identifier = ':'.join([name, fields['l'], fields['n'], fields['o']])
                points[fields['t']][identifier] += int(value)
        review[group] = {k: dict(defined=len(v), hit=sum(x > 0 for x in v.values())) for k, v in points.items()}
    review['remaining_lines'] = sorted(k for k, value in points['line'].items() if not value)
    if len(points['branch']) != 62 or not all(points['branch'].values()):
        raise ValueError('Incomplete CPU1 RTL branch measurements')
    review['uvm_sha256'] = {p.name: sha(p) for p in canonical}
    return review


def publish(record):
    file = STAGE / 'verification/requirements.json'
    data = json.loads(file.read_text())
    row = next(item for item in data['requirements'] if item['id'] == 'CPU01-V004')
    if (row['required_interactions'] != ['Jump kind × destination alias × target alignment × trap.'] or
            any(not s.startswith('Enumerate, measure and close every reachable cell') for s in row['open'])):
        raise ValueError('Review changed CPU01-V004 obligations')
    path = str(RECORD.relative_to(ROOT))
    row['evidence'] = [item for item in row['evidence'] if item['path'] != path]
    row['evidence'].append(dict(kind='coverage', path=path,
                                detail='Signed offsets and all legal register roles and target low bits.'))
    row.update(status='checked', open=[], interaction_evidence=[
        dict(interaction=row['required_interactions'][0], path=path,
             required_cells=sorted(inventory().values()), hit_cells=sorted(record['cells']))])
    RECORD.write_text(json.dumps(record, indent=2) + '\n')
    file.write_text(json.dumps(data, indent=2) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--update', action='store_true', help='Include validated UVM coverage and refresh V004')
    args = parser.parse_args()
    result = execute(args.verilator, args.jobs)
    if args.update:
        result['rtl_point_review'] = coverage_review()
        publish(result)
    (OUT / 'coverage.json').write_text(json.dumps(result, indent=2) + '\n')
    print('PASS CPU1 control, 32 jump cells, 12 conditional branches, six exceptions and bad reset PC')

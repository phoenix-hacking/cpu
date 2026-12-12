"""Build the vector FP differential tests and validate source-bound receipts."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import resource
import shutil
import subprocess
import tempfile

STAGE = Path(__file__).resolve().parents[2]
ROOT = STAGE.parents[1]
OBJ = STAGE / 'obj_dir'
ARCHIVE = Path(__file__).with_name('results.json')
SHAPES = ((128, 4, 1), (256, 2, 2))
SEEDS = (1, 42)
FORMS = [(fn, vf) for fn in (0, 2, 36, 39, *range(40, 48))
         for vf in (0, 1) if fn != 39 or vf]
MUTANTS = {
    'fp-mask': ('fp', 'rtl/cpu16_core.sv', 'if (floating && lane_enable[0])',
                'if (floating)', 'CPU16_FP_FLAGS'),
    'fp-host': ('ooo', 'rtl/scalar/cpu16_service.sv',
                'serial_result_q.flags<=vdone.fflags;', "serial_result_q.flags<='0;",
                'CPU16_HOST_FP_FLAGS'),
}


def require(value, reason):
    if not value:
        raise ValueError(reason)


def files(tier):
    name = tier + '.f'
    paths = {name, 'Makefile', 'tops.mk', 'fp.mk', 'verification.mk', 'geometry.mk',
             *(STAGE / name).read_text().splitlines()}
    if tier == 'ooo':
        paths.add('tb/cpu16_ooo_tb.sv')
    return paths


def inputs():
    paths = files('fp') | files('ooo') | {'verification/fp/run.py'}
    return {str((STAGE / p).relative_to(ROOT)): hashlib.sha256((STAGE / p).read_bytes()).hexdigest()
            for p in sorted(paths)}


def directory(vlen, lanes, banks):
    return f'{vlen}-{lanes}' + ('' if banks == 2 else f'-b{banks}')


def negative(name, opts):
    tier, src, old, new, expected = MUTANTS[name]
    with tempfile.TemporaryDirectory(prefix='cpu16-fp-') as tmp:
        tmp = Path(tmp)
        for path in files(tier):
            (tmp / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(STAGE / path, tmp / path)
        original = (tmp / src).read_text()
        require(original.count(old) == 1, f'Stale mutation {name}')
        (tmp / src).write_text(original.replace(old, new))
        binary = 'obj_dir/' + ('256-2/fp/sim' if tier == 'fp' else 'ooo-4-256-2/sim')
        log = OBJ / f'mutation-{name}.log'
        with log.open('w') as handle:
            subprocess.run(['make', binary, *opts, 'VLEN=256', 'LANES=2', 'WIDTH=4',
                            'WRITE_BANKS=2'], cwd=tmp, stdout=handle,
                           stderr=subprocess.STDOUT, check=True)
        result = subprocess.run([binary, '+SEED=1'], cwd=tmp, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
        with log.open('a') as handle:
            handle.write(result.stdout)
        require(result.returncode and failure(result.stdout, expected), f'Mutation survived {name}')
        print(f'CPU16_FP_MUTATION_PASS {name} {expected}', flush=True)


def failure(log, expected):
    first = next((line for line in log.splitlines() if re.search(r'%(Fatal|Error)', line)), '')
    require(re.search(rf'\b{expected}\b', first) and '_PASS ' not in log,
            f'Expected first failure {expected}, got {first}')
    return first


def read_logs(verilator):
    record = dict(status='pass', source_hashes=inputs(), runs={}, mutations={},
                  simulator=subprocess.check_output([verilator, '--version'], text=True).strip(),
                  cells={}, unhit=[], scope='Selected binary32/64 vector forms only, 20 classes '
                  'per form, mask and rounding combination. One bit per checked class.')
    for shape in SHAPES:
        for seed in SEEDS:
            key = directory(*shape)
            log = (OBJ / key / 'fp' / f'seed-{seed}.log').read_text()
            require('Verilog $finish' in log and '%Fatal' not in log and '%Error' not in log,
                    f'Incomplete run {key}/{seed}')
            rows = re.findall(r'^CPU16_FP_PASS .*$', log, re.M)
            require(len(rows) == 1, 'Missing or duplicate FP summary')
            bitmaps = {}
            for line in log.splitlines():
                if not line.startswith('CPU16_FP_CELL '):
                    continue
                match = re.fullmatch(r'CPU16_FP_CELL sew=(32|64) fn=(\d+) vf=([01]) rm=([0-4]) '
                                     r'masked=([01]) hits=([0-9a-f]{5})', line)
                require(match, 'Malformed FP coverage line')
                sew, fn, vf, rm, mask, bits = match.groups()
                cell = f'e{sew}/fn{fn}/vf{vf}'
                # Ten fields per group, ordered by rounding mode then mask.
                fields = bitmaps.setdefault(cell, [''] * 10)
                index = 2 * int(rm) + int(mask)
                require(not fields[index], f'Duplicate FP cell {line}')
                fields[index] = bits
            groups = {k: ''.join(fields) for k, fields in bitmaps.items()}
            record['runs'][f'{key}/{seed}'] = dict(summary=rows[0], groups=groups)
            for k, bits in groups.items():
                record['cells'][k] = record['cells'].get(k, 0) + int(bits, 16).bit_count()
    for name, (*_, expected) in MUTANTS.items():
        record['mutations'][name] = failure((OBJ / f'mutation-{name}.log').read_text(), expected)
    record['defined'] = len(record['cells'])
    return record


def validate(record):
    require(record['status'] == 'pass' and record['source_hashes'] == inputs(), 'Stale FP evidence')
    require(set(record['runs']) == {f'{directory(*shape)}/{s}' for shape in SHAPES for s in SEEDS},
            'FP run inventory')
    expected = {f'e{sew}/fn{fn}/vf{vf}': 'f' * 50 for sew in (32, 64) for fn, vf in FORMS}
    require(record['cells'] == {k: 200 * len(record['runs']) for k in expected}
            and record['defined'] == len(expected) and record['unhit'] == [], 'FP interaction counts')
    signatures = {}
    for v, l, b in SHAPES:
        for s in SEEDS:
            row = record['runs'][f'{directory(v, l, b)}/{s}']
            require(row['groups'] == expected, 'FP class cross')
            summary = re.fullmatch(
                rf'CPU16_FP_PASS vlen={v} lanes={l} banks={b} seed={s} checks=11378 '
                r'elements=16622 controls=338 fused=8 boundary=6 flags=17 digest=([0-9a-f]{16})',
                row['summary'])
            require(summary, 'Incorrect FP counters')
            require(signatures.setdefault(s, summary[1]) == summary[1], 'FP trace disagreement')
    require(len(set(signatures.values())) == len(SEEDS), 'No seed variation')
    require(set(record['mutations']) == set(MUTANTS), 'FP mutation inventory')
    for name, (*_, expected_checker) in MUTANTS.items():
        failure(record['mutations'][name], expected_checker)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'record', 'validate'))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if args.action == 'run':
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
        opts = [f'VERILATOR={args.verilator}', f'JOBS={args.jobs}']
        for v, l, b in SHAPES:
            subprocess.run(['make', 'fp-test', *opts, f'VLEN={v}', f'LANES={l}', f'WRITE_BANKS={b}',
                            'SEEDS=1 42'], cwd=STAGE, check=True)
        for name in MUTANTS:
            negative(name, opts)
    data = (json.loads(ARCHIVE.read_text()) if args.action == 'validate'
            else read_logs(args.verilator))
    validate(data)
    if args.action != 'validate':
        ARCHIVE.write_text(json.dumps(data, indent=2, sort_keys=True)+'\n')
    print('CPU16-V006 verified 9,200 FP combinations per run, four runs and two negative controls')

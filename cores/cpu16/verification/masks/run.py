"""Build and verify the CPU16 arithmetic mask/policy/overlap sweep."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import resource
import subprocess

STAGE = Path(__file__).resolve().parents[2]
ROOT = STAGE.parents[1]
ARCHIVE = Path(__file__).with_name('results.json')
SOURCES = ['rtl/scalar/cpu05_fp_pkg.sv', 'tb/cpu16_fp_reference.sv', 'tb/cpu16_mask_tb.sv']
SHAPES = ((128, 1, 2), (256, 4, 1))


def require(value, message):
    if not value:
        raise ValueError(message)


def inputs():
    sources = [*SOURCES, 'rtl.f', *(STAGE / 'rtl.f').read_text().splitlines(),
               'verification/masks/run.py']
    return {str((STAGE / p).relative_to(ROOT)): hashlib.sha256((STAGE / p).read_bytes()).hexdigest()
            for p in sources}


def inventory():
    for sew in (8, 16, 32, 64):
        for form in (0, 1, 3, 4, 5):
            if form in (1, 5):
                if sew < 32:
                    continue
                ops = (0, 2, 36, *([39] if form == 5 else []), *range(40, 48))
            else:
                ops = (0, 9, 10, 11) if form == 3 else (0, 2, 4, 6, 9, 10, 11)
            for overlap in range(4 if form in (0, 1) else 2):
                yield f'e{sew}/form{form}/alias{overlap}', ops


def simulate(shape, args):
    vlen, lanes, banks = shape
    folder = STAGE / f'obj_dir/mask-{vlen}'
    folder.mkdir(exist_ok=True, parents=True)
    subprocess.run([args.verilator, '--binary', '--timing', '--assert', '-j', str(args.jobs),
                    '-Wno-WIDTHEXPAND', '-Wno-WIDTHTRUNC', f'-GVLEN={vlen}', f'-GLANES={lanes}',
                    f'-GWRITE_BANKS={banks}', '--top-module', 'cpu16_mask_tb', '-f', 'rtl.f',
                    *SOURCES, '--Mdir', str(folder), '-o', 'sim'], cwd=STAGE, check=True)
    log = folder / 'test.log'
    with log.open('w') as out:
        result = subprocess.run([folder / 'sim', '+SEED=42'], cwd=STAGE, stdout=out,
                                stderr=subprocess.STDOUT, timeout=480)
    if result.returncode:
        raise ValueError(log.read_text()[-1000:])


def read_logs(verilator):
    record = dict(status='pass', source_hashes=inputs(), runs={}, cells={}, unhit=[],
                  simulator=subprocess.check_output([verilator, '--version'], text=True).strip(),
                  scope='Supported single-width integer and FP arithmetic. VLMAX=8. Each opcode '
                  'bitmap orders mask pattern, policy then vl. All nine lengths are required.')
    for vlen, _, _ in SHAPES:
        log = (STAGE / f'obj_dir/mask-{vlen}/test.log').read_text()
        require('Verilog $finish' in log and '%Error' not in log and '%Fatal' not in log,
                'Incomplete mask test')
        summaries = re.findall(r'^CPU16_MASK_PASS .*$', log, re.M)
        require(len(summaries) == 1, 'Missing or duplicate mask summary')
        seen = {}
        for line in log.splitlines():
            if not line.startswith('CPU16_MASK_CELL '):
                continue
            match = re.fullmatch(r'CPU16_MASK_CELL sew=(\d+) fn=(\d+) form=(\d+) '
                                 r'overlap=(\d+) hits=([a-f0-9]{36})', line)
            require(match, f'Malformed cell {line}')
            sew, fn, form, overlap, hits = match.groups()
            key = f'e{sew}/form{form}/alias{overlap}'
            group = seen.setdefault(key, {})
            require(fn not in group, 'Duplicate opcode cell')
            group[fn] = hits
            record['cells'][key] = record['cells'].get(key, 0) + int(hits, 16).bit_count()
        record['runs'][str(vlen)] = dict(groups=seen, summary=summaries[0])
    record['defined'] = len(record['cells'])
    return record


def validate(data):
    require(data['source_hashes'] == inputs() and data['status'] == 'pass', 'Stale mask evidence')
    require(set(data['runs']) == {str(v) for v, _, _ in SHAPES}, 'Geometry inventory')
    expected = {k: {str(op): 'f'*36 for op in ops} for k, ops in inventory()}
    require(data['cells'] == {k: len(ops)*144*len(SHAPES) for k, ops in inventory()}
            and data['unhit'] == [] and data['defined'] == len(expected), 'Missing mask coverage')
    signatures = set()
    for v, l, b in SHAPES:
        row = data['runs'][str(v)]
        require(row['groups'] == expected, 'Incomplete mask cross')
        match = re.fullmatch(rf'CPU16_MASK_PASS vlen={v} lanes={l} banks={b} seed=42 '
                             r'checks=48384 digest=([a-f0-9]{16})', row['summary'])
        require(match, 'Incorrect mask counters')
        signatures.add(match[1])
    require(len(signatures) == 1, 'Mask trace disagreement')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'record', 'validate'))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if args.action == 'run':
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
        for config in SHAPES:
            simulate(config, args)
    data = json.loads(ARCHIVE.read_text()) if args.action == 'validate' else read_logs(args.verilator)
    validate(data)
    if args.action != 'validate':
        ARCHIVE.write_text(json.dumps(data, indent=2, sort_keys=True)+'\n')
    print('CPU16-V002 verified 48,384 arithmetic interactions per VLEN and matching traces')

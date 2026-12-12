"""Build and verify the CPU16 integer permutation and reduction sweep."""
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
SOURCES = ['tb/cpu16_permute_tb.sv']
SHAPES = ((128, 1, 2), (256, 4, 1))


def require(value, message):
    if not value:
        raise ValueError(message)


def inputs():
    sources = [*SOURCES, 'rtl.f', *(STAGE / 'rtl.f').read_text().splitlines(),
               'verification/permute/run.py']
    return {str((STAGE / p).relative_to(ROOT)): hashlib.sha256((STAGE / p).read_bytes()).hexdigest()
            for p in sources}


def inventory():
    for sew in (8, 16, 32, 64):
        for form, ops, overlaps in ((2, (*range(8), 23), 3), (0, (12,), 3),
                                    (3, (12, 14, 15), 2), (4, (12, 14, 15), 2)):
            for overlap in range(overlaps):
                yield f'e{sew}/form{form}/alias{overlap}', ops


def simulate(shape, args):
    vlen, lanes, banks = shape
    folder = STAGE / f'obj_dir/permute-{vlen}'
    folder.mkdir(exist_ok=True, parents=True)
    subprocess.run([args.verilator, '--binary', '--timing', '--assert', '-j', str(args.jobs),
                    '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0', f'-GVLEN={vlen}', f'-GLANES={lanes}',
                    f'-GWRITE_BANKS={banks}', '--top-module', 'cpu16_permute_tb', '-f', 'rtl.f',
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
                  scope='Integer reductions, gathers, slides and compression. VLMAX=8. Each opcode '
                  'bitmap orders mask pattern, input variant then vl. All nine lengths are required.')
    for vlen, _, _ in SHAPES:
        log = (STAGE / f'obj_dir/permute-{vlen}/test.log').read_text()
        require('Verilog $finish' in log and '%Error' not in log and '%Fatal' not in log,
                'Incomplete permutation test')
        summaries = re.findall(r'^CPU16_PERMUTE_PASS .*$', log, re.M)
        require(len(summaries) == 1, 'Missing or duplicate permutation summary')
        seen = {}
        for line in log.splitlines():
            if not line.startswith('CPU16_PERMUTE_CELL '):
                continue
            match = re.fullmatch(r'CPU16_PERMUTE_CELL sew=(\d+) fn=(\d+) form=(\d+) '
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
    require(data['source_hashes'] == inputs() and data['status'] == 'pass', 'Stale permutation evidence')
    require(set(data['runs']) == {str(v) for v, _, _ in SHAPES}, 'Geometry inventory')
    expected = {k: {str(op): 'f'*36 for op in ops} for k, ops in inventory()}
    require(data['cells'] == {k: len(ops)*144*len(SHAPES) for k, ops in inventory()}
            and data['unhit'] == [] and data['defined'] == len(expected), 'Missing permutation coverage')
    signatures = set()
    for v, l, b in SHAPES:
        row = data['runs'][str(v)]
        require(row['groups'] == expected, 'Incomplete permutation cross')
        match = re.fullmatch(rf'CPU16_PERMUTE_PASS vlen={v} lanes={l} banks={b} seed=42 '
                             r'checks=24192 illegal=4608 digest=([a-f0-9]{16})', row['summary'])
        require(match, 'Incorrect permutation counters')
        signatures.add(match[1])
    require(len(signatures) == 1, 'Permutation trace disagreement')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'validate'))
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
    print('CPU16-V007 integer subset verified 24,192 cases per VLEN and matching traces')

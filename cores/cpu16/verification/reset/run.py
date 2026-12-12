"""Source-bound CPU16 standalone reset and full-host drain coverage."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

STAGE = Path(__file__).resolve().parents[2]
ROOT = STAGE.parents[1]
OBJ = STAGE / 'obj_dir'
ARCHIVE = Path(__file__).with_name('results.json')
STATES = ('idle', 'compute', 'request', 'response', 'finish')
TIMINGS = ('idle', 'replacement', 'completion')
WIDTHS = (4, 6)
SEEDS = (1, 42)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def inputs():
    paths = {'tb/cpu16_warm_tb.sv', 'tb/cpu16_reset_tb.sv', 'verification/reset/tests.mk',
             'verification/reset/run.py', 'ooo.f', 'rtl.f'}
    for f in ('ooo.f', 'rtl.f'):
        paths.update((STAGE / f).read_text().splitlines())
    return {str((STAGE / p).relative_to(ROOT)): hashlib.sha256((STAGE / p).read_bytes()).hexdigest()
            for p in sorted(paths)}


def key(state, store, count, timing):
    op = ('store' if store else 'load') if state >= 2 else 'none'
    return f'{STATES[state]}/{op}/outstanding{count}/{TIMINGS[timing]}'


def log(path, marker):
    text = (OBJ / path).read_text()
    require('Verilog $finish' in text and '%Fatal' not in text and '%Error' not in text,
            f'Incomplete run {path}')
    summaries = re.findall(rf'^CPU16_{marker}_PASS .*$', text, re.M)
    require(len(summaries) == 1, f'Incorrect summary count {path}')
    return text, summaries[0]


def read_logs(verilator):
    data = dict(status='pass', source_hashes=inputs(), runs={}, cells={}, unhit=[],
                simulator=subprocess.check_output([verilator, '--version'], text=True).strip(),
                scope='One outstanding element is reachable only in RESPONSE. Idle and compute '
                'have no load/store direction. Each warm run interrupts a load and a store.')
    text, data['runs']['cold'] = log('reset/reset.log', 'RESET')
    for line in text.splitlines():
        if not line.startswith('CPU16_RESET_CELL '):
            continue
        match = re.fullmatch(r'CPU16_RESET_CELL state=([0-4]) store=([01]) outstanding=([01]) '
                             r'timing=([0-2])', line)
        require(match, 'Malformed reset cell')
        state, store, count, timing = map(int, match.groups())
        name = key(state, store, count, timing)
        require(name not in data['cells'] and (state >= 2 or not store), 'Invalid reset cell')
        data['cells'][name] = 1
    for width in WIDTHS:
        for seed in SEEDS:
            name = f'warm/width{width}/seed{seed}'
            _, summary = log(f'warm-{width}/seed-{seed}.log', 'WARM')
            data['runs'][name] = summary
            data['cells'][name] = int(re.search(r' resets=(\d+)', summary)[1])
    data['defined'] = len(data['cells'])
    return data


def validate(data):
    require(data['source_hashes'] == inputs() and data['status'] == 'pass', 'Stale reset evidence')
    expected = {key(state, store, int(state == 3), timing): 1
                for state in range(5) for store in range(2 if state >= 2 else 1)
                for timing in range(3)}
    runs = data['runs']
    require(runs['cold'] == 'CPU16_RESET_PASS cases=24 stale=24 visible=24', 'Reset counters')
    host = set()
    for width in WIDTHS:
        for seed in SEEDS:
            name = f'warm/width{width}/seed{seed}'
            expected[name] = 2
            host.add(name)
            require(re.fullmatch(rf'CPU16_WARM_PASS width={width} seed={seed} resets=2 stale=2 '
                                 r'load_commits=3 store_commits=2 cycles=[1-9]\d*',
                                 runs.get(name, '')), 'Warm drain counters')
    require(set(runs) == host | {'cold'}, 'Run inventory')
    require(data['cells'] == expected and data['unhit'] == []
            and data['defined'] == len(expected), 'Incomplete reset cross')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'record', 'validate'))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if args.action == 'run':
        cmd = ['make', '-f', 'verification/reset/tests.mk', f'VERILATOR={args.verilator}',
               f'JOBS={args.jobs}', 'SEEDS=1 42']
        subprocess.run(cmd + ['cold'], cwd=STAGE, check=True)
        for width in WIDTHS:
            subprocess.run(cmd + ['warm', f'WIDTH={width}'], cwd=STAGE, check=True)
    record = json.loads(ARCHIVE.read_text()) if args.action == 'validate' else read_logs(args.verilator)
    validate(record)
    if args.action != 'validate':
        ARCHIVE.write_text(json.dumps(record, indent=2, sort_keys=True)+'\n')
    print('CPU16-V010 verified 24 standalone cases and eight integrated warm resets')

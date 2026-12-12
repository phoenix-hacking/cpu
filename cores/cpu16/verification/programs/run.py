"""Replay CPU16 programs or verify their complete, source-bound records."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
ROOT = STAGE.parents[1]
SEEDS = {'restart': (42,), 'workloads': (1, 42), 'context': (42,)}
WIDTHS = (4, 6)
FAULTS = ('page', 'permission', 'pmp', 'bus', 'suppressed')
KERNELS = ('saxpy', 'pairs', 'indexed', 'reduction', 'filter', 'reverse', 'scalar')
EVENTS = ('timer', 'exception', 'yield')
MARKERS = {'restart': 'RESTART', 'context': 'CONTEXT', 'workloads': 'WORKLOAD'}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def archive(test):
    return HERE / f'{test}.json'


def sources(test):
    return {'ooo.f', *(STAGE / 'ooo.f').read_text().splitlines(),
            'tb/cpu16_program.svh', f'tb/cpu16_{test}_tb.sv'}


def inputs(test):
    paths = sources(test) | {'verification/programs/run.py', 'verification/programs/tests.mk'}
    return {str((STAGE / p).relative_to(ROOT)): hashlib.sha256((STAGE / p).read_bytes()).hexdigest()
            for p in sorted(paths)}


def check_build(test, width, folder):
    top = f'cpu16_{test}_tb'
    manifest = (folder / f'V{top}__verFiles.dat').read_text()
    command = next(line[3:-1].split() for line in manifest.splitlines() if line.startswith('C "'))
    require({'--assert', '--timing', f'-GWIDTH={width}', top, 'ooo.f'} <= set(command)
            and '-DSYNTHESIS' not in command, f'Wrong build {folder}')
    stamps = {}
    for line in manifest.splitlines():
        if line.startswith('S '):
            fields = line.split(maxsplit=7)
            stamps[line.split('"')[-2]] = int(fields[1]), int(fields[5])*10**9 + int(fields[6])
    for name in sources(test):
        stat = (STAGE / name).stat()
        require(stamps.get(name) == (stat.st_size, stat.st_mtime_ns), f'Rebuild {folder} for {name}')
    binary = (folder / 'sim').stat().st_mtime_ns
    require(binary >= (HERE / 'tests.mk').stat().st_mtime_ns, 'Build recipe changed')
    return binary


def collect(test, verilator):
    runs = {}
    for width in WIDTHS:
        folder = STAGE / f'obj_dir/program-{test}-{width}'
        binary = check_build(test, width, folder)
        for seed in SEEDS[test]:
            log = folder / f'seed-{seed}.log'
            require(log.stat().st_mtime_ns >= binary, f'Rerun {log}')
            text = log.read_text()
            require(text.count('Verilog $finish') == 1 and '%Fatal' not in text and '%Error' not in text,
                    f'Incomplete simulation {log}')
            runs[f'w{width}/s{seed}'] = [line for line in text.splitlines() if line.startswith('CPU16_')]
    cells = decode(test, runs)
    return dict(status='pass', test=test, source_hashes=inputs(test), runs=runs, cells=cells,
                defined=len(cells), unhit=[],
                simulator=subprocess.check_output([verilator, '--version'], text=True).strip())


def restart_cells(width, lines):
    # One trial per position, direction and fault source. An additional
    # negative trial masks the would-be bus fault out of each instruction.
    cells = {}
    for k, fault in enumerate(FAULTS):
        for store, direction in enumerate(('load', 'store')):
            for masked in ((1,) if k == 4 else (0, 1)):
                for index in range(8):
                    expected = (f'CPU16_RESTART_CELL width={width} kind={k} store={store} '
                                f'masked={masked} target={index} traps={int(k != 4)} '
                                f'transfers={4 if masked else 8}')
                    require(lines[len(cells)] == expected, f'Fault or restart mismatch, expected {expected}')
                    cells[f'{fault}/{direction}/mask{masked}/i{index}'] = 1
    return cells, 'cases=144 restarts=128 transfers=832'


def workload_cells(width, lines):
    cells = {}
    cycles = 0
    for k, kernel in enumerate(KERNELS):
        for n in (1, 8, 19):
            loops = n if kernel == 'scalar' else (n + 7)//8
            stores = {'pairs': 2*n, 'reduction': 1, 'scalar': 1,
                      'filter': {1: 1, 8: 4, 19: 6}[n]}.get(kernel, n)
            prefix = (f'CPU16_WORKLOAD_CELL width={width} kernel={k} n={n} loops={loops} '
                      f'stores={stores} ')
            match = re.fullmatch(prefix + r'records=([1-9]\d*) requests=([1-9]\d*) cycles=([1-9]\d*)',
                                 lines[len(cells)])
            require(match, f'Kernel count mismatch, expected {prefix}')
            records, requests, elapsed = map(int, match.groups())
            require(records >= loops and requests >= stores and elapsed >= requests, 'Kernel counters')
            cycles += elapsed
            cells[f'{kernel}/n{n}'] = 1
    return cells, f'cases=21 cycles={cycles}'


def context_cells(width, lines):
    cells = {}
    for i in range(9):
        owner = (i + int(width == 6)) % 2
        state = (2, 3, 0)[i//3]
        expected = (f'CPU16_CONTEXT_CELL width={width} step={i} owner={owner} vs={state} '
                    f'event={i%3} start={3 if owner == 0 else 5} words=128')
        require(lines[i] == expected, f'Context mismatch, expected {expected}')
        cells[f'owner{owner}/vs{state}/{EVENTS[i%3]}'] = 1
    return cells, 'traps=9 saves=9 restores=9 checks=54'


def decode(test, runs):
    require(set(runs) == {f'w{w}/s{s}' for w in WIDTHS for s in SEEDS[test]}, 'Run inventory')
    count, check = {'restart': (144, restart_cells), 'workloads': (21, workload_cells),
                    'context': (9, context_cells)}[test]
    result = {}
    for width in WIDTHS:
        for seed in SEEDS[test]:
            name = f'w{width}/s{seed}'
            lines = runs[name]
            require(len(lines) == count + 1, f'Missing or duplicate measurements {name}')
            cells, totals = check(width, lines[:-1])
            suffix = '' if test == 'workloads' else r' cycles=[1-9]\d*'
            summary = f'CPU16_{MARKERS[test]}_PASS width={width} seed={seed} {totals}'
            require(re.fullmatch(summary + suffix, lines[-1]), f'Wrong totals for {name}')
            result.update({f'{name}/{key}': n for key, n in cells.items()})
    return result


def validate(test, data):
    require(data['test'] == test and data['source_hashes'] == inputs(test)
            and data['status'] == 'pass' and data['simulator'].startswith('Verilator 5.054 '),
            f'Stale {test} evidence or incorrect tool')
    cells = decode(test, data['runs'])
    require(data['cells'] == cells and data['defined'] == len(cells)
            and data['unhit'] == [], f'Incomplete {test} coverage')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'record', 'validate'))
    parser.add_argument('--test', choices=SEEDS)
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    for test in ([args.test] if args.test else SEEDS):
        if args.action == 'run':
            for width in WIDTHS:
                for seed in SEEDS[test]:
                    subprocess.run(['make', '-f', 'verification/programs/tests.mk', 'run',
                                    f'VERILATOR={args.verilator}', f'JOBS={args.jobs}',
                                    f'TEST={test}', f'WIDTH={width}', f'SEED={seed}'],
                                   cwd=STAGE, check=True)
        path = archive(test)
        data = (json.loads(path.read_text()) if args.action == 'validate'
                else collect(test, args.verilator))
        validate(test, data)
        if args.action != 'validate':
            path.write_text(json.dumps(data, indent=2, sort_keys=True)+'\n')
        print(f"CPU16 {test} verified {data['defined']} cases in {len(data['runs'])} runs")


if __name__ == '__main__':
    main()

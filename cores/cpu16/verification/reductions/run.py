"""Reproduce V007 reduction, permutation, UVM and full-host results."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import resource
import subprocess

import mutate

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
ROOT = STAGE.parents[1]
OBJ = STAGE / 'obj_dir'
ARCHIVE = HERE / 'results.json'
SHAPES = ((128, 1, 2), (256, 4, 1))
OPS = ('vrgatherei16', 'vslide1up', 'vslide1down', 'vfslide1up', 'vfslide1down',
       'vfredusum', 'vfredosum', 'vfredmin', 'vfredmax')
CONTROLS = {
    'folds-256': {'INDEX8': 'CPU16_FOLD_DATA op=0', 'BAD_END': 'CPU16_FOLD_DATA op=2',
                  'IGNORE_BOX': 'CPU16_FOLD_DATA op=3', 'NO_NV': 'CPU16_FOLD_FLAGS op=5',
                  'SWAP_ORDER': 'CPU16_FOLD_FLAGS op=6'},
    'program-stencil-4': {'BAD_NEIGHBOR': 'CPU16_STENCIL_WORD', 'HIDE_NV': 'CPU16_STENCIL_FLAGS'},
    'fold-uvm': {'UVM_BAD_INDEX': 'CPU16_FOLD_UVM_RESULT'},
}


def require(ok, why):
    if not ok:
        raise ValueError(why)


def designs():
    for v, lanes, banks in SHAPES:
        yield (f'folds-{v}', 'cpu16_reductions_tb', 'rtl.f', 'verification/reductions/tests.mk',
               set(mutate.SOURCES), {f'-GVLEN={v}', f'-GLANES={lanes}', f'-GWRITE_BANKS={banks}'}, (42,))
    for w in (4, 6):
        yield (f'program-stencil-{w}', 'cpu16_stencil_tb', 'ooo.f', 'verification/programs/tests.mk',
               {'tb/cpu16_stencil_tb.sv', 'tb/cpu16_program.svh'}, {f'-GWIDTH={w}'}, (1, 42))
    yield ('fold-uvm', 'cpu16_fold_uvm_top', 'uvm.f', 'verification/reductions/uvm.mk',
           {'verification/reductions/cpu16_fold_uvm.sv'}, {'--coverage-user', '+define+UVM_NO_DPI'}, (1, 42))


def files(filelist, recipe, extra):
    return {filelist, *(STAGE/filelist).read_text().splitlines(), *extra} - {recipe}


def inputs():
    names = {'verification/reductions/run.py', 'verification/reductions/mutate.py'}
    for _, _, filelist, recipe, extra, _, _ in designs():
        names |= files(filelist, recipe, extra) | {recipe}
    return {'cores/cpu16/'+name: hashlib.sha256((STAGE/name).read_bytes()).hexdigest()
            for name in sorted(names)}


def native(path):
    hits = {}
    prefix = 'cpu16_fold_uvm::fold_scoreboard::crossed.fold_cross.'
    for line in path.read_text().splitlines():
        if '\x01t\x02covergroup' not in line or prefix not in line:
            continue
        name, value = line.split('\x01h\x02')[-1].rsplit("' ", 1)
        key = name.removeprefix(prefix)
        require(key not in hits, 'Repeated UVM bin')
        hits[key] = int(value)
    return hits


def collect():
    runs, coverage = {}, {}
    for name, top, filelist, recipe, extra, opts, seeds in designs():
        folder = OBJ/name
        manifest = (folder/f'V{top}__verFiles.dat').read_text().splitlines()
        command = set(next(l[3:-1].split() for l in manifest if l.startswith('C "')))
        require({'--timing', '--assert', top, filelist} | opts <= command and
                '-DSYNTHESIS' not in command, f'Wrong build {name}')
        stamps = {}
        for line in manifest:
            if line.startswith('S '):
                row = line.split(maxsplit=7)
                stamps[line.split('"')[-2]] = int(row[1]), int(row[5])*10**9 + int(row[6])
        for path in files(filelist, recipe, extra):
            s = (STAGE/path).stat()
            require(stamps.get(path) == (s.st_size, s.st_mtime_ns), f'Rebuild {name} for {path}')
        built = (folder/'sim').stat().st_mtime_ns
        require(built >= (STAGE/recipe).stat().st_mtime_ns, f'Obsolete recipe {name}')
        for seed in seeds:
            key = f'{name}/s{seed}'
            path = folder/f'seed-{seed}.log'
            require(path.stat().st_mtime_ns >= built, f'Rerun {key}')
            log = path.read_text()
            require(log.count('Verilog $finish') == 1 and '%Error' not in log and '%Fatal' not in log,
                    f'Incomplete run {key}')
            runs[key] = [line for line in log.splitlines() if line.startswith('CPU16_')]
            if name == 'fold-uvm':
                cov = path.with_suffix('.dat')
                require(cov.stat().st_mtime_ns >= built, 'Stale UVM coverage')
                coverage[key] = native(cov)
                runs[key] += re.findall(r'^UVM_(?:ERROR|FATAL)\s*:\s*\d+ *$', log, re.M)
    return runs, coverage


def groups():
    for count in (8, 16):
        for bits in (8, 16, 32, 64):
            for op in range(9 if bits >= 32 else 3):
                for mode in range(5 if op >= 5 else 1):
                    for dest in range(2 if 1 <= op <= 4 else 3):
                        yield count, bits, op, mode, dest


def check_unit(runs, cells):
    for v, lanes, banks in SHAPES:
        lines = runs[f'folds-{v}/s42']
        require(len(lines) == 313, 'Reduction inventory')
        for line, (count, bits, op, mode, dest) in zip(lines[:-1], groups(), strict=True):
            key = f'vlmax{count}/e{bits}/{OPS[op]}/rm{mode}/dest{dest}'
            prefix = f'CPU16_FOLD_CELL max={count} sew={bits} op={op} rm={mode} dest={dest} hits='
            require(line == prefix + 'f'*25, f'Incomplete cross {key}')
            cells[key] = cells.get(key, 0) + 100
        require(lines[-1] == f'CPU16_FOLD_PASS vlen={v} lanes={lanes} banks={banks} seed=42 '
                'groups=312 trials=31200 traps=2800 reserved=32 flagged=5819 nv=3557 nx=2747 '
                'of=709 masked=4800 digest=b705aa4a36ab1c15', 'Reduction signature or counts')


def check_programs(runs, cells):
    digests = {1: ('e0cf2da8f5dcbc67', 'f62b1dc79344e95d'),
               42: ('f0592106f7b4bc67', '2bdf5132090ce95d')}
    for w in (4, 6):
        for seed in (1, 42):
            lines = runs[f'program-stencil-{w}/s{seed}']
            require(len(lines) == 3 and lines[-1] == f'CPU16_STENCIL_PASS width={w} seed={seed}',
                    'Stencil inventory')
            for i, bits in enumerate((32, 64)):
                prefix = (f'CPU16_STENCIL_CELL width={w} seed={seed} bits={bits} blocks={3+2*i} '
                          f'stores=23 reductions={15+8*i} flags=17 records={89+36*i}')
                match = re.fullmatch(prefix + r' stalls=(\d+) cycles=(\d+) digest=' + digests[seed][i], lines[i])
                require(match and 0 < int(match[1]) < int(match[2]) <= 100000, 'Stencil data or progress')
                cells[f'stencil/w{w}/s{seed}/e{bits}'] = 1


def uvm_bins():
    return {f'<kinds[{op}],sizes[{d}],policies[{m}],lengths[{j}]>': 1
            for op in range(9) for d in range(2) for m in range(4) for j in range(4)}


def check_uvm(runs, coverage, cells):
    require(set(coverage) == {'fold-uvm/s1', 'fold-uvm/s42'}, 'UVM inventory')
    for key, hits in coverage.items():
        seed = key.split('/s')[1]
        lines = runs[key]
        require(len(lines) == 3 and re.fullmatch(
            rf'CPU16_FOLD_UVM_PASS seed={seed} trials=288 commands=2592 stores=1152 '
            r'stalls=[1-9]\d* stale=[1-9]\d*', lines[0]), 'UVM progress')
        for kind, line in zip(('ERROR', 'FATAL'), lines[1:], strict=True):
            require(re.fullmatch(rf'UVM_{kind}\s*:\s*0 *', line), 'UVM diagnostics')
        require(hits == uvm_bins(), 'Incomplete native UVM cross')
        cells[key] = len(hits)


def decode(runs, coverage):
    require(set(runs) == {f'{name}/s{seed}' for name, *_, seeds in designs() for seed in seeds},
            'Run inventory')
    cells = {}
    check_unit(runs, cells)
    check_programs(runs, cells)
    check_uvm(runs, coverage, cells)
    return cells


def challenges(version):
    observed = {}
    for name in mutate.MUTANTS:
        result = json.loads((mutate.FOLDER/f'{name}.json').read_text())
        require(result['name'] == name and result['hashes'] == mutate.digest() and
                result['simulator'] == version, f'Expired mutation {name}')
        observed[name] = result['failure']
    for folder, checks in CONTROLS.items():
        for flag, expected in checks.items():
            observed[flag] = mutate.first_failure(
                [OBJ/folder/'sim', '+SEED=42', '+'+flag], STAGE, expected)
    return observed


def validate(record):
    require(record['source_hashes'] == inputs() and record['status'] == 'pass' and
            record['simulator'].startswith('Verilator 5.054 '), 'Stale reduction evidence')
    cells = decode(record['runs'], record['native'])
    require(record['cells'] == cells and record['defined'] == len(cells) and record['unhit'] == [],
            'Incorrect reduction coverage')
    expected = {name: values[-1] for name, values in mutate.MUTANTS.items()}
    for checks in CONTROLS.values():
        expected.update(checks)
    require(set(record['failures']) == set(expected), 'Control inventory')
    for key, marker in expected.items():
        line = record['failures'][key]
        require('%Fatal' in line and re.search(': ' + re.escape(marker) + r'( |$)', line),
                f'Wrong first failure {key}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'record', 'validate'))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--uvm-home', default=str(ROOT/'.tools/uvm'))
    parser.add_argument('--jobs', default=2, type=int)
    args = parser.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    if args.action == 'run':
        def build(recipe, *targets):
            subprocess.run(['make', '-f', f'verification/{recipe}.mk', f'JOBS={args.jobs}',
                            f'VERILATOR={args.verilator}', *targets], cwd=STAGE, check=True)
        for v, _, _ in SHAPES:
            build('reductions/tests', 'folds', f'VLEN={v}')
        for w in (4, 6):
            for seed in (1, 42):
                build('programs/tests', 'run', 'TEST=stencil', f'WIDTH={w}', f'SEED={seed}')
        build('reductions/uvm', 'folds-uvm', f'UVM_HOME={args.uvm_home}')
        mutate.run(args.verilator, args.jobs)
    if args.action == 'validate':
        record = json.loads(ARCHIVE.read_text())
    else:
        version = subprocess.check_output([args.verilator, '--version'], text=True).strip()
        runs, native_hits = collect()
        cells = decode(runs, native_hits)
        record = dict(status='pass', simulator=version, source_hashes=inputs(), runs=runs,
                      cells=cells, defined=len(cells), unhit=[], native=native_hits,
                      failures=challenges(version))
    validate(record)
    if args.action != 'validate':
        ARCHIVE.write_text(json.dumps(record, sort_keys=True, indent=2)+'\n')
    print('CPU16 reductions verified 62,400 trials, eight stencil runs, two UVM runs and 12 controls')


if __name__ == '__main__':
    main()

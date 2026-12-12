"""Compile from a detached CPU folder and check every native UVM contract."""
import argparse
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import advanced
import cpu13

ROOT = Path(__file__).resolve().parents[1]
BINS = (0, 121, 70, 80, 102, 30, 57, 95, 57, 57, 57, 95, 126, 134, 2434)
# Positive and intentional rejection counts per environment. A dropped test
# can otherwise be invisible if its bins are also hit by another sequence.
OUTCOMES = (None, (10, 2), (14, 2), (18, 2), (12, 3), (18, 2), (10, 3), (12, 2),
            (32, 2), (32, 2), (32, 2), (102, 4), (102, 5), (408, 20), (8, 3))
EARLY = {
    1: (dict(smoke=2, random=40, fault=16, reset=34, latency=4), {'duplicate_retirement': 'DUPLICATE_RETIRE'}),
    2: (dict(smoke=2, random=32, hazard=16, redirect=8, fault=20, reset=12, latency=4),
         {'fetch_identity': 'FETCH_OWNER'}),
    3: (dict(smoke=2, random=16, muldiv=12, compressed=34, cache=8, selfmod=8, fault=4, reset=5, latency=8),
         {'stale_refill': 'REFILL_OWNER'}),
    4: (dict(smoke=2, csr=37, pmp=4, interrupt=4, debug=4, reset=3),
         {'denied_store': 'DENIED_STORE', 'duplicate_mmio': 'MMIO_OWNER'}),
}


def module(filename):
    spec = importlib.util.spec_from_file_location('checker', ROOT / 'tools' / filename)
    checker = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(checker)
    return checker


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def contracts(n, whole):
    data, rows, checker = load_contracts(n, whole)
    check_plan(n, whole, rows)
    return data, rows, checker


def width_contracts():
    width = module('cpu14-inherited-width.py')
    data, original = width.load()
    rows = data['runs']
    check_plan(14, True, rows, width=True)
    return original, rows, width.ir


def check_plan(n, whole, rows, *, width=False):
    expected = (408, 22) if whole else OUTCOMES[n]
    if width:
        expected = (2, 2)
    plan = Counter((r.get('profile', 0), bool(r.get('fatal_id'))) for r in rows)
    if plan != {(k, negative): expected[negative]
                for k in range(4 if whole else 1) for negative in (False, True)}:
        raise ValueError(f'CPU{n} incomplete or unexpected UVM plan')
    names = {row['name'] for row in rows}
    if len(names) != len(rows) or not all(re.fullmatch(r'[a-zA-Z0-9_.-]+', name) for name in names):
        raise ValueError(f'CPU{n} invalid or duplicate result name')
    # Exclude only the output database path. Different filenames cannot turn
    # two copies of the same stimulus into independent tests.
    commands = {tuple(invocation(n, whole, row)[:-1]) for row in rows}
    if len(commands) != len(rows):
        raise ValueError(f'CPU{n} repeated UVM invocation')


def load_contracts(n, whole):
    core = f'cpu{n:02}'
    if whole:
        oracle = module('cpu14-inherited.py')
        data, original = oracle.manifest()
        rows = [r for r in data['runs'] + data['adapter_controls'] if r['tier'] == 'uvm']
        return original, rows, oracle
    if n in EARLY:
        scenarios, negatives = EARLY[n]
        rows = [dict(name=f'{test}-{seed}', tier='uvm', test=f'{core}_{test}_test', seed=seed, cases=scenarios[test])
                for test in scenarios for seed in (1, 42)]
        for fault, code in {'': 'DIFF', **negatives}.items():
            name = (fault + '_' if fault else '') + 'mutation'
            rows.append(dict(name=name, tier='uvm', seed=1, test=f'{core}_{name}_test',
                             fatal_id=f'{core.upper()}_{code}'))
        checker = advanced if n <= 2 else module('report-cached-results.py')
        return dict(cpu=n, tiers={'uvm': dict(marker=core.upper() + '_CHECKED')}), rows, checker
    filename = 'wave3-sources.json' if n == 14 else 'sources.json'
    data = json.loads((ROOT / 'cores' / core / 'verification' / filename).read_text())
    checker = module('cpu14-wave3.py') if n == 14 else (cpu13 if n == 13 else advanced)
    return data, [r for r in data['runs'] if r['tier'] == 'uvm'], checker


def validate(n, whole, checker, data, row, log, code):
    if whole:
        checker.validate_log(data, row, log, code, 1)
    elif n == 14:
        tier = data['tiers']['uvm']
        if not checker.accepted_exit(row, tier, code):
            raise ValueError(f"unexpected simulator exit {code}")
        checker.observations(log, row, tier)
    elif n in EARLY and row.get('fatal_id'):
        advanced.validate_log(data, row, log, code)
    elif n >= 5:
        checker.validate_log(data, row, log, code)
    elif n <= 2:
        counts = advanced.validate_log(data, row, log, code)
        cases = row['cases']
        epochs = cases * (2 if row['test'].endswith('_reset_test') else 1)
        if (counts.get('completed_cases') != cases or counts.get('reset_epochs') != epochs
                or counts.get('compared_retirements', 0) < cases):
            raise ValueError(f"{row['name']} incomplete architectural comparison")
        check_bus(n, log)
    else:
        scenario = row['name'].rsplit('-', 1)[0]
        result = checker.validate_uvm_positive(f'cpu{n:02}', scenario, log)['summary']
        epochs = row['cases'] * (2 if scenario == 'reset' else 1)
        if code or result['completed_cases'] != row['cases'] or result['epochs'] != epochs:
            raise ValueError(f"{row['name']} incomplete architectural comparison")


def check_bus(n, log):
    pattern = (r'accepted=(\d+) responded=(\d+) reset_canceled=(\d+)' if n == 1 else
               r'(instruction_monitor|data_monitor) accepted=(\d+) responded=(\d+) canceled=(\d+)')
    monitors = []
    tag = f'[CPU{n:02}_BUS_ACCOUNTED] '
    for line in log.splitlines():
        if line.startswith('UVM_INFO ') and tag in line:
            match = re.fullmatch(pattern, line.split(tag, 1)[1])
            if not match:
                raise ValueError(f'CPU{n} malformed bus observation')
            accepted, responded, canceled = map(int, match.groups()[-3:])
            if accepted != responded + canceled:
                raise ValueError(f'CPU{n} unaccounted bus request')
            monitors.append(match[1] if n == 2 else 'unified')
    if sorted(monitors) != (['unified'] if n == 1 else ['data_monitor', 'instruction_monitor']):
        raise ValueError(f'CPU{n} missing or repeated bus monitor')


def invocation(n, whole, row):
    args = ['./sim', *row.get('args', [])]
    if whole:
        args.append(f"+CPU14_PROFILE={row['profile']}")
    elif n == 14:
        args += [f"+SEED={row['seed']}", *row.get('arguments', [])]
    return [*args, '+UVM_TESTNAME=' + row.get('test', 'cpu14_qualification_test'),
            '+UVM_NO_RELNOTES', f"+verilator+seed+{row['seed']}",
            f"+verilator+coverage+file+results/{row['name']}.dat"]


def file_list(whole, width):
    if width:
        return 'width-uvm.f'
    return 'fullcore-uvm.f' if whole else 'uvm.f'


def inputs(stage, whole, *, width=False):
    filename = file_list(whole, width)
    sources = (stage / filename).read_text().splitlines()
    assets = [str(p.relative_to(stage)) for p in (stage / 'verification/vectors').rglob('*') if p.is_file()]
    headers = [str(p.relative_to(stage)) for folder in ('tb', 'rtl', 'verification/uvm')
               for p in (stage / folder).rglob('*.svh')]
    return {name: sha(stage / name) for name in sorted([filename, *sources, *assets, *headers])}


def simulate(n, whole, stage, work, jobs, workers, verilator, uvm, *, width=False):
    data, runs, checker = width_contracts() if width else contracts(n, whole)
    sources = inputs(stage, whole, width=width)
    filename = file_list(whole, width)
    if whole:
        top = 'cpu14_inherited_width_top' if width else 'cpu13_uvm_top'
    else:
        top = re.search(r'^UVM_TOP := (\w+)', (stage / 'tops.mk').read_text(), re.M)[1]
    for name in sources:
        source = stage / name
        if not source.resolve().is_relative_to(stage) or '..' in Path(name).parts:
            raise ValueError(f'input outside stage {source}')
        (work / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, work / name)
    results = work / 'results'
    results.mkdir()
    opt = '-O1' if (whole or n in (12, 13)) and not width else '-O0'
    # Release the elaborator's memory before compiling the generated model.
    command = [verilator, '--cc', '--exe', '--main', '--timing', '--assert', '--coverage-user',
               '--output-split-cfuncs', '500', '--output-groups', '32', '--output-groups-size', '8388608',
               '-j', str(jobs),
               '-Wno-fatal', '-Wno-lint', '-Wno-style', '-Wno-TIMESCALEMOD',
               '+define+CPU_STANDALONE', '+define+UVM_NO_DPI', '+incdir+' + str(uvm),
               str(uvm / 'uvm_pkg.sv'), '-f', filename, '--top-module', top, '--Mdir', 'obj_dir', '-o', 'sim']
    if whole or n in (12, 13):
        command += ['--unroll-count', '4' if whole else '8']
    with (work / 'compile.log').open('w') as stream:
        subprocess.run(command, cwd=work, stdout=stream, stderr=subprocess.STDOUT, check=True)
        build = ['make', '-C', 'obj_dir', '-f', f'V{top}.mk', '-j', str(jobs),
                 f'OPT_FAST={opt}', 'OPT_SLOW=-O0']
        subprocess.run(build, cwd=work, stdout=stream, stderr=subprocess.STDOUT, check=True)
    shutil.move(work / 'obj_dir/sim', work / 'sim')
    shutil.rmtree(work / 'obj_dir')
    return campaign(n, whole, work, workers, sources, top, data, runs, checker)


def campaign(n, whole, work, workers, sources, top, data, runs, checker):
    results = work / 'results'
    packages = {s for s in sources if s.endswith('_pkg.sv') and ('uvm/' in s or 'adapters/' in s)}

    def one(row):
        log, db = [results / (row['name'] + ext) for ext in ('.log', '.dat')]
        with log.open('w') as output:
            proc = subprocess.run(invocation(n, whole, row), cwd=work, stdout=output,
                                  stderr=subprocess.STDOUT, timeout=row.get('timeout_seconds', 1200))
        validate(n, whole, checker, data, row, log.read_text(), proc.returncode)
        expected = row.get('fatal_id')
        bins = {} if expected else advanced.functional_bins(db, packages)['ordinary']
        if expected:
            db.unlink(missing_ok=True)
        print('PASS', row['name'], flush=True)
        return row.get('profile', 0), bins, dict(name=row['name'], expected_fatal=expected,
                                                 exit_code=proc.returncode, log_sha256=sha(log),
                                                 coverage_sha256=None if expected else sha(db))

    with ThreadPoolExecutor(max_workers=workers) as pool:
        observations = list(pool.map(one, runs))
    report = dict(cpu=n, top=top, full_core=whole, sources=sources, binary_sha256=sha(work / 'sim'),
                  runs=[r for _, _, r in observations], bins=count_bins(n, whole, observations))
    if not whole:
        require_hits(n, report['bins'])
        save_report(work, report, len(runs))
    return report


def save_report(work, report, outcomes):
    (work / 'summary.json').write_text(json.dumps(report, indent=2) + '\n')
    count = sum(map(len, report['bins'].values()))
    print(f"PASS CPU{report['cpu']:02} {outcomes} outcomes, {count} ordinary bins")


def count_bins(n, whole, observations):
    totals = {k: {} for k in range(4 if whole else 1)}
    for profile, counts, row in observations:
        if row.get('expected_fatal') or row.get('fatal_id'):
            if counts:
                raise ValueError('Negative run contributed coverage')
            continue
        target = totals[profile]
        if not counts or (target and counts.keys() != target.keys()):
            raise ValueError(f'CPU{n} profile {profile} inconsistent bin inventory')
        for name, hits in counts.items():
            target[name] = target.get(name, 0) + hits
    for profile, counts in totals.items():
        if len(counts) != (144 if whole else BINS[n]):
            raise ValueError(f'CPU{n} profile {profile} coverage count mismatch')
    return totals


def require_hits(n, totals):
    for profile, counts in totals.items():
        missing = [name for name, hits in counts.items() if hits <= 0]
        if missing:
            raise ValueError(f'CPU{n} profile {profile} missed {missing}')


def fullcore_union(base, width):
    # Keep the original architectural test and external-input width test
    # independent. A renamed bin or a profile swap must never close a hole.
    combined = {}
    suffix = '::lane_cg.lane_length.<each_lane[5],compressed>'
    for k in range(4):
        first, second = base[k], width[k]
        if len(first) != 144 or first.keys() != second.keys():
            raise ValueError(f'CPU14 profile {k} width coverage inventory mismatch')
        witness = [v for name, v in second.items() if name.endswith(suffix)]
        if len(witness) != 1 or witness[0] <= 0:
            raise ValueError(f'CPU14 profile {k} lacks compressed lane-six retirement')
        combined[k] = {name: first[name] + second[name] for name in first}
    require_hits(14, combined)
    return combined


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu', type=int, required=True, choices=range(1, 15))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--workers', type=int, default=2)
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--uvm-home', type=Path, default=ROOT / '.tools/uvm')
    parser.add_argument('--full-core', action='store_true', help='CPU14 four-profile full-core UVM campaign')
    opts = parser.parse_args()
    if opts.full_core and opts.cpu != 14:
        parser.error('--full-core selects the additional CPU14 campaign')
    stage = ROOT / 'cores' / f'cpu{opts.cpu:02}'
    out = ROOT / 'build' / stage.name / 'isolated'
    out.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(dir=out, prefix='full-' if opts.full_core else 'native-'))
    print('Build logs and measurements in', work, flush=True)
    os.environ.setdefault('VERILATOR_SOLVER', 'z3 --in')
    settings = (opts.jobs, opts.workers, opts.verilator, opts.uvm_home.resolve() / 'src')
    base = simulate(opts.cpu, opts.full_core, stage, work, *settings)
    if opts.full_core:
        supplement = work / 'width'
        supplement.mkdir()
        width = simulate(14, True, stage, supplement, *settings, width=True)
        combined = fullcore_union(base['bins'], width['bins'])
        results = dict(cpu=14, architectural=base, width=width, bins=combined)
        save_report(work, results, len(base['runs']) + len(width['runs']))


if __name__ == '__main__':
    main()

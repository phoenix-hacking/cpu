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
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import advanced
import cpu13

ROOT = Path(__file__).resolve().parents[1]
BINS = (0, 121, 70, 80, 102, 30, 57, 95, 57, 57, 57, 95, 126, 134, 2434)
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
        return dict(cpu=n, tiers={'uvm': dict(marker=core.upper() + '_CHECKED')}), rows, advanced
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
    elif n >= 5 or row.get('fatal_id'):
        checker.validate_log(data, row, log, code)
    else:
        advanced.warnings(log)
        advanced.severity(log, 'ERROR', 0)
        advanced.severity(log, 'FATAL', 0)
        marker = rf'^UVM_INFO .*?\[CPU{n:02}_CHECKED\] completed_cases=([1-9]\d*)'
        if (code or re.search(r'^UVM_(ERROR|FATAL).*?\[|%Error:|%Fatal:', log, re.M)
                or re.findall(marker, log, re.M) != [str(row['cases'])]
                or not re.search(r'compared_(?:events|retirements)=[1-9]', log)):
            raise ValueError(f"{row['name']} incomplete or ambiguous architectural comparison")


def invocation(n, whole, row):
    args = ['./sim', *row.get('args', [])]
    if whole:
        args.append(f"+CPU14_PROFILE={row['profile']}")
    elif n == 14:
        args += [f"+SEED={row['seed']}", *row.get('arguments', [])]
    return [*args, '+UVM_TESTNAME=' + row.get('test', 'cpu14_qualification_test'),
            '+UVM_NO_RELNOTES', f"+verilator+seed+{row['seed']}",
            f"+verilator+coverage+file+results/{row['name']}.dat"]


def inputs(stage, whole):
    filename = 'fullcore-uvm.f' if whole else 'uvm.f'
    sources = (stage / filename).read_text().splitlines()
    assets = [str(p.relative_to(stage)) for p in (stage / 'verification/vectors').rglob('*') if p.is_file()]
    headers = [str(p.relative_to(stage)) for folder in ('tb', 'rtl', 'verification/uvm')
               for p in (stage / folder).rglob('*.svh')]
    return {name: sha(stage / name) for name in sorted([filename, *sources, *assets, *headers])}


def simulate(n, whole, stage, work, jobs, workers, verilator, uvm):
    data, runs, checker = contracts(n, whole)
    sources = inputs(stage, whole)
    filename = 'fullcore-uvm.f' if whole else 'uvm.f'
    top = 'cpu13_uvm_top' if whole else re.search(
        r'^UVM_TOP := (\w+)', (stage / 'tops.mk').read_text(), re.M)[1]
    for name in sources:
        source = stage / name
        if not source.resolve().is_relative_to(stage) or '..' in Path(name).parts:
            raise ValueError(f'input outside stage {source}')
        (work / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, work / name)
    results = work / 'results'
    results.mkdir()
    command = [verilator, '--binary', '--timing', '--assert', '--coverage-user',
               '--output-split-cfuncs', '500', '--output-groups', '32', '--output-groups-size', '8388608',
               '-j', str(jobs), '-MAKEFLAGS', ('OPT_FAST=-O1 OPT_SLOW=-O0' if whole or n == 13 else 'OPT_FAST=-O0 OPT_SLOW=-O0'),
               '-Wno-fatal', '-Wno-lint', '-Wno-style', '-Wno-TIMESCALEMOD',
               '+define+CPU_STANDALONE', '+define+UVM_NO_DPI', '+incdir+' + str(uvm),
               str(uvm / 'uvm_pkg.sv'), '-f', filename, '--top-module', top, '--Mdir', 'obj_dir', '-o', 'sim']
    if whole or n == 13:
        command += ['--unroll-count', '4' if whole else '16']
    with (work / 'compile.log').open('w') as stream:
        subprocess.run(command, cwd=work, stdout=stream, stderr=subprocess.STDOUT, check=True)
    shutil.move(work / 'obj_dir/sim', work / 'sim')
    shutil.rmtree(work / 'obj_dir')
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
                                                 log_sha256=sha(log), coverage_sha256=None if expected else sha(db))

    with ThreadPoolExecutor(max_workers=workers) as pool:
        observations = list(pool.map(one, runs))
    totals = aggregate(n, whole, observations)
    report = dict(cpu=n, top=top, sources=sources, binary_sha256=sha(work / 'sim'),
                  runs=[r for _, _, r in observations], bins=totals)
    (work / 'summary.json').write_text(json.dumps(report, indent=2) + '\n')
    print(f'PASS CPU{n:02} {len(runs)} outcomes, {sum(map(len, totals.values()))} ordinary bins')


def aggregate(n, whole, observations):
    totals = {k: {} for k in range(4 if whole else 1)}
    for profile, counts, _ in observations:
        target = totals[profile]
        for name, hits in counts.items():
            target[name] = target.get(name, 0) + hits
    for profile, counts in totals.items():
        if len(counts) != (144 if whole else BINS[n]) or not all(counts.values()):
            raise ValueError(f'CPU{n} profile {profile} coverage count or hit mismatch')
    return totals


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
    simulate(opts.cpu, opts.full_core, stage, work, opts.jobs, opts.workers,
             opts.verilator, opts.uvm_home.resolve() / 'src')


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Preserve and recheck CPU6's positive UVM campaign and required negatives.

The declared native UVM plan is unchanged. Every positive log and coverage
file and every expected-failure log is retained. Rechecking requires no
simulator or solver, but validates the current source/plan identities and
reruns the original log and coverage validators.
"""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
STAGE = ROOT / 'cores/cpu06'
OUTPUT = STAGE / 'verification/backlog/uvm'


def module(name):
    spec = importlib.util.spec_from_file_location('cpu06_backlog_' + name.replace('-', '_'),
                                                 ROOT / 'tools' / (name + '.py'))
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


runner = module('standalone-uvm')


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inputs():
    values = {f'cores/cpu06/{path}': digest for path, digest in runner.inputs(STAGE, False).items()}
    for filename in ('cpu06-backlog-uvm.py', 'standalone-uvm.py', 'advanced.py', 'evidence.py', 'cpu13.py', 'cpu04-07-test-integration.py'):
        path = ROOT / 'tools' / filename
        values[path.relative_to(ROOT).as_posix()] = sha(path)
    values['cores/cpu06/verification/sources.json'] = sha(STAGE / 'verification/sources.json')
    values['cores/cpu06/tops.mk'] = sha(STAGE / 'tops.mk')
    return dict(sorted(values.items()))


def check():
    report = json.loads((OUTPUT / 'results.json').read_text())
    summary = json.loads((OUTPUT / 'summary.json').read_text())
    data, plan, checker = runner.contracts(6, False)
    selected = re.findall(r'^UVM_TOP\s*:=\s*([A-Za-z_][A-Za-z0-9_]*)\s*$',
                          (STAGE / 'tops.mk').read_text(), re.M)
    if len(selected) != 1 or report.get('cpu') != 6 or summary.get('cpu') != 6 or \
            summary.get('top') != selected[0] or summary.get('full_core') is not False:
        raise ValueError('CPU6 UVM CPU/top/mode identity changed')
    binary_hashes = [value.get('binary_sha256') for value in (report, summary)]
    if any(not isinstance(value, str) or re.fullmatch(r'[0-9a-f]{64}', value) is None
           for value in binary_hashes) or binary_hashes[0] != binary_hashes[1]:
        raise ValueError('CPU6 UVM executable identity changed')
    if report['source_hashes'] != inputs() or summary['sources'] != runner.inputs(STAGE, False):
        raise ValueError('CPU6 native UVM evidence is stale for current inputs')
    if report['plan'] != plan or [r['name'] for r in summary['runs']] != [r['name'] for r in plan]:
        raise ValueError('CPU6 native UVM plan changed, missing or duplicated')
    if sha(OUTPUT / 'summary.json') != report['summary_sha256'] or \
            sha(OUTPUT / 'compile.log') != report['compile_log_sha256']:
        raise ValueError('CPU6 UVM manifest/build log changed')
    packages = {name for name in summary['sources'] if name.endswith('_pkg.sv') and 'uvm/' in name}
    observations, cells = [], {}
    for planned, observed in zip(plan, summary['runs']):
        name = observed['name']
        log, db = OUTPUT / (name + '.log'), OUTPUT / (name + '.dat')
        if sha(log) != observed['log_sha256'] or observed['expected_fatal'] != planned.get('fatal_id'):
            raise ValueError('CPU6 UVM log fingerprint or expected outcome changed')
        runner.validate(6, False, checker, data, planned, log.read_text(), observed['exit_code'])
        if observed['expected_fatal']:
            if observed['coverage_sha256'] is not None or db.exists():
                raise ValueError('negative UVM run contributed coverage')
            bins = {}
            cells['negative/' + observed['expected_fatal']] = 1
        else:
            if sha(db) != observed['coverage_sha256']:
                raise ValueError('positive UVM coverage fingerprint changed')
            bins = runner.advanced.functional_bins(db, packages)['ordinary']
        observations.append((0, bins, observed))
    totals = runner.count_bins(6, False, observations)
    runner.require_hits(6, totals)
    if {str(k): v for k, v in totals.items()} != summary['bins']:
        raise ValueError('aggregate UVM bins differ from raw positive coverage')
    expected = {'negative/CPU06_DIRTY_VALUE': 1, 'negative/CPU06_PERMISSION': 1,
                'negative/CPU06_PROTOCOL': 1}
    if cells != expected or report['cells'] != expected or report['defined'] != 3 or \
            report['unhit'] or report['status'] != 'pass':
        raise ValueError('required checker-negative cells are incomplete')
    if len(observations) != 13 or len(totals[0]) != 57:
        raise ValueError('native UVM positive/negative campaign is incomplete')
    print('PASS CPU06 UVM backlog: 10 positives, 3 exact checker rejections, 57/57 positive-only bins')
    return report


def bind(report):
    path = STAGE / 'verification/requirements.json'
    ledger = json.loads(path.read_text())
    row = next(row for row in ledger['requirements'] if row['id'] == 'CPU06-G003')
    target = 'cores/cpu06/verification/backlog/uvm/results.json'
    row['status'], row['open'] = 'checked', []
    row['evidence'] = [dict(kind='assertion', path=target,
        detail='Current standalone native UVM suite: 10 successful controls and exact CPU06_DIRTY_VALUE, '
               'CPU06_PERMISSION and CPU06_PROTOCOL rejections. Every log and all positive coverage files '
               'are retained; negative runs contribute no coverage. Revalidate with '
               'python3 tools/cpu06-backlog-uvm.py check.')]
    row['interaction_evidence'] = [dict(interaction=interaction, path=target,
        required_cells=sorted(report['cells']), hit_cells=sorted(report['cells']))
        for interaction in row['required_interactions']]
    path.write_text(json.dumps(ledger, indent=2) + '\n')


def run(verilator, jobs):
    OUTPUT.mkdir(parents=True, exist_ok=True)
    build_root = ROOT / 'build/cpu06/backlog'
    build_root.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix='native-uvm-', dir=build_root))
    before = inputs()
    os.environ.setdefault('VERILATOR_SOLVER', 'z3 --in')
    # The pinned Verilator wheel's coroutine runtime needs a C++20 compiler.
    os.environ['CXXFLAGS'] = os.environ.get('CXXFLAGS', '') + ' -std=c++20'
    summary = runner.simulate(6, False, STAGE, work, jobs, 2, verilator,
                              (ROOT / '.tools/uvm/src').resolve())
    if inputs() != before:
        raise ValueError('CPU6 UVM inputs changed while running')
    for path in [work / 'compile.log', work / 'summary.json', *(work / 'results').iterdir()]:
        if path.is_file() and path.suffix in ('.log', '.dat', '.json'):
            shutil.copyfile(path, OUTPUT / path.name)
    _, plan, _ = runner.contracts(6, False)
    report = dict(schema_version=1, cpu=6, status='pass', evidence_type='checked_checker_rejections',
                  verification_closure='not_claimed', source_hashes=before, plan=plan,
                  tool_version=subprocess.check_output([verilator, '--version'], text=True).strip(),
                  summary_sha256=sha(OUTPUT / 'summary.json'),
                  compile_log_sha256=sha(OUTPUT / 'compile.log'), binary_sha256=summary['binary_sha256'],
                  command='python3 tools/cpu06-backlog-uvm.py run',
                  cells={'negative/CPU06_DIRTY_VALUE': 1, 'negative/CPU06_PERMISSION': 1,
                         'negative/CPU06_PROTOCOL': 1}, defined=3, unhit=[])
    (OUTPUT / 'results.json').write_text(json.dumps(report, indent=2, sort_keys=True) + '\n')
    check()
    bind(report)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'check'))
    parser.add_argument('--verilator', default=str(ROOT / '.tools/python/verilator/bin/verilator'))
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if args.action == 'run':
        run(args.verilator, args.jobs)
    else:
        check()


if __name__ == '__main__':
    main()

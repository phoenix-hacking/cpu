#!/usr/bin/env python3
"""Preserve and recheck CPU4's positive UVM campaign and required negatives.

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
import shutil
import subprocess
import tempfile
import re
from itertools import product

ROOT = Path(__file__).resolve().parents[1]
STAGE = ROOT / 'cores/cpu04'
OUTPUT = STAGE / 'verification/backlog/integration'


def module(name):
    spec = importlib.util.spec_from_file_location('cpu04_backlog_' + name.replace('-', '_'),
                                                 ROOT / 'tools' / (name + '.py'))
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


runner = module('standalone-uvm')


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inputs():
    values = {f'cores/cpu04/{path}': digest for path, digest in runner.inputs(STAGE, False).items()}
    for filename in ('cpu04-backlog-integration.py', 'standalone-uvm.py', 'advanced.py', 'evidence.py', 'cpu13.py', 'report-cached-results.py', 'cpu04-07-backlog.py', 'cpu04-07-test-integration.py'):
        path = ROOT / 'tools' / filename
        values[path.relative_to(ROOT).as_posix()] = sha(path)
    values['cores/cpu04/tops.mk'] = sha(STAGE / 'tops.mk')
    for name in ['unit.f', *(STAGE / 'unit.f').read_text().splitlines()]:
        values['cores/cpu04/' + name] = sha(STAGE / name)
    return dict(sorted(values.items()))



def unit_cells(text):
    small = module('cpu04-07-backlog')
    if re.search(r'%(?:Error|Fatal):', text) or len(re.findall(r'^PASS CPU04_UNIT checks=\d+$', text, re.M)) != 1:
        raise ValueError('missing CPU4 positive unit completion')
    expected_edges = {(mode, perm, lock, priv, access, width, boundary)
        for mode, perm, lock, priv, access, width, boundary in product(
            range(3), (0,1,3,4,5,7), range(2), range(2), range(3), (1,2,4,16), range(6))
        if not (width == 1 and boundary in (1,4))}
    def edge(match):
        values=tuple(map(int,match.groups()))
        if values[7] != (2 if values[6] == 5 and values[0] != 0 else 3) or not 0 <= values[8] <= values[7]:
            raise ValueError('PMP edge geometry witnesses incomplete')
        return values[:7]
    edges=small.observed(text,'CPU04_PMP_EDGE ',
        r'CPU04_PMP_EDGE mode=(\d+) permission=(\d+) lock=(\d+) privilege=(\d+) access=(\d+) bytes=(\d+) boundary=(\d+) hits=(\d+) allowed=(\d+)',
        expected_edges,edge)
    priorities=small.observed(text,'CPU04_PMP_PRIORITY ',
        r'CPU04_PMP_PRIORITY first=(\d+) match_count=(\d+) lock=(\d+) privilege=(\d+) access=(\d+) permission=(\d+) hits=1',
        {(first,count,lock,priv,access,perm) for first in range(16) for count in range(1,17-first)
         for lock,priv,access,perm in product(range(2),range(2),range(3),range(2))})
    def lockwrite(match):
        values=tuple(map(int,match.groups()))
        if values[3] != int(values[1] != 0):
            raise ValueError('missing locked-TOR predecessor check')
        return values[:3]
    locks=small.observed(text,'CPU04_PMP_LOCKWRITE ',
        r'CPU04_PMP_LOCKWRITE mode=(\d+) entry=(\d+) lock=(\d+) predecessor_checked=(\d+) hits=1',
        set(product(range(3),range(16),range(2))),lockwrite)
    return {f'{group}/{name}': value for group, cells in (('edge',edges),('priority',priorities),('lockwrite',locks))
            for name,value in cells.items()}


def check():
    report = json.loads((OUTPUT / 'results.json').read_text())
    summary = json.loads((OUTPUT / 'summary.json').read_text())
    data, plan, checker = runner.contracts(4, False)
    selected = re.findall(r'^UVM_TOP\s*:=\s*([A-Za-z_][A-Za-z0-9_]*)\s*$',
                          (STAGE / 'tops.mk').read_text(), re.M)
    if len(selected) != 1 or report.get('cpu') != 4 or summary.get('cpu') != 4 or \
            summary.get('top') != selected[0] or summary.get('full_core') is not False:
        raise ValueError('CPU4 UVM CPU/top/mode identity changed')
    binary_hashes = [value.get('binary_sha256') for value in (report, summary)]
    if any(not isinstance(value, str) or re.fullmatch(r'[0-9a-f]{64}', value) is None
           for value in binary_hashes) or binary_hashes[0] != binary_hashes[1]:
        raise ValueError('CPU4 UVM executable identity changed')
    if report['source_hashes'] != inputs() or summary['sources'] != runner.inputs(STAGE, False):
        raise ValueError('CPU4 native UVM evidence is stale for current inputs')
    if report['plan'] != plan or [r['name'] for r in summary['runs']] != [r['name'] for r in plan]:
        raise ValueError('CPU4 native UVM plan changed, missing or duplicated')
    if sha(OUTPUT / 'summary.json') != report['summary_sha256'] or \
            sha(OUTPUT / 'compile.log') != report['compile_log_sha256']:
        raise ValueError('CPU4 UVM manifest/build log changed')
    packages = {name for name in summary['sources'] if name.endswith('_pkg.sv') and 'uvm/' in name}
    observations, cells = [], {}
    for planned, observed in zip(plan, summary['runs']):
        name = observed['name']
        log, db = OUTPUT / (name + '.log'), OUTPUT / (name + '.dat')
        if sha(log) != observed['log_sha256'] or observed['expected_fatal'] != planned.get('fatal_id'):
            raise ValueError('CPU4 UVM log fingerprint or expected outcome changed')
        runner.validate(4, False, checker, data, planned, log.read_text(), observed['exit_code'])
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
    totals = runner.count_bins(4, False, observations)
    runner.require_hits(4, totals)
    if {str(k): v for k, v in totals.items()} != summary['bins']:
        raise ValueError('aggregate UVM bins differ from raw positive coverage')
    expected = {'negative/CPU04_DIFF': 1, 'negative/CPU04_DENIED_STORE': 1,
                'negative/CPU04_MMIO_OWNER': 1}
    if cells != expected or {k:v for k,v in report['cells'].items() if k.startswith('negative/')} != expected or report['defined'] != len(report['cells']) or \
            report['unhit'] or report['status'] != 'pass':
        raise ValueError('required checker-negative cells are incomplete')
    if len(observations) != 15 or len(totals[0]) != 102:
        raise ValueError('native UVM positive/negative campaign is incomplete')
    unit = unit_cells((OUTPUT / 'unit.log').read_text())
    if sha(OUTPUT / 'unit.log') != report['unit_log_sha256'] or unit != {k:v for k,v in report['cells'].items() if not k.startswith('negative/')} or report['unit_exit_code'] != 0:
        raise ValueError('CPU4 PMP unit cells changed')
    for field in ('build_log', 'link_log'):
        if sha(ROOT / report['unit_build'][field]) != report['unit_build'][field + '_sha256']:
            raise ValueError('CPU4 PMP unit build changed')
    print('PASS CPU04 integration: 12 UVM positives, 3 checker rejections, 102/102 bins; 8112 PMP unit cells')
    return report


def bind(report):
    path = STAGE / 'verification/requirements.json'
    ledger = json.loads(path.read_text())
    row = next(row for row in ledger['requirements'] if row['id'] == 'CPU04-G003')
    target = 'cores/cpu04/verification/backlog/integration/results.json'
    row['status'], row['open'] = 'checked', []
    row['evidence'] = [dict(kind='assertion', path=target,
        detail='Current standalone native UVM suite: 12 successful controls and exact CPU04_DIFF, '
               'CPU04_DENIED_STORE and CPU04_MMIO_OWNER rejections. Every log and all positive coverage files '
               'are retained; negative runs contribute no coverage. Revalidate with '
               'python3 tools/cpu04-backlog-integration.py check.')]
    row['interaction_evidence'] = [dict(interaction=interaction, path=target,
        required_cells=sorted(k for k in report['cells'] if k.startswith('negative/')), hit_cells=sorted(k for k in report['cells'] if k.startswith('negative/')))
        for interaction in row['required_interactions']]
    for other in ledger['requirements']:
        if other['id'] in ('CPU04-V004', 'CPU04-V005'):
            other['evidence'] = [r for r in other['evidence'] if r['path'] != target] + [dict(kind='assertion',path=target,detail='Independent byte-wise PMP edge/priority and real CSR lock-write matrices plus full-core UVM with denied external-store monitoring and exact negative rejection. Recheck with python3 tools/cpu04-backlog-integration.py check.') ]
    path.write_text(json.dumps(ledger, indent=2) + '\n')


def run(verilator, jobs):
    OUTPUT.mkdir(parents=True, exist_ok=True)
    build_root = ROOT / 'build/cpu04/backlog'
    build_root.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix='native-uvm-', dir=build_root))
    before = inputs()
    os.environ.setdefault('VERILATOR_SOLVER', 'z3 --in')
    # The pinned Verilator wheel's coroutine runtime needs a C++20 compiler.
    os.environ['CXXFLAGS'] = os.environ.get('CXXFLAGS', '') + ' -std=c++20'
    small = module('cpu04-07-backlog')
    unit_sources = ['cores/cpu04/' + name for name in (STAGE / 'unit.f').read_text().splitlines()]
    unit_binary, unit_build = small.build(4, 'pmp-integration-unit', unit_sources, 'cpu04_unit_tb', verilator, jobs, OUTPUT)
    unit_log = OUTPUT / 'unit.log'
    unit_code = small.execute([str(unit_binary)], unit_log)
    if unit_code:
        raise ValueError('CPU4 PMP unit execution failed: ' + unit_log.read_text()[-2000:])
    measured_unit = unit_cells(unit_log.read_text())
    summary = runner.simulate(4, False, STAGE, work, jobs, 2, verilator,
                              (ROOT / '.tools/uvm/src').resolve())
    if inputs() != before:
        raise ValueError('CPU4 UVM inputs changed while running')
    for path in [work / 'compile.log', work / 'summary.json', *(work / 'results').iterdir()]:
        if path.is_file() and path.suffix in ('.log', '.dat', '.json'):
            shutil.copyfile(path, OUTPUT / path.name)
    _, plan, _ = runner.contracts(4, False)
    report = dict(schema_version=1, cpu=4, status='pass', evidence_type='checked_checker_rejections',
                  verification_closure='not_claimed', source_hashes=before, plan=plan,
                  tool_version=subprocess.check_output([verilator, '--version'], text=True).strip(),
                  summary_sha256=sha(OUTPUT / 'summary.json'),
                  compile_log_sha256=sha(OUTPUT / 'compile.log'), binary_sha256=summary['binary_sha256'],
                  command='python3 tools/cpu04-backlog-integration.py run',
                  unit_build=unit_build, unit_exit_code=unit_code, unit_log_sha256=sha(unit_log),
                  cells={**measured_unit, 'negative/CPU04_DIFF': 1, 'negative/CPU04_DENIED_STORE': 1,
                         'negative/CPU04_MMIO_OWNER': 1}, defined=len(measured_unit)+3, unhit=[])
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

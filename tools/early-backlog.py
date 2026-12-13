#!/usr/bin/env python3
"""Check the named CPU1-10 backlog batch without implying full qualification.

Every stage archive is reparsed against current source fingerprints, then the
newly closed ledger rows are validated by the existing strict requirement gate.
No simulators, build directories, or solver installations are required to check.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / 'verification/backlog'
BASELINE = '6ff737c3bf7b84a6ea20de83e1b656c65f798bfd'
BEFORE = {1: 14, 2: 18, 3: 18, 4: 19, 5: 27, 6: 20, 7: 20, 8: 19, 9: 20, 10: 20}
CLOSED = {
    1: ['CPU01-V007', 'CPU01-V008', 'CPU01-V011'],
    2: ['CPU02-V002'],
    3: ['CPU03-V001', 'CPU03-V002', 'CPU03-V003'],
    4: ['CPU04-V004', 'CPU04-V005', 'CPU04-G003'],
    5: ['CPU05-V004'],
    6: ['CPU06-G003'],
    7: ['CPU07-V007'],
    8: ['CPU08-V003'],
    9: ['CPU09-V003', 'CPU09-G003'],
    10: ['CPU10-G003'],
}
REFRESHED = {8: ['CPU08-G003']}


def commands():
    checks = [[f'cores/cpu{cpu:02}/verification/backlog/run.py', 'check'] for cpu in (1, 2, 3)]
    checks += [['tools/cpu04-07-backlog.py', 'check', '--cpu', str(cpu)] for cpu in (4, 5, 6, 7)]
    checks += [[name, 'check'] for name in ('tools/cpu04-backlog-integration.py',
                                         'tools/cpu06-backlog-uvm.py',
                                         'tools/cpu07-backlog-uvm.py',
                                         'tools/cpu08-10-backlog.py')]
    checks += [[f'cores/cpu{cpu:02}/verification/backlog/test_archive.py'] for cpu in (1, 3)]
    checks += [['cores/cpu02/verification/backlog/test_evidence.py'],
               ['tools/cpu04-07-backlog.py', 'self-test'],
               ['tools/cpu04-07-test-integration.py'],
               ['tools/cpu08-10-test-backlog.py']]
    return checks


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def snapshot():
    spec = importlib.util.spec_from_file_location('early_backlog_audit', ROOT / 'tools/coverage-audit.py')
    audit = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(audit)
    stages = []
    bound = {Path(__file__).resolve(), ROOT / 'tools/coverage-audit.py'}
    bound.update(ROOT / command[0] for command in commands())
    for cpu in range(1, 11):
        path = ROOT / f'cores/cpu{cpu:02}/verification/requirements.json'
        ledger = json.loads(path.read_text())
        rows = {row['id']: row for row in ledger['requirements']}
        result = audit.audit(cpu, False)
        for name in CLOSED[cpu] + REFRESHED.get(cpu, []):
            row = rows[name]
            if row['status'] != 'checked':
                raise ValueError(f'{name} is not checked')
            audit.validate_checked(row, cpu)
        expected_open = BEFORE[cpu] - len(CLOSED[cpu])
        if result['open'] != expected_open:
            raise ValueError(f'CPU{cpu} ledger changed beyond this batch: expected {expected_open} opens, got {result["open"]}')
        stages.append(dict(cpu=cpu, before_open=BEFORE[cpu], after_open=result['open'],
                           newly_checked=CLOSED[cpu], refreshed=REFRESHED.get(cpu, [])))
        bound.add(path)
        bound.add(ROOT / f'cores/cpu{cpu:02}/verification/backlog/results.json')
    bound.update(ROOT / name for name in (
        'cores/cpu04/verification/backlog/integration/results.json',
        'cores/cpu06/verification/backlog/uvm/results.json',
        'cores/cpu07/verification/backlog/uvm/results.json'))
    return dict(schema_version=1, date='2026-12-13', baseline_commit=BASELINE,
                status='pass', verification_closure='not_claimed',
                before_open=sum(BEFORE.values()), after_open=sum(s['after_open'] for s in stages),
                newly_checked=sum(len(v) for v in CLOSED.values()), stages=stages,
                commands=[['python3', *command] for command in commands()],
                inputs_sha256={p.relative_to(ROOT).as_posix(): sha(p) for p in sorted(bound)},
                scope='The 17 newly checked rows and refreshed CPU08-G003 only. Remaining rows, '
                      'full-stage qualification, sequential formal closure, ISA certification, '
                      'and physical implementation are not discharged by this batch.')


def execute_checks():
    logs = []
    for command in commands():
        proc = subprocess.run([sys.executable, *command], cwd=ROOT, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
        logs.append('COMMAND ' + json.dumps(['python3', *command]) + '\n' + proc.stdout)
        if proc.returncode:
            raise ValueError(f'archive check failed: {command}\n{proc.stdout}')
        print(proc.stdout.strip(), flush=True)
    return '\n'.join(logs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check', 'record'))
    args = parser.parse_args()
    try:
        logs = execute_checks()
        current = snapshot()
        report = OUTPUT / 'results.json'
        log_path = OUTPUT / 'checks.log'
        if args.action == 'record':
            OUTPUT.mkdir(parents=True, exist_ok=True)
            log_path.write_text(logs)
            current['checks_log_sha256'] = sha(log_path)
            report.write_text(json.dumps(current, indent=2, sort_keys=True) + '\n')
        else:
            saved = json.loads(report.read_text())
            expected_log = saved.pop('checks_log_sha256')
            if saved != current or sha(log_path) != expected_log:
                raise ValueError('aggregate batch record or retained validation log is stale')
        print(f"PASS CPU1-10 backlog batch: {current['newly_checked']} newly checked requirements; "
              f"open rows {current['before_open']} -> {current['after_open']}; full closure not claimed")
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        raise SystemExit(f'FAIL CPU1-10 backlog: {error}') from error


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Resume exact CPU13 canonical commands with source-bound host supervision.

The original manifest, compiler profile, simulation watchdogs, expected outcomes
and acceptance checks remain unchanged. Some exhaustive layout products need
more host time when the generated simulator is built with -O0. This adapter
records its own identity and the larger wall-clock budget for each new result;
it never adopts an unstamped result or stamps a timeout as an expected failure.
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import resource
import shutil
import subprocess
import sys
import time

import cpu13 as original
import cpu13_qualification as qualification
from cpu13_evidence import (EvidenceError, ROOT, _write_json, check_build, record_run,
                            validate_run)

THIS = Path(__file__).resolve()
CI_PATH = ROOT / 'tools/cpu13-ci.py'
POLICY = 'cpu13-exact-canonical-walltime-v1'
RUNNERS = [original.THIS, THIS, CI_PATH]


def groups() -> dict[str, set[str]]:
    spec = importlib.util.spec_from_file_location('cpu13_ci_groups', CI_PATH)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.GROUPS


def host_timeout(run: dict, requested: int) -> int:
    if type(requested) is not int or requested < 600:
        raise EvidenceError('host timeout must be an integer of at least 600 seconds')
    canonical = run.get('timeout_seconds', 600)
    if type(canonical) is not int or canonical < 1:
        raise EvidenceError('invalid original canonical wall-time budget')
    return max(canonical, requested)


def select_runs(data: dict, group: str | None,
                requested: list[str] | None) -> list[dict]:
    partition = groups()
    assigned = [tier for values in partition.values() for tier in values]
    if len(assigned) != len(set(assigned)) or set(assigned) != set(data['tiers']):
        raise EvidenceError('CI tier partition omits, duplicates or adds a canonical tier')
    if group is not None and group not in partition:
        raise EvidenceError('unknown canonical partition: ' + group)
    chosen = [run for run in data['runs']
              if group is None or run['tier'] in partition[group]]
    if requested is not None:
        if not requested or len(requested) != len(set(requested)):
            raise EvidenceError('requested canonical runs must be nonempty and distinct')
        if set(requested) - {run['name'] for run in chosen}:
            raise EvidenceError('requested run does not belong to the selected canonical partition')
        chosen = [run for run in chosen if run['name'] in requested]
    if not chosen:
        raise EvidenceError('empty canonical selection')
    return chosen


def validate_supervision(record: dict, run: dict) -> None:
    """Validate adapter metadata without imposing it on older original runs."""
    adapter = original.relative(THIS)
    if adapter not in record['runner_hashes']:
        if 'host_supervision' in record:
            raise EvidenceError('host supervision lacks its adapter source identity')
        return
    for path in RUNNERS:
        if record['runner_hashes'].get(original.relative(path)) != original.digest(path):
            raise EvidenceError('resumed run lacks current original/adapter/group source identity')
    info = record.get('host_supervision', {})
    if info.get('policy') != POLICY or info.get('run') != run['name']:
        raise EvidenceError('missing or swapped host supervision policy/run')
    deadline = info.get('timeout_seconds')
    if type(deadline) is not int or deadline != host_timeout(run, deadline):
        raise EvidenceError('host deadline weakens the original wall-time budget')
    elapsed = info.get('elapsed_seconds')
    if type(elapsed) not in (int, float) or not 0 <= elapsed <= deadline + 30:
        raise EvidenceError('invalid successful host elapsed time')
    if info.get('command') != record['command'] or info.get('completed') is not True:
        raise EvidenceError('host supervision command/completion differs from the canonical run')
    if type(info.get('exit_code')) is not int:
        raise EvidenceError('host supervision lacks the actual process exit status')


def is_current(data: dict, run: dict) -> bool:
    log = ROOT / f"build/cpu13/results/{run['name']}.log"
    if not Path(str(log) + '.run.json').is_file():
        return False
    try:
        qualification.validate_canonical(13, data, run['name'])
        record = validate_run(log)
        validate_supervision(record, run)
        if 'host_supervision' in record:
            original.validate_log(data, run, log.read_text(),
                                  record['host_supervision']['exit_code'])
        return True
    except (EvidenceError, OSError, ValueError, KeyError, TypeError):
        return False


def run_one(data: dict, run: dict, binary: Path,
            timeout_seconds: int) -> None:
    original.check_manifest(data)
    check_build(binary)
    deadline = host_timeout(run, timeout_seconds)
    source_hashes = {original.relative(path): original.digest(path)
                     for path in RUNNERS}
    log = ROOT / f"build/cpu13/results/{run['name']}.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    stamp = Path(str(log) + '.run.json')
    stamp.unlink(missing_ok=True)
    command, coverage = original.run_command(data, run, binary)
    raw_coverage = coverage.with_suffix('') if coverage else None
    for path in (coverage, raw_coverage):
        if path is not None:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.unlink(missing_ok=True)
    started = time.monotonic()
    try:
        # RLIMIT_CORE is installed before any worker threads are created.
        # A threaded preexec_fn could deadlock, so subprocess has none here.
        with log.open('w') as stream:
            process = subprocess.run(command, cwd=ROOT, text=True,
                                     stdout=stream, stderr=subprocess.STDOUT,
                                     timeout=deadline)
        elapsed = time.monotonic() - started
        values = original.validate_log(data, run, log.read_text(),
                                       process.returncode)
        if coverage is not None:
            if not raw_coverage.is_file() or raw_coverage.stat().st_size == 0:
                raise EvidenceError('simulator did not write positive coverage')
            with raw_coverage.open('rb') as src, coverage.open('wb') as target:
                with gzip.GzipFile(filename='', mode='wb', fileobj=target,
                                   mtime=0) as compressed:
                    shutil.copyfileobj(src, compressed)
            with gzip.open(coverage, 'rb') as recovered:
                restored = hashlib.file_digest(recovered, 'sha256').hexdigest()
            if restored != original.digest(raw_coverage):
                raise EvidenceError('lossless coverage compression failed')
            raw_coverage.unlink()
        original.check_manifest(data)
        if source_hashes != {original.relative(path): original.digest(path)
                             for path in RUNNERS}:
            raise EvidenceError('supervisor sources changed during execution')
        result = ('expected_failure' if run.get('fatal_id') or
                  run.get('standalone_fatal') else 'pass')
        record_run(binary, log, coverage, RUNNERS, result, command)
        record = json.loads(stamp.read_text())
        record['host_supervision'] = {
            'policy': POLICY, 'run': run['name'], 'command': command,
            'timeout_seconds': deadline, 'elapsed_seconds': round(elapsed, 6),
            'exit_code': process.returncode, 'completed': True,
            'scope': 'Host wall time only; original simulated watchdogs, commands, coverage and acceptance are unchanged.',
        }
        validate_supervision(record, run)
        _write_json(stamp, record)
        validate_run(log, coverage=coverage, binary=binary)
        print(f"PASS CPU13 {run['name']}: " +
              ' '.join(f'{key}={value}' for key, value in values.items()) +
              f' host_seconds={elapsed:.2f}', flush=True)
    except BaseException:
        # Preserve diagnostic logs, but never leave trusted provenance or a
        # positive database after timeout, interruption or failed acceptance.
        stamp.unlink(missing_ok=True)
        for path in (coverage, raw_coverage):
            if path is not None:
                path.unlink(missing_ok=True)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', nargs='?', choices=('regress',),
                        default='regress')
    parser.add_argument('--group')
    parser.add_argument('--run', action='append')
    parser.add_argument('--jobs', type=int, default=1)
    parser.add_argument('--workers', type=int, default=2)
    parser.add_argument('--timeout-seconds', type=int, default=7200)
    args = parser.parse_args()
    try:
        if args.jobs < 1 or args.jobs > 4 or args.workers not in range(1, 5):
            raise EvidenceError('jobs and independent workers must be in 1..4')
        host_timeout({}, args.timeout_seconds)
        data = original.read_manifest(13)
        qualification.baseline(13, data)
        runs = select_runs(data, args.group, args.run)
        # Original build() consumes exactly these tool/dependency options.
        args.verilator = str(ROOT / '.tools/python/verilator/bin/verilator')
        args.uvm_home = str(ROOT / '.tools/uvm')
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
        import os
        os.environ.setdefault('VERILATOR_SOLVER',
                              str(ROOT / '.tools/python/bin/z3') + ' --in')
        original.lint(data, args.verilator)
        skipped = executed = 0
        for tier in dict.fromkeys(run['tier'] for run in runs):
            chosen = [run for run in runs if run['tier'] == tier]
            pending = []
            for run in chosen:
                if is_current(data, run):
                    skipped += 1
                else:
                    pending.append(run)
            if not pending:
                print(f'CURRENT CPU13 {tier}: {len(chosen)} canonical outcomes',
                      flush=True)
                continue
            binary = original.build(data, tier, args)
            print(f'RESUME CPU13 {tier}: {len(pending)} missing/current-source outcomes; workers={args.workers}',
                  flush=True)
            with ThreadPoolExecutor(max_workers=args.workers) as pool:
                futures = [pool.submit(run_one, data, run, binary,
                                       args.timeout_seconds) for run in pending]
                try:
                    for future in as_completed(futures):
                        future.result()
                        executed += 1
                except BaseException:
                    for future in futures:
                        future.cancel()
                    raise
        print(f'CPU13_RESUME_PASS selected={len(runs)} executed={executed} revalidated={skipped}',
              flush=True)
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError,
            subprocess.SubprocessError) as exc:
        print('FAIL CPU13 exact resume:', exc, file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())

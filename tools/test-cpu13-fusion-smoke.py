#!/usr/bin/env python3
"""Execute or revalidate CPU13's per-program fusion nonvacuity guards.

First require all eight canonical smoke controls (two seeds, all four feature
modes) from the current UVM build. Then omit the added fusion stimulus from
program one or two in each fusion-enabled control. Each supplemental execution
must fail exclusively at CPU13_FUSION_EMPTY. Its coverage output is isolated and
deleted; it never contributes a positive database or a canonical outcome.

Run after the canonical smoke campaign:
  python3 tools/test-cpu13-fusion-smoke.py
  python3 tools/test-cpu13-fusion-smoke.py --validate

This is a supplemental executable check, not an expansion or replacement of
the immutable 751-outcome canonical manifest.
"""
from __future__ import annotations

import argparse
import copy
import json
import os
from pathlib import Path
import resource
import subprocess
import sys
import time

import cpu13 as original
import cpu13_evidence as evidence
import cpu13_qualification as qualification
from cpu13_evidence import (EvidenceError, ROOT, _sha256, _write_json,
                            check_build, record_run, validate_run)


THIS = Path(__file__).resolve()
DIRECTORY = ROOT / 'build/cpu13/fusion-smoke-guards'
CERTIFICATE = ROOT / 'cores/cpu13/verification/evidence/fusion-smoke-guards.json'
MARKER = 'CPU13_FUSION_EXERCISED'
FATAL = 'CPU13_FUSION_EMPTY'
POLICY = 'cpu13-per-program-fusion-guard-v1'
RUNNERS = [THIS, original.THIS, Path(qualification.__file__).resolve()]
COVERAGE_OPTION = '+verilator+coverage+file+'


def require(condition: bool, message: str) -> None:
    if not condition:
        raise EvidenceError(message)


def program_observations(text: str, fusion: int,
                         programs: tuple[int, ...] = (1, 2)) -> list[dict]:
    """Each intended program needs its own complete, ordered observation."""
    lines = [line for line in text.splitlines()
             if line.startswith('UVM_INFO ') and f'[{MARKER}] ' in line]
    observed = [original.fields(line, MARKER, True) for line in lines]
    require(len(observed) == len(programs), 'missing or extra smoke program observations')
    for row, program in zip(observed, programs):
        require(set(row) == {'program', 'fusion', 'pairs', 'first', 'second'} and
                row['program'] == program and row['fusion'] == fusion,
                'smoke observation has wrong program, mode or fields')
        counts = [row[key] for key in ('pairs', 'first', 'second')]
        require(all(n >= 1 for n in counts) if fusion else counts == [0, 0, 0],
                'smoke did not independently exercise the required fusion behavior')
    return observed


def smoke_runs(data: dict) -> list[dict]:
    selected = [run for run in data['runs']
                if run['tier'] == 'uvm' and run.get('test') == 'cpu13_smoke_test']
    modes = [(run['seed'], run['feature_mode']['fusion'], run['feature_mode']['opcache'])
             for run in selected]
    expected = {(seed, fusion, cache) for seed in (1, 42)
                for fusion in (0, 1) for cache in (0, 1)}
    require(len(selected) == 8 and set(modes) == expected and len(set(modes)) == 8,
            'canonical smoke controls must contain both seeds and all four modes exactly once')
    require(all(not run.get('fatal_id') and not run.get('standalone_fatal') and
                run.get('exact', {}).get('completed_cases') == 2 for run in selected),
            'canonical smoke controls must each complete two positive programs')
    return selected


def positive_controls(data: dict, selected: list[dict]) -> tuple[dict, dict]:
    controls, sources = {}, {}
    for run in selected:
        record, bound_sources, text = qualification.validate_canonical(13, data, run['name'])
        observations = program_observations(text, run['feature_mode']['fusion'])
        for path, checksum in bound_sources.items():
            require(path not in sources or sources[path] == checksum,
                    'smoke controls mix different source snapshots')
            sources[path] = checksum
        stamp = validate_run(ROOT / record['log'])
        require(stamp['coverage'] is not None, 'positive smoke control lacks raw coverage')
        record['coverage'] = stamp['coverage']
        record['coverage_sha256'] = stamp['coverage_sha256']
        record['programs'] = observations
        record['feature_mode'] = run['feature_mode']
        controls[run['name']] = record
    require(len({record['build_fingerprint'] for record in controls.values()}) == 1,
            'smoke controls do not share one current UVM binary')
    for path in [*RUNNERS, Path(evidence.__file__).resolve()]:
        relative = original.relative(path)
        checksum = _sha256(path)
        require(relative not in sources or sources[relative] == checksum,
                'supplemental helper/source identity collision')
        sources[relative] = checksum
    return controls, sources


def guard_configuration(data: dict, run: dict, binary: Path,
                        skipped_program: int) -> tuple[dict, list[str], Path, Path]:
    require(skipped_program in (1, 2) and run['feature_mode']['fusion'] == 1,
            'guard omission requires program one/two in a fusion-enabled smoke')
    command, positive_coverage = original.run_command(data, run, binary)
    require(positive_coverage is not None, 'guard has no canonical positive control')
    name = f"{run['name']}-skip-program-{skipped_program}"
    log = DIRECTORY / (name + '.log')
    discard = DIRECTORY / (name + '.discard.dat')
    old_output = COVERAGE_OPTION + original.relative(positive_coverage.with_suffix(''))
    require(command.count(old_output) == 1 and
            sum(arg.startswith(COVERAGE_OPTION) for arg in command) == 1,
            'canonical smoke command has an ambiguous coverage output')
    # Preserve every original simulator option except the output-only path;
    # never allow the deliberately rejected execution to overwrite its control.
    command = [COVERAGE_OPTION + original.relative(discard) if arg == old_output else arg
               for arg in command]
    command.append(f'+CPU13_FUSION_SKIP_PROGRAM={skipped_program}')
    negative = copy.deepcopy(run)
    negative['name'] = name
    negative['fatal_id'] = FATAL
    return negative, command, log, discard


def validate_guard(data: dict, run: dict, binary: Path, skipped_program: int,
                   control: dict) -> dict:
    negative, command, log, discard = guard_configuration(data, run, binary, skipped_program)
    require(not discard.exists() and not discard.with_suffix(discard.suffix + '.gz').exists(),
            'supplemental guard retained a rejected coverage database')
    stamp = validate_run(log, binary=binary)
    require(stamp['cpu'] == 13 and stamp['tier'] == 'uvm' and
            stamp['result'] == 'expected_failure' and stamp['command'] == command and
            stamp['coverage'] is None and stamp['coverage_sha256'] is None,
            'supplemental guard identity, exact command or coverage classification changed')
    for path in [*RUNNERS, Path(evidence.__file__).resolve()]:
        require(stamp['runner_hashes'].get(original.relative(path)) == _sha256(path),
                'supplemental guard lacks the current helper/validator source identity')
    execution = stamp.get('guard_execution', {})
    deadline = run.get('timeout_seconds', 600)
    require(execution.get('policy') == POLICY and execution.get('completed') is True and
            execution.get('skipped_program') == skipped_program and
            execution.get('positive_control') == run['name'] and
            execution.get('positive_provenance_sha256') == control['run_provenance_sha256'] and
            execution.get('timeout_seconds') == deadline and
            type(execution.get('exit_code')) is int and execution['exit_code'] == 0,
            'guard execution lacks current completion/control/exit identity')
    elapsed = execution.get('elapsed_seconds')
    require(type(elapsed) in (int, float) and 0 <= elapsed <= deadline + 30,
            'invalid guard execution wall time')
    text = log.read_text()
    observations = original.validate_log(data, negative, text, execution['exit_code'])
    # If omission is in program two, program one must actually have completed
    # with independently observed fusion. An unrelated early failure is invalid.
    programs = program_observations(text, 1, tuple(range(1, skipped_program)))
    provenance = Path(str(log) + '.run.json')
    return {'name': negative['name'], 'positive_control': run['name'],
            'skipped_program': skipped_program, 'result': 'expected_failure',
            'command': command, 'log': original.relative(log), 'log_sha256': _sha256(log),
            'run_provenance': original.relative(provenance),
            'run_provenance_sha256': _sha256(provenance),
            'binary_sha256': stamp['binary_sha256'], 'build_fingerprint': stamp['build_fingerprint'],
            'coverage': None, 'exit_code': execution['exit_code'],
            'observations': observations, 'completed_programs': programs}


def execute_guard(data: dict, run: dict, binary: Path, skipped_program: int,
                  control: dict, sources: dict) -> dict:
    negative, command, log, discard = guard_configuration(data, run, binary, skipped_program)
    DIRECTORY.mkdir(parents=True, exist_ok=True)
    provenance = Path(str(log) + '.run.json')
    provenance.unlink(missing_ok=True)
    discard.unlink(missing_ok=True)
    discard.with_suffix(discard.suffix + '.gz').unlink(missing_ok=True)
    deadline = run.get('timeout_seconds', 600)
    require(type(deadline) is int and deadline > 0, 'invalid canonical smoke host deadline')
    started = time.monotonic()
    try:
        with log.open('w') as stream:
            process = subprocess.run(command, cwd=ROOT, stdout=stream,
                                     stderr=subprocess.STDOUT, text=True, timeout=deadline)
        elapsed = time.monotonic() - started
        original.validate_log(data, negative, log.read_text(), process.returncode)
        program_observations(log.read_text(), 1, tuple(range(1, skipped_program)))
        require(sources == {path: _sha256(ROOT / path) for path in sources},
                'source or supplemental runner changed during guard execution')
        stamp = record_run(binary, log, None, RUNNERS, 'expected_failure', command)
        stamp['guard_execution'] = {
            'policy': POLICY, 'completed': True, 'skipped_program': skipped_program,
            'positive_control': run['name'],
            'positive_provenance_sha256': control['run_provenance_sha256'],
            'timeout_seconds': deadline, 'elapsed_seconds': round(elapsed, 6),
            'exit_code': process.returncode,
        }
        _write_json(provenance, stamp)
    except BaseException:
        provenance.unlink(missing_ok=True)
        raise
    finally:
        discard.unlink(missing_ok=True)
        discard.with_suffix(discard.suffix + '.gz').unlink(missing_ok=True)
    try:
        result = validate_guard(data, run, binary, skipped_program, control)
    except BaseException:
        provenance.unlink(missing_ok=True)
        raise
    print(f"PASS CPU13 fusion guard {negative['name']}: {FATAL}", flush=True)
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--validate', action='store_true',
                        help='revalidate the stored source-bound result without simulation or writes')
    args = parser.parse_args()
    try:
        if not args.validate:
            CERTIFICATE.unlink(missing_ok=True)
            resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
            os.environ.setdefault('VERILATOR_SOLVER', str(ROOT / '.tools/python/bin/z3') + ' --in')
        data = original.read_manifest(13)
        selected = smoke_runs(data)
        controls, sources = positive_controls(data, selected)
        binary = original.binary_path(13, 'uvm', data['tiers']['uvm'])
        build = check_build(binary)
        negatives = {}
        for run in selected:
            if run['feature_mode']['fusion'] != 1:
                continue
            for skipped_program in (1, 2):
                try:
                    record = validate_guard(data, run, binary, skipped_program, controls[run['name']])
                except (EvidenceError, OSError, ValueError, KeyError, TypeError):
                    if args.validate:
                        raise
                    record = execute_guard(data, run, binary, skipped_program,
                                           controls[run['name']], sources)
                negatives[record['name']] = record
        require(len(negatives) == 8, 'incomplete supplemental guard product')
        refreshed_controls, refreshed_sources = positive_controls(data, selected)
        require(controls == refreshed_controls and sources == refreshed_sources and
                check_build(binary) == build,
                'canonical positive controls or current sources changed during supplemental checks')
        result = {'schema_version': 1, 'cpu': 13, 'status': 'pass',
                  'scope': 'Supplemental per-program smoke nonvacuity: eight canonical positive controls and eight exact guard rejections; no added canonical outcomes or positive coverage from rejections.',
                  'source_hashes': sources, 'build_fingerprint': build['build_fingerprint'],
                  'positive_controls': controls, 'negative_controls': negatives,
                  'positive_runs': len(controls), 'positive_programs': 16,
                  'expected_guard_failures': len(negatives),
                  'negative_coverage_policy': 'Only the canonical coverage output path is redirected to a private discard file; it is always removed, never stamped as coverage, and never merged.'}
        if args.validate:
            require(json.loads(CERTIFICATE.read_text()) == result,
                    'supplemental fusion smoke certificate is missing, stale or changed')
        else:
            _write_json(CERTIFICATE, result)
        print('PASS CPU13 fusion smoke guards: 8 canonical controls, 16 checked programs, '
              '8 exact supplemental rejections', flush=True)
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError,
            subprocess.SubprocessError) as exc:
        print('FAIL CPU13 fusion smoke guards: ' + str(exc), file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())

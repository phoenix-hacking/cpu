#!/usr/bin/env python3
"""Run/recheck source-bound finite CPU8--10 backend interaction matrices.

The archived check needs Python's standard library, no simulator or build tree.
It closes only explicitly listed backend interaction rows, never whole-core,
ISA, OS, formal, or graduation obligations.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import importlib.util
import itertools
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
SELF = 'tools/cpu08-10-backlog2.py'
GENERATOR = 'tools/cpu08-10-backlog2-bench.py'
TESTS = 'tools/cpu08-10-test-backlog2.py'
SCOPE = ('Finite executable backend-interface interaction matrices with an independent '
         'accepted-program/value/physical-ownership ledger. No complete-core, ISA, '
         'external firmware/OS, arbitrary-delay formal, or stage-graduation claim.')


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fingerprint(value) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def relative(path: Path) -> str:
    return path.resolve().relative_to(ROOT).as_posix()


def read_json(path: Path):
    return json.loads(path.read_text())


def generated_template() -> str:
    spec = importlib.util.spec_from_file_location('backlog2_bench_template', ROOT / GENERATOR)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.TEMPLATE


def compile_sources(cpu: int) -> list[str]:
    stage = f'cores/cpu{cpu:02}'
    rtl = ('cpu05_pkg', 'cpu05_fp_pkg', 'cpu05_fp_execute', 'rv64c_decode', 'rv64_execute',
           'cpu05_pmp', 'cpu05_csr', 'cpu05_mmu', 'cpu07_pkg', 'cpu07_predictor',
           'cpu08_pkg', 'cpu08_decode', 'cpu08_muldiv', 'cpu08_execute_units', 'cpu08_frontend',
           f'cpu{cpu:02}_backend')
    return [stage + '/rtl/' + name + '.sv' for name in rtl] + [stage + f'/tb/cpu{cpu:02}_backlog2_tb.sv']


def snapshot(cpu: int) -> dict[str, str]:
    stage = f'cores/cpu{cpu:02}'
    helper = stage + '/tb/cpu08_10_backlog2_shared.svh'
    if (ROOT / helper).read_text() != generated_template():
        raise ValueError('stage helper differs from reviewed generated template')
    sources = set(compile_sources(cpu)) | {SELF, GENERATOR, TESTS, helper, stage + '/verification.md',
                                         stage + '/verification/backlog2/README.md'}
    return {p: digest(ROOT / p) for p in sorted(sources)}


def expected_cells(cpu: int) -> dict[str, set[str]]:
    result = {}
    if cpu in (8, 9):
        result[f'CPU{cpu:02}-V002'] = {
            f'class={cls}:source={port}:state={state}:wait={wait}'
            for cls in range(7) for port in range(3) for state in range(7)
            for wait in ((0, 1, 8) if state < 2 else (0,))}
    if cpu == 8:
        result['CPU08-V001'] = {
            f'old={old}:young={young}:reverse={reverse}:wait={wait}'
            for old in range(5) for young in range(5) for reverse in range(2)
            if not (reverse and young == 4) for wait in (0, 1, 8)}
        result['CPU08-V004'] = {
            f'ns={ns}:pending={pending}:mask={mask}:order={order}'
            for ns in range(2) for pending in range(2) for mask in range(8) for order in range(2)}
        result['CPU08-V007'] = {
            f'mask={mask}:start={start}:signs={signs}'
            for mask in range(1, 32) for start in range(5) for signs in range(32) if signs & ~mask == 0}
        result['CPU08-V008'] = {
            f'old={old}:killed={killed}:state={state}:allocate={allocate}:contender={contender}:branch_port=0'
            for old in range(5) for killed in range(5) for state in range(4)
            if killed != 4 or state == 0 for allocate in range(2) for contender in range(3)
            if contender == 0 or (contender == 1 and old != 0) or
            (contender == 2 and state == 2 and killed != 0)}
    if cpu in (9, 10):
        result[f'CPU{cpu:02}-V001'] = set()
        factorial = 1
        for depth in range(1, 5):
            factorial *= depth
            result[f'CPU{cpu:02}-V001'].update(
                f'depth={depth}:age={age}:perm={permutation}:source={source}:commit={commit}'
                for age in range(depth + 1) for permutation in range(factorial) for source in range(3) for commit in range(2))
        result[f'CPU{cpu:02}-V' + ('007' if cpu == 9 else '002')] = {
            f'ns={ns}:d0={first}:d1={second}:reads={reads}:space={space}:offered={offered}'
            for ns in range(2) for first in (0, 5) for second in (0, 5, 6)
            for reads in range(4) for space in (0, 1, 2, 8) for offered in (1, 2)}
    if cpu == 9:
        result['CPU09-V004'] = {
            f'fanout={fanout}:mask={mask}:reuse={reuse}'
            for fanout in range(1, 8) for mask in range(1, 8) for reuse in range(2)}
        result['CPU09-V005'] = {
            f'mask={mask}:start={start}:cut={cut}'
            for mask in range(1, 32) for start in range(5) for cut in range(-1, mask.bit_count() + 1)
            if legal_serial_cut(mask, start, cut)}
    if cpu == 10:
        result['CPU10-V003'] = {
            f'ns={ns}:free={free}:retire={retire}:finish={finish}:offered={offered}'
            for ns in range(2) for free in (0, 1, 2, 4) for retire in range(3)
            for finish in range(2) for offered in (1, 2)
            if retire <= 4 - free and (finish == 0 or 4 - free > retire)}
        result['CPU10-V004'] = {
            f'mask={mask}:start={start}:target={target}:timing={timing}'
            for mask in range(1, 32) for start in range(5) for target in range(5)
            if mask & (1 << target) for timing in range(3)}
        result['CPU10-V010'] = {
            f'ns={ns}:consumer={consumer}:noncurrent={noncurrent}:delay={delay}:squash={squash}'
            for ns in range(2) for consumer in range(4) for noncurrent in range(2)
            for delay in (0, 1, 8) for squash in range(2)}
        result['CPU10-V011'] = {
            f'ns={ns}:fanout={fanout}:overwrite={permutation}:recovery={recovery}'
            for ns in range(2) for fanout, permutations in ((1, 1), (2, 2), (3, 6))
            for permutation in range(permutations) for recovery in range(2)}
    return result


def legal_serial_cut(mask: int, start: int, cut: int) -> bool:
    if not mask & 16 or cut < 0:
        return True
    order = [port for k in range(5) if mask & (1 << (port := (start + k) % 5))]
    return cut == len(order) or cut >= order.index(4) + 2


def expected_retention() -> set[str]:
    return {f'mask={mask}:start={start}:signs={signs}:wait={wait}'
            for mask in range(1, 32) for start in range(5) for signs in range(32)
            if signs & ~mask == 0 for wait in (0, 1, 8)}


def retention(cpu: int, text: str) -> dict:
    copy_matches = re.findall(rf'^CPU{cpu:02}_BACKLOG2_COPY_CELL key=(\S+) checks=\d+ cycles=\d+$', text, re.M)
    expected_copies = {f'ns={ns}:sign={sign}:wait={wait}' for ns in range(2) for sign in range(2) for wait in (0, 1, 8)} if cpu == 10 else set()
    if set(copy_matches) != expected_copies or len(copy_matches) != len(expected_copies):
        raise ValueError('missing, repeated or unexpected actual copy-unit cell')
    matches = list(re.finditer(rf'^CPU{cpu:02}_BACKLOG2_HOLD_CELL key=(\S+) checks=(\d+) cycles=(\d+)$', text, re.M))
    if len(matches) != len(re.findall(rf'^CPU{cpu:02}_BACKLOG2_HOLD_CELL', text, re.M)):
        raise ValueError('malformed extra production-unit retention cell')
    counts = Counter(match[1] for match in matches)
    if set(counts) != expected_retention() or any(n != 1 for n in counts.values()):
        raise ValueError('missing, repeated or unexpected production-unit retention cell')
    checks, cycles = 0, 0
    for match in matches:
        current_checks, current_cycles = int(match[2]), int(match[3])
        if current_checks <= checks or current_cycles <= cycles:
            raise ValueError('nonmonotonic production-unit retention observations')
        checks, cycles = current_checks, current_cycles
    summaries = re.findall(rf'^CPU{cpu:02}_BACKLOG2_HOLD_PASS cells=(\d+) checks=(\d+) cycles=(\d+)$', text, re.M)
    if summaries != [(str(len(counts)), str(checks), str(cycles))] or checks < 5 * len(counts):
        raise ValueError('production-unit retention summary differs from observed cells')
    return dict(defined=len(counts), hit=len(counts), checks=checks, cycles=cycles, actual_copy_cells=len(copy_matches))


def positive(cpu: int, text: str, code: int) -> tuple[dict, dict]:
    if code != 0 or re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL)', text, re.M):
        raise ValueError('positive backend campaign failed')
    if len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$', text, re.M)) != 1:
        raise ValueError('positive backend campaign lacks one normal finish')
    pattern = rf'^CPU{cpu:02}_BACKLOG2_CELL id=(CPU\d\d-V\d\d\d) key=(\S+) checks=(\d+) cycles=(\d+) allocations=(\d+) issues=(\d+) completions=(\d+) retirements=(\d+)$'
    hits: dict[str, Counter] = {}
    previous = [0] * 6
    matches = list(re.finditer(pattern, text, re.M))
    if len(re.findall(rf'^CPU{cpu:02}_BACKLOG2_CELL', text, re.M)) != len(matches):
        raise ValueError('malformed extra matrix cell marker')
    for match in matches:
        identity, cell, *measurements = match.groups()
        counts = list(map(int, measurements))
        if counts[0] <= previous[0] or counts[1] <= previous[1] or any(a < b for a, b in zip(counts, previous)):
            raise ValueError('nonmonotonic observed matrix counters')
        previous = counts
        hits.setdefault(identity, Counter())[cell] += 1
    expected = expected_cells(cpu)
    if set(hits) != set(expected):
        raise ValueError('missing or unexpected requirement matrix')
    for identity, cells in expected.items():
        if set(hits[identity]) != cells or any(count != 1 for count in hits[identity].values()):
            missing = sorted(cells - set(hits[identity]))[:3]
            extra = sorted(set(hits[identity]) - cells)[:3]
            raise ValueError(f'{identity} missing, duplicate or unexpected cells: missing={missing} extra={extra}')
    summaries = re.findall(rf'^CPU{cpu:02}_BACKLOG2_PASS (.+)$', text, re.M)
    if len(summaries) != 1:
        raise ValueError('positive backend campaign lacks unique summary')
    summary = {key: int(value) for key, value in re.findall(r'(\w+)=(\d+)', summaries[0])}
    total = sum(map(len, expected.values()))
    fields = {'cells', 'checks', 'cycles', 'allocations', 'issues', 'completions', 'retirements', 'redirects', 'entries', 'registers'}
    if (set(summary) != fields or summary['cells'] != total or summary['checks'] < total * 20 or
            summary['entries'] != 8 or summary['registers'] != (36 if cpu == 10 else 0)):
        raise ValueError('backend summary differs from exact configuration or observed cell inventory')
    for key, value in zip(('checks', 'cycles', 'allocations', 'issues', 'completions', 'retirements'), previous):
        if summary[key] < value:
            raise ValueError('backend summary precedes final raw cell counters')
    summary['production_unit_retention'] = retention(cpu, text)
    return {identity: dict(sorted(cells.items())) for identity, cells in sorted(hits.items())}, summary


def negative(text: str, code: int, diagnostic: str) -> None:
    fatals = re.findall(r'^\[\d+\] %Fatal: ([^\n]+)$', text, re.M)
    errors = re.findall(r'^%Error: ([^\n]+)$', text, re.M)
    location = re.match(r'([^:]+):(\d+):', fatals[0]) if len(fatals) == 1 else None
    if (code != 1 or len(fatals) != 1 or text.count('%Fatal:') != 1 or text.count('%Error:') != 1 or
            re.search(r'UVM_(?:ERROR|FATAL)', text) or
            not re.match(r'^[^:]+:\d+: Assertion failed in cpu(?:08|09|10)_backlog2_tb(?:\.retention)?\.require: ' +
                         re.escape(diagnostic) + r'(?:\s|$)', fatals[0]) or
            not location or len(errors) != 1 or
            not errors[0].endswith(f'{location[1]}:{location[2]}: Verilog $stop') or
            re.search(r'CPU\d+_BACKLOG2_(?:[A-Z_]*PASS|[A-Z_]*CELL)', text)):
        raise ValueError('negative did not fail exclusively at intended diagnostic before any counted cell')


def logged(command: list[str], path: Path, timeout: int = 900) -> int:
    path.parent.mkdir(parents=True, exist_ok=True)
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with path.open('w') as stream:
        stream.write('COMMAND ' + json.dumps(command) + '\n')
        stream.flush()
        process = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                                 timeout=timeout, preexec_fn=no_core)
    return process.returncode


def command_for(cpu: int, verilator: str, jobs: int, origin: Path | None = None) -> list[str]:
    origin = ROOT if origin is None else origin
    stage = f'cores/cpu{cpu:02}'
    return [verilator, '--binary', '--timing', '--assert', '-Wall', '-Wno-UNUSEDSIGNAL',
            '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY', '-Wno-BLKSEQ', '-Wno-DECLFILENAME',
            '-CFLAGS', '-std=c++20', '-MAKEFLAGS', 'OPT_FAST=-O1 OPT_SLOW=-O0',
            '-j', str(jobs), '--top-module', f'cpu{cpu:02}_backlog2_tb',
            '--Mdir', str(origin / f'build/cpu{cpu:02}/backlog2/obj'), '-o', 'sim',
            '-I' + str(origin / stage / 'tb'), *[str(origin / p) for p in compile_sources(cpu)]]


def cases(cpu: int) -> list[dict]:
    source_case = 'versions' if cpu == 10 else 'timing'
    rows = [dict(name='baseline', args=['+CASE=all'], diagnostic=None),
            dict(name='wrong-operand-observer', args=[f'+CASE={source_case}', '+MUTATE=operand'], diagnostic='B2_OPERAND'),
            dict(name='wrong-retirement-observer', args=[f'+CASE={source_case}', '+MUTATE=retire'], diagnostic='B2_RETIRE'),
            dict(name='wrong-unit-retention-observer', args=['+CASE=all', '+MUTATE=unit_hold'], diagnostic='B2_FU_HOLD')]
    if cpu == 10:
        rows.append(dict(name='wrong-free-set-observer', args=['+CASE=versions', '+MUTATE=physical'], diagnostic='B2_PHYSICAL'))
    return rows


def preserve(path: Path, directory: Path, name: str) -> str:
    dest = directory / name
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(path, dest)
    return relative(dest)


def validate(cpu: int, record: dict) -> None:
    if (record.get('schema_version') != 2 or record.get('cpu') != cpu or record.get('status') != 'pass' or
            record.get('scope') != SCOPE or record.get('requirements') != sorted(expected_cells(cpu))):
        raise ValueError('wrong archived campaign identity, scope or eligible requirement inventory')
    origin = Path(record.get('origin_root', ''))
    if not origin.is_absolute() or '..' in origin.parts:
        raise ValueError('missing or invalid original execution root')
    if record.get('source_hashes') != snapshot(cpu):
        raise ValueError('current source inventory or source fingerprint differs from campaign')
    if not {'build_log', 'build_receipt', 'rows', 'artifact_hashes'}.issubset(record):
        raise ValueError('missing build/run artifact fields')
    artifact_fields = {'build_log', 'build_receipt'}
    expected_artifacts = {record[k] for k in artifact_fields}
    expected_names = [case['name'] for case in cases(cpu)]
    if [row['name'] for row in record['rows']] != expected_names:
        raise ValueError('missing, reordered or unexpected run inventory')
    for row in record['rows']:
        if set(row) != {'name', 'command', 'exit_code', 'diagnostic', 'log', 'receipt', 'cells', 'summary'}:
            raise ValueError('missing or unexpected row receipt/artifact field')
        expected_artifacts.update((row['log'], row['receipt']))
    if set(record['artifact_hashes']) != expected_artifacts:
        raise ValueError('missing or unexpected artifact inventory')
    for path, value in {**record['source_hashes'], **record['artifact_hashes']}.items():
        local = (ROOT / path).resolve()
        if not local.is_relative_to(ROOT) or digest(local) != value:
            raise ValueError(f'changed or missing source/artifact: {path}')
    build = read_json(ROOT / record['build_receipt'])
    wanted_command = command_for(cpu, record['environment']['verilator_path'], record['environment']['jobs'], origin)
    inputs = dict(cpu=cpu, sources=record['source_hashes'], command=wanted_command, environment=record['environment'])
    binary = str(origin / f'build/cpu{cpu:02}/backlog2/obj/sim')
    if (build.get('schema_version') != 2 or build.get('kind') != 'build' or build.get('inputs') != inputs or
            build.get('input_fingerprint') != fingerprint(inputs) or build.get('binary') != binary or
            not re.fullmatch(r'[0-9a-f]{64}', build.get('binary_sha256', '')) or
            build.get('build_log_sha256') != digest(ROOT / record['build_log']) or build.get('exit_code') != 0):
        raise ValueError('build receipt source, command, configuration or outcome mismatch')
    identity = {key: build[key] for key in ('binary', 'binary_sha256', 'input_fingerprint')}
    if build.get('build_fingerprint') != fingerprint(identity):
        raise ValueError('build identity fingerprint mismatch')
    build_text = (ROOT / record['build_log']).read_text()
    if re.search(r'%Error:|%Fatal:', build_text):
        raise ValueError('unexpected compiler diagnostic in build log')
    if not build_text.startswith('COMMAND ' + json.dumps(wanted_command) + '\n'):
        raise ValueError('build command differs from archived raw log')
    all_cells = {}
    for row, case in zip(record['rows'], cases(cpu)):
        command = [binary, *case['args']]
        receipt = read_json(ROOT / row['receipt'])
        text = (ROOT / row['log']).read_text()
        expected_exit = 1 if case['diagnostic'] else 0
        expected_receipt = dict(schema_version=2, kind='run', cpu=cpu, name=case['name'], command=command,
                                binary_sha256=build['binary_sha256'], build_fingerprint=build['build_fingerprint'],
                                input_fingerprint=build['input_fingerprint'], log_sha256=digest(ROOT / row['log']),
                                exit_code=expected_exit, diagnostic=case['diagnostic'])
        if (receipt != expected_receipt or row['exit_code'] != expected_exit or row['diagnostic'] != case['diagnostic'] or
                row['command'] != command or not text.startswith('COMMAND ' + json.dumps(command) + '\n')):
            raise ValueError('run receipt command, log, build identity or expected outcome mismatch')
        if case['diagnostic']:
            negative(text, row['exit_code'], case['diagnostic'])
            if row['cells'] or row.get('summary') is not None:
                raise ValueError('negative observer run contributes positive coverage')
        else:
            cells, summary = positive(cpu, text, row['exit_code'])
            if cells != row['cells'] or summary != row['summary']:
                raise ValueError('raw execution differs from recorded cells or summary')
            all_cells = cells
    if (record['cells'] != all_cells or record['defined'] != sum(len(v) for v in all_cells.values()) or
            record['hit'] != record['defined'] or record['unhit']):
        raise ValueError('campaign totals differ from exact observed requirement cells')


def run(cpu: int, args) -> None:
    before = snapshot(cpu)
    stage = f'cores/cpu{cpu:02}'
    directory = ROOT / stage / 'verification/backlog2'
    work = ROOT / f'build/cpu{cpu:02}/backlog2'
    work.mkdir(parents=True, exist_ok=True)
    directory.mkdir(parents=True, exist_ok=True)
    command = command_for(cpu, args.verilator, args.jobs)
    environment = dict(verilator_path=args.verilator, jobs=args.jobs,
                       verilator=subprocess.check_output([args.verilator, '--version'], text=True).strip(),
                       cxxflags='-std=c++20', optimization='OPT_FAST=-O1 OPT_SLOW=-O0')
    inputs = dict(cpu=cpu, sources=before, command=command, environment=environment)
    build_path = work / 'build.json'
    binary = work / 'obj/sim'
    build_log = work / 'build.log'
    reusable = False
    try:
        build = read_json(build_path)
        reusable = (build['inputs'] == inputs and build['input_fingerprint'] == fingerprint(inputs) and
                    build['binary_sha256'] == digest(binary) and build['build_log_sha256'] == digest(build_log) and
                    build['build_fingerprint'] == fingerprint({key: build[key] for key in ('binary', 'binary_sha256', 'input_fingerprint')}))
    except (OSError, ValueError, KeyError, TypeError):
        pass
    if not reusable:
        print(f'BUILD CPU{cpu} backlog2', flush=True)
        if logged(command, build_log, 1800):
            raise ValueError(f'CPU{cpu} build failed: {relative(build_log)}')
        build = dict(schema_version=2, kind='build', inputs=inputs, input_fingerprint=fingerprint(inputs),
                     binary=str(binary), binary_sha256=digest(binary), build_log_sha256=digest(build_log), exit_code=0)
        build['build_fingerprint'] = fingerprint({key: build[key] for key in ('binary', 'binary_sha256', 'input_fingerprint')})
        build_path.write_text(json.dumps(build, indent=2, sort_keys=True) + '\n')
        # Completed compiler caches are reproducible and large; never remove a
        # live build's cache or the source-bound simulation binary.
        for cache in (work / 'obj').glob('*.gch'):
            cache.unlink()
    else:
        print(f'REUSE CPU{cpu} source-valid backlog2 binary', flush=True)
    record = dict(schema_version=2, cpu=cpu, status='pass', scope=SCOPE, origin_root=str(ROOT), requirements=sorted(expected_cells(cpu)),
                  environment=environment, source_hashes=before, rows=[], cells={},
                  build_log=preserve(build_log, directory, 'logs/build.log'),
                  build_receipt=preserve(build_path, directory, 'receipts/build.json'))
    for case in cases(cpu):
        command = [str(binary), *case['args']]
        path = work / (case['name'] + '.log')
        code = logged(command, path)
        text = path.read_text()
        cells = {}
        summary = None
        if case['diagnostic']:
            negative(text, code, case['diagnostic'])
        else:
            cells, summary = positive(cpu, text, code)
            record['cells'] = cells
        receipt = dict(schema_version=2, kind='run', cpu=cpu, name=case['name'], command=command,
                       binary_sha256=build['binary_sha256'], build_fingerprint=build['build_fingerprint'],
                       input_fingerprint=build['input_fingerprint'], log_sha256=digest(path),
                       exit_code=code, diagnostic=case['diagnostic'])
        receipt_path = work / (case['name'] + '.run.json')
        receipt_path.write_text(json.dumps(receipt, indent=2, sort_keys=True) + '\n')
        record['rows'].append(dict(name=case['name'], command=command, exit_code=code, diagnostic=case['diagnostic'],
                                   log=preserve(path, directory, 'logs/' + case['name'] + '.log'),
                                   receipt=preserve(receipt_path, directory, 'receipts/' + case['name'] + '.json'),
                                   cells=cells, summary=summary))
        print(f'PASS CPU{cpu} backlog2 {case["name"]}', flush=True)
    if before != snapshot(cpu):
        raise ValueError('source changed during campaign')
    artifacts = {record['build_log'], record['build_receipt']}
    artifacts.update(row[key] for row in record['rows'] for key in ('log', 'receipt'))
    record.update(artifact_hashes={p: digest(ROOT / p) for p in sorted(artifacts)},
                  defined=sum(len(v) for v in record['cells'].values()),
                  hit=sum(len(v) for v in record['cells'].values()), unhit=[])
    validate(cpu, record)
    (directory / 'results.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
    print(f'PASS CPU{cpu} backlog2 archive: {len(record["requirements"])} requirements, {record["defined"]} cells', flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'check'))
    parser.add_argument('--cpu', type=int, choices=(8, 9, 10), action='append')
    parser.add_argument('--jobs', type=int, choices=(1, 2), default=2)
    parser.add_argument('--verilator', default=str(ROOT / '.tools/python/verilator/bin/verilator'))
    args = parser.parse_args()
    os.chdir(ROOT)
    try:
        for cpu in args.cpu or (8, 9, 10):
            if args.action == 'run':
                run(cpu, args)
            else:
                record = read_json(ROOT / f'cores/cpu{cpu:02}/verification/backlog2/results.json')
                validate(cpu, record)
                print(f'PASS CPU{cpu} archived backlog2: {len(record["requirements"])} requirements, {record["defined"]} measured cells')
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
        print('FAIL backlog2:', exc, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

#!/usr/bin/env python3
"""Reproduce and recheck the CPU8--10 finite backlog closure campaign.

Only CPU8 V003, CPU9 V003/G003, and CPU10 G003 are eligible for closure.
Archives retain raw successful/expected-rejection logs and the exact commands;
check mode parses the same gates, matches enumerated cells, and hashes inputs.
No CPU implementation, ISA oracle or formal proof is implemented in Python.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys

import advanced
import evidence

ROOT = Path(__file__).resolve().parents[1]
SELF = 'tools/cpu08-10-backlog.py'


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path: Path) -> str:
    return path.resolve().relative_to(ROOT).as_posix()


def load_module(name: str):
    spec = importlib.util.spec_from_file_location('backlog_' + name.replace('-', '_'), ROOT / 'tools' / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def read_json(path: Path) -> dict:
    return json.loads(path.read_text())


def source_inventory(cpu: int) -> set[str]:
    stage = f'cores/cpu{cpu:02}'
    paths = {SELF, stage + '/verification.md', 'tools/evidence.py'}
    for tier in ('unit', 'unit-small') if cpu in (9, 10) else ('unit',):
        paths.update(relative(p) for p in evidence._sources(cpu, tier))
    if cpu in (8, 9):
        stem = 'waw' if cpu == 8 else 'map'
        paths.add(stage + f'/tb/cpu{cpu:02}_{stem}_matrix_tb.sv')
    if cpu == 9:
        paths.add('tools/check-cpu09-generation.py')
    return paths


def snapshot(cpu: int) -> dict[str, str]:
    return {p: digest(ROOT / p) for p in sorted(source_inventory(cpu))}


def matrix_variant(cpu: int, name: str) -> tuple[str, str | None]:
    original = (ROOT / f'cores/cpu{cpu:02}/rtl/cpu{cpu:02}_backend.sv').read_text()
    if name == 'baseline':
        return original, None
    if cpu == 8 and name == 'ignore_waw':
        old = 'if(available>0&&!waw_block&&'
        if original.count(old) != 1:
            raise ValueError('CPU8 WAW mutation anchor changed')
        return original.replace(old, 'if(available>0&&', 1), 'second writer offered to a reserved architectural name'
    if cpu == 9 and name in ('clear_integer', 'clear_fp'):
        symbol = 'xmap' if name == 'clear_integer' else 'fmap'
        old = f'if({symbol}_d[rob_q[slot].uop.destination]==rob_q[slot].token)'
        if original.count(old) != 1:
            raise ValueError('CPU9 map mutation anchor changed')
        return original.replace(old, "if(1'b1)", 1), 'post-retire map follows live youngest writer'
    raise ValueError('unexpected matrix mutant')


def expected_cells(cpu: int) -> set[str]:
    if cpu == 8:
        cells = set()
        for new in range(7):
            for reg in range(0 if new in (4, 5) else 1, 32):
                cells.add(f'old=-1:new={new}:state=0:same=0:reg={reg}')
                for old in range(7):
                    if (new in (4, 5)) != (old in (4, 5)):
                        continue
                    for state in (1, 2):
                        for same in (0, 1):
                            cells.add(f'old={old}:new={new}:state={state}:same={same}:reg={reg}')
        return cells
    if cpu == 9:
        return {f'ns={ns}:reg={reg}:owner={owner}:rename={rename}'
                for ns in ('int', 'fp') for reg in range(32)
                for owner in (('zero',) if ns == 'int' and reg == 0 else ('self', 'younger'))
                for rename in range(3)}
    return set()


def matrix_cells(cpu: int, text: str) -> dict[str, int]:
    prefix = f'CPU{cpu:02}_' + ('WAW' if cpu == 8 else 'MAP')
    cells = Counter(line[len(prefix + '_CELL '):].replace(' ', '')
                    for line in text.splitlines() if line.startswith(prefix + '_CELL '))
    want = expected_cells(cpu)
    if set(cells) != want or any(v != 1 for v in cells.values()):
        raise ValueError(f'CPU{cpu} missing, repeated or unexpected matrix cells')
    summary = advanced.fields(text, prefix + '_MATRIX_PASS')
    if summary['cells'] != len(want) or summary['checks'] < len(want) * 10:
        raise ValueError(f'CPU{cpu} incomplete matrix summary')
    return dict(cells)


def clean(text: str, code: int) -> None:
    if code != 0 or re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL)', text, re.M):
        raise ValueError('positive campaign failed')
    if len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$', text, re.M)) != 1:
        raise ValueError('positive campaign lacks exactly one normal finish')


def exact_rejection(text: str, code: int, expected: str) -> None:
    fatals = re.findall(r'^\[[0-9]+\] %Fatal: ([^\n]+)$', text, re.M)
    errors = re.findall(r'^%Error: ([^\n]+)$', text, re.M)
    location = re.match(r'([^:]+):([0-9]+):', fatals[0]) if len(fatals) == 1 else None
    if (code != 1 or len(fatals) != 1 or expected not in fatals[0] or
            not location or len(errors) != 1 or
            not errors[0].endswith(f'{location[1]}:{location[2]}: Verilog $stop') or
            re.search(r'CPU\d+_[A-Z_]*PASS', text)):
        raise ValueError('negative did not fail exclusively at its intended diagnostic')


def run_logged(command: list[str], log: Path, timeout: int = 900) -> int:
    log.parent.mkdir(parents=True, exist_ok=True)
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with log.open('w') as stream:
        stream.write('COMMAND ' + json.dumps(command) + '\n')
        stream.write('ENVIRONMENT ' + json.dumps({'CXXFLAGS': os.environ.get('CXXFLAGS', '')}) + '\n')
        stream.flush()
        proc = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                              timeout=timeout, preexec_fn=no_core)
    return proc.returncode


def preserve(path: Path, directory: Path, name: str) -> str:
    target = directory / name
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(path, target)
    return relative(target)


def native(cpu: int, args, directory: Path) -> tuple[list[dict], set[str]]:
    stage = f'cores/cpu{cpu:02}'
    stem = f'cpu{cpu:02}_' + ('waw' if cpu == 8 else 'map') + '_matrix_tb'
    backend = stage + f'/rtl/cpu{cpu:02}_backend.sv'
    sources = [stage + '/rtl/cpu05_pkg.sv', stage + '/rtl/cpu08_pkg.sv', backend, stage + f'/tb/{stem}.sv']
    names = ('baseline', 'ignore_waw') if cpu == 8 else ('baseline', 'clear_integer', 'clear_fp')
    variants = [(name, *matrix_variant(cpu, name)) for name in names]
    rows = []
    for name, content, failure in variants:
        work = ROOT / f'build/cpu{cpu:02}/backlog/{name}'
        work.mkdir(parents=True, exist_ok=True)
        compiled = ROOT / backend if name == 'baseline' else work / f'cpu{cpu:02}_backend.sv'
        if name != 'baseline':
            compiled.write_text(content)
        command = [args.verilator, '--binary', '--timing', '--assert', '-Wall',
                   '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY',
                   '-CFLAGS', '-std=c++20', '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0',
                   '-j', str(args.jobs), '--top-module', stem, '--Mdir', str(work / 'obj'), '-o', 'sim',
                   *[str(compiled) if s == backend else str(ROOT / s) for s in sources]]
        print(f'BUILD CPU{cpu} matrix {name}', flush=True)
        build_log = work / 'build.log'
        if run_logged(command, build_log, 1800):
            raise ValueError(f'build failed; see {relative(build_log)}')
        binary = work / 'obj/sim'
        run_command = [str(binary)]
        log = work / 'run.log'
        code = run_logged(run_command, log)
        text = log.read_text()
        if failure:
            exact_rejection(text, code, failure)
            cells = {}
        else:
            clean(text, code)
            cells = matrix_cells(cpu, text)
        row = dict(name='matrix-' + name, kind='matrix', expected_fatal=failure, exit_code=code,
                   command=run_command, build_command=command, binary_sha256=digest(binary),
                   compiled_backend_sha256=digest(compiled), cells=cells,
                   log=preserve(log, directory, 'logs/' + name + '.log'),
                   build_log=preserve(build_log, directory, 'logs/' + name + '-build.log'))
        if name != 'baseline':
            row['isolated_mutant'] = preserve(compiled, directory, 'mutants/' + name + '.sv.txt')
        rows.append(row)
        print(f'PASS CPU{cpu} matrix {name}', flush=True)
    return rows, set(sources)


def canonical(cpu: int, args, directory: Path) -> tuple[list[dict], set[str]]:
    manifest = advanced.read_manifest(cpu)
    tiers = ('unit', 'unit-small') if cpu in (9, 10) else ('unit',)
    sources = {f'cores/cpu{cpu:02}/verification/sources.json', 'tools/advanced.py', 'tools/evidence.py'}
    rows = []
    for tier in tiers:
        binary = advanced.build(manifest, tier, args)
        sources.update(manifest['tiers'][tier]['sources'])
        for row in manifest['runs']:
            if row['tier'] != tier:
                continue
            path = ROOT / f'build/cpu{cpu:02}/results/{row["name"]}.log'
            command, coverage = advanced.run_command(manifest, row, binary)
            if coverage is not None:
                raise ValueError('backend campaign unexpectedly requests coverage')
            code = run_logged(command, path, row.get('timeout_seconds', 600))
            advanced.validate_log(manifest, row, path.read_text(), code)
            advanced.record_run(binary, path, None, [advanced.THIS, Path(__file__).resolve()],
                                'expected_failure' if row.get('standalone_fatal') else 'pass', command)
            print(f'PASS CPU{cpu} {row["name"]}', flush=True)
            stamp = json.loads(Path(str(path) + '.run.json').read_text())
            rows.append(dict(name=row['name'], kind='canonical', contract=row,
                             exit_code=code, command=stamp['command'],
                             expected_fatal=row.get('standalone_fatal'),
                             log=preserve(path, directory, 'logs/' + row['name'] + '.log'),
                             provenance=preserve(Path(str(path) + '.run.json'), directory,
                                                 'receipts/' + row['name'] + '.run.json'),
                             build_receipt=preserve(ROOT / stamp['build_manifest'], directory,
                                                    'receipts/' + tier + '.build.json'),
                             build_log=preserve(ROOT / f'build/cpu{cpu:02}/{tier}-build.log', directory,
                                                'logs/' + tier + '-build.log')))
    return rows, sources


def generation(args, directory: Path) -> tuple[list[dict], set[str]]:
    module = load_module('check-cpu09-generation')
    command = [sys.executable, str(ROOT / 'tools/check-cpu09-generation.py'),
               '--verilator', args.verilator, '--jobs', str(args.jobs)]
    driver_log = ROOT / 'build/cpu09/backlog/generation-driver.log'
    # The existing runner validates every current source/runner hash, each binary,
    # the exact isolated transformation, commands and both raw execution outcomes.
    # Reuse only a fully validated receipt; never adopt an unstamped binary.
    report_path = ROOT / 'build/cpu09/results/generation-mutation.json'
    try:
        report = module.validate_report(read_json(report_path))
        if report['verilator'] != subprocess.check_output([args.verilator, '--version'], text=True).strip():
            raise ValueError('generation compiler version changed')
        print('REUSE CPU9 validated generation mutation evidence', flush=True)
    except (OSError, ValueError, KeyError, TypeError):
        if run_logged(command, driver_log, 1800):
            raise ValueError(f'CPU9 generation mutation failed; see {relative(driver_log)}')
        report = module.validate_report(read_json(report_path))
    rows = []
    for case in report['cases']:
        row = dict(case)
        row.update(name='generation-' + case['id'], kind='generation', exit_code=case['run_exit_code'],
                   command=case['run_command'], expected_fatal=(None if case['id'] == 'baseline' else module.EXPECTED_FATAL),
                   log=preserve(ROOT / case['run_log'], directory, 'logs/generation-' + case['id'] + '.log'),
                   build_log=preserve(ROOT / case['build_log'], directory, 'logs/generation-' + case['id'] + '-build.log'))
        if case['id'] != 'baseline':
            row['isolated_mutant'] = preserve(ROOT / case['compiled_backend'], directory, 'mutants/slot-only.sv.txt')
        rows.append(row)
    sources = set(report['source_sha256']) | set(report['runner_sha256'])
    return rows, sources


def validate_receipts(cpu: int, row: dict, record: dict, manifest: dict) -> None:
    run = read_json(ROOT / row['provenance'])
    build = read_json(ROOT / row['build_receipt'])
    tier = row['contract']['tier']
    binary = f'build/cpu{cpu:02}/{tier}/' + manifest['tiers'][tier]['binary']
    expected_sources = {relative(p): record['source_hashes'][relative(p)] for p in evidence._sources(cpu, tier)}
    inputs = build['inputs']
    if (build.get('schema_version') != 1 or build.get('kind') != 'build' or
            inputs['cpu'] != cpu or inputs['tier'] != tier or
            inputs['source_hashes'] != expected_sources or inputs['dependency_hashes'] or
            inputs['uvm_home'] is not None or inputs['tool']['version'] != record['environment']['verilator']):
        raise ValueError('canonical build source inventory or identity differs from current campaign')
    if build['input_fingerprint'] != evidence._fingerprint(inputs):
        raise ValueError('canonical build input fingerprint mismatch')
    identity = {key: build[key] for key in ('binary', 'binary_sha256', 'input_fingerprint')}
    if (build['binary'] != binary or not re.fullmatch(r'[0-9a-f]{64}', build['binary_sha256']) or
            build['build_fingerprint'] != evidence._fingerprint(identity)):
        raise ValueError('canonical build identity fingerprint mismatch')
    runners = {p: record['source_hashes'][p] for p in (SELF, 'tools/advanced.py', 'tools/evidence.py')}
    command, _ = advanced.run_command(manifest, row['contract'], ROOT / binary)
    expected_result = 'expected_failure' if row['expected_fatal'] else 'pass'
    if (run.get('schema_version') != 1 or run.get('kind') != 'run' or run['cpu'] != cpu or run['tier'] != tier or
            run['binary'] != binary or run['build_manifest'] != binary + '.build.json' or
            run['log'] != f'build/cpu{cpu:02}/results/' + row['name'] + '.log' or
            run['log_sha256'] != digest(ROOT / row['log']) or run['result'] != expected_result or
            run['command'] != command or row['command'] != command or
            run['runner_hashes'] != runners or run['runner_fingerprint'] != evidence._fingerprint(runners) or
            run['coverage'] is not None or run['coverage_sha256'] is not None or
            row['exit_code'] != (1 if row['expected_fatal'] else 0)):
        raise ValueError('canonical run receipt identity, command, result, runner or coverage mismatch')
    if any(run[k] != build[k] for k in ('binary_sha256', 'input_fingerprint', 'build_fingerprint')):
        raise ValueError('canonical run was produced by a different build')
    if not (ROOT / row['log']).read_text().startswith('COMMAND ' + json.dumps(command) + '\n'):
        raise ValueError('canonical command differs from archived log')


def validate(cpu: int, record: dict) -> None:
    stage = f'cores/cpu{cpu:02}'
    if record.get('status') != 'pass' or record.get('cpu') != cpu or not record.get('rows'):
        raise ValueError('missing passing campaign')
    for path, value in {**record['source_hashes'], **record['artifact_hashes']}.items():
        actual = (ROOT / path).resolve()
        if not actual.is_relative_to(ROOT) or digest(actual) != value:
            raise ValueError(f'changed or missing archived input/artifact: {path}')
    if record['source_hashes'] != snapshot(cpu):
        raise ValueError('campaign source set was weakened, changed, or captured after a different build')
    manifest = advanced.read_manifest(cpu)
    artifact_fields = ('log', 'build_log', 'provenance', 'build_receipt', 'isolated_mutant')
    expected_artifacts = set()
    for row in record['rows']:
        keys = {'log', 'build_log'}
        if row['kind'] == 'canonical':
            keys |= {'provenance', 'build_receipt'}
        elif ((row['kind'] == 'matrix' and row['name'] != 'matrix-baseline') or
              (row['kind'] == 'generation' and row['id'] != 'baseline')):
            keys.add('isolated_mutant')
        if {k for k in artifact_fields if k in row} != keys:
            raise ValueError('missing or unexpected row artifact field')
        expected_artifacts.update(row[k] for k in keys)
    if set(record['artifact_hashes']) != expected_artifacts:
        raise ValueError('missing or unexpected archived artifact inventory')
    cells = {}
    names = []
    for row in record['rows']:
        names.append(row['name'])
        text = (ROOT / row['log']).read_text()
        if row['kind'] == 'matrix':
            variant = row['name'].removeprefix('matrix-')
            compiled, failure = matrix_variant(cpu, variant)
            if (row['expected_fatal'] != failure or
                    row['compiled_backend_sha256'] != hashlib.sha256(compiled.encode()).hexdigest()):
                raise ValueError('matrix compiled source or intended diagnostic differs from reviewed transformation')
            if failure and (ROOT / row['isolated_mutant']).read_text() != compiled:
                raise ValueError('archived matrix mutant differs from current reviewed transformation')
            for field, log_key in (('command', 'log'), ('build_command', 'build_log')):
                if not (ROOT / row[log_key]).read_text().startswith('COMMAND ' + json.dumps(row[field]) + '\n'):
                    raise ValueError('matrix command differs from archived log')
            if failure:
                exact_rejection(text, row['exit_code'], failure)
                if row['cells']:
                    raise ValueError('negative matrix contributes coverage')
            else:
                clean(text, row['exit_code'])
                parsed = matrix_cells(cpu, text)
                if parsed != row['cells']:
                    raise ValueError('matrix row cells differ from raw log')
                cells.update(parsed)
        elif row['kind'] == 'canonical':
            declared = next(r for r in manifest['runs'] if r['name'] == row['name'])
            if row['contract'] != declared or row['expected_fatal'] != declared.get('standalone_fatal'):
                raise ValueError('canonical run contract changed')
            validate_receipts(cpu, row, record, manifest)
            advanced.validate_log(manifest, declared, text, row['exit_code'])
            if row['expected_fatal']:
                cells[row['name'] + ':' + row['expected_fatal']] = 1
        elif row['kind'] == 'generation':
            module = load_module('check-cpu09-generation')
            if module.reuse_observation(text) != row['slot_reuse']:
                raise ValueError('missing physical-slot collision')
            if row['id'] == 'baseline':
                summary = module.positive(text, row['exit_code'], manifest['tiers']['unit-small'], 1)
                if summary != row['summary']:
                    raise ValueError('stale generation baseline summary')
            else:
                module.negative(text, row['exit_code'])
                original = (ROOT / stage / 'rtl/cpu09_backend.sv').read_text()
                if (ROOT / row['isolated_mutant']).read_text() != module.mutate(original):
                    raise ValueError('slot-only mutant is not the reviewed transformation')
                cells['missing_lifetime_comparison:actual_rtl_mutation'] = 1
        else:
            raise ValueError('unexpected campaign kind')
    want = [r['name'] for r in manifest['runs'] if r['tier'] in (('unit', 'unit-small') if cpu in (9, 10) else ('unit',))]
    if cpu == 8:
        want += ['matrix-baseline', 'matrix-ignore_waw']
    if cpu == 9:
        want += ['matrix-baseline', 'matrix-clear_integer', 'matrix-clear_fp', 'generation-baseline', 'generation-slot_only']
    if len(names) != len(set(names)) or set(names) != set(want):
        raise ValueError('campaign has missing, duplicate or unexpected runs')
    if record['cells'] != cells or record['defined'] != len(cells) or record['hit'] != len(cells) or record['unhit']:
        raise ValueError('campaign cell totals differ from parsed execution')


def run(cpu: int, args) -> None:
    directory = ROOT / f'cores/cpu{cpu:02}/verification/backlog'
    directory.mkdir(parents=True, exist_ok=True)
    before = snapshot(cpu)
    rows, sources = canonical(cpu, args, directory)
    if cpu in (8, 9):
        more, inputs = native(cpu, args, directory)
        rows += more;sources.update(inputs)
    if cpu == 9:
        more, inputs = generation(args, directory)
        rows += more;sources.update(inputs)
    if snapshot(cpu) != before:
        raise ValueError('source changed during the campaign; rerun from one coherent snapshot')
    cells = {}
    for row in rows:
        if row['kind'] == 'matrix' and not row['expected_fatal']:
            cells.update(row['cells'])
        elif row['kind'] == 'canonical' and row['expected_fatal']:
            cells[row['name'] + ':' + row['expected_fatal']] = 1
        elif row['kind'] == 'generation' and row['id'] == 'slot_only':
            cells['missing_lifetime_comparison:actual_rtl_mutation'] = 1
    artifacts = {row[key] for row in rows for key in ('log', 'build_log', 'provenance', 'build_receipt', 'isolated_mutant') if key in row}
    record = dict(schema_version=1, cpu=cpu, status='pass', rows=rows,
                  source_hashes=before,
                  artifact_hashes={p: digest(ROOT / p) for p in sorted(artifacts)},
                  environment={'CXXFLAGS': os.environ.get('CXXFLAGS', ''), 'verilator': subprocess.check_output([args.verilator, '--version'], text=True).strip()},
                  cells=cells, defined=len(cells), hit=len(cells), unhit=[],
                  scope='Finite named backend interaction/checker obligations only; no formal, full ISA, OS or stage-graduation claim.')
    validate(cpu, record)
    (directory / 'results.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
    print(f'PASS CPU{cpu} backlog: {len(rows)} accepted outcomes, {len(cells)} measured cells', flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'check'))
    parser.add_argument('--cpu', type=int, choices=(8, 9, 10), action='append')
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--verilator', default=str(ROOT / '.tools/python/verilator/bin/verilator'))
    args = parser.parse_args()
    args.uvm_home = str(ROOT / '.tools/uvm')
    args.verilator_coverage = str(Path(args.verilator).with_name('verilator_coverage'))
    os.environ['CXXFLAGS'] = '-std=c++20'
    os.chdir(ROOT)
    try:
        for cpu in args.cpu or (8, 9, 10):
            if args.action == 'run':
                run(cpu, args)
            else:
                record = json.loads((ROOT / f'cores/cpu{cpu:02}/verification/backlog/results.json').read_text())
                validate(cpu, record)
                print(f'PASS CPU{cpu} archived backlog evidence: {len(record["rows"])} outcomes, {record["defined"]} cells')
        return 0
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
        print('FAIL backlog:', exc, file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())

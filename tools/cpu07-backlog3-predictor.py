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
SELF = 'tools/cpu07-backlog3-predictor.py'
GENERATOR = 'tools/cpu08-10-backlog3-bench.py'
TESTS = 'tools/cpu07-test-backlog3-predictor.py'
SCOPE = 'Production CPU7 predictor and compressed decoder with independent table, token, counter and queue-based RAS oracle; finite BTB/RAS interaction evidence, not full frontend, core, ISA or formal closure.'


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fingerprint(value) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def relative(path: Path) -> str:
    return path.resolve().relative_to(ROOT).as_posix()


def read_json(path: Path):
    return json.loads(path.read_text())


def generated_template() -> str:
    spec = importlib.util.spec_from_file_location('backlog3_bench_template', ROOT / GENERATOR)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.TEMPLATE


def compile_sources(cpu: int) -> list[str]:
    return ['cores/cpu07/rtl/cpu07_pkg.sv','cores/cpu07/rtl/cpu07_pairing.sv',
            'cores/cpu07/rtl/cpu07_predictor.sv','cores/cpu07/rtl/rv64c_decode.sv',
            'cores/cpu07/verification/backlog3/cpu07_backlog3_predictor_tb.sv']


def snapshot(cpu: int) -> dict[str,str]:
    sources=set(compile_sources(cpu))|{SELF,TESTS,'cores/cpu07/verification/contract.md',
            'cores/cpu07/verification.md','cores/cpu07/verification/backlog3/README.md'}
    return {name:digest(ROOT/name) for name in sorted(sources)}


def expected_cells(cpu: int) -> dict[str,set[str]]:
    return {'CPU07-V009':{
        f'index={index}:length={length}:old={old}:alias={alias}:actual={actual}:outcome={outcome}:target={target}'
        for index in range(16) for length in (2,4) for old in range(3) for alias in range(3)
        for actual in range(3) for outcome in range(2)
        if (actual==0 and outcome==0) or actual==1 or (actual==2 and outcome==1) for target in range(2)},
        'CPU07-V010':{f'depth={depth}:jal={jal}:rd={rd}:rs1={rs1}:length={length}:cancel={cancel}'
        for depth in range(11) for jal in range(2) for rd in range(4) for rs1 in range(4) if jal==0 or rs1==0
        for length in (2,4) if length==4 or (jal==0 and rd in (0,1) and rs1!=0) or (jal==1 and rd==0) for cancel in range(4)}}


def positive(cpu: int,text: str,code: int) -> tuple[dict,dict]:
    if code!=0 or re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL)',text,re.M):raise ValueError('predictor campaign failed')
    if len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$',text,re.M))!=1:raise ValueError('missing normal finish')
    cells={identity:{} for identity in expected_cells(cpu)};previous=(0,0,0)
    pattern=r'^CPU07_BACKLOG3_PREDICTOR_CELL id=(CPU07-V\d{3}) key=(\S+) checks=(\d+) lookups=(\d+) resolutions=(\d+)$'
    matches=list(re.finditer(pattern,text,re.M))
    if len(matches)!=len(re.findall('^CPU07_BACKLOG3_PREDICTOR_CELL',text,re.M)):raise ValueError('malformed predictor cell')
    for match in matches:
        identity,key=match[1],match[2];values=tuple(int(match[k]) for k in (3,4,5))
        if identity not in cells or key in cells[identity] or any(a<=b for a,b in zip(values,previous)):raise ValueError('nonmonotonic/repeated predictor cell')
        previous=values;cells[identity][key]=1
    if {identity:set(group) for identity,group in cells.items()}!=expected_cells(cpu):raise ValueError('missing or unexpected predictor cell')
    summaries=re.findall(r'^CPU07_BACKLOG3_PREDICTOR_PASS cells=(\d+) checks=(\d+) lookups=(\d+) resolutions=(\d+) stale=(\d+)$',text,re.M)
    if len(summaries)!=1:raise ValueError('missing predictor summary')
    values=list(map(int,summaries[0]));summary=dict(zip(('cells','checks','lookups','resolutions','stale'),values))
    if values[0]!=sum(len(x) for x in expected_cells(cpu).values()) or any(a<b for a,b in zip(values[1:4],previous)) or values[4]==0:raise ValueError('predictor summary disagrees')
    return cells,summary


def negative(text: str,code: int,diagnostic: str) -> None:
    fatals=re.findall(r'^\[\d+\] %Fatal: ([^\n]+)$',text,re.M);errors=re.findall(r'^%Error: ([^\n]+)$',text,re.M)
    if code!=1 or len(fatals)!=1 or len(errors)!=1 or text.count('%Fatal:')!=1:raise ValueError('predictor negative outcome')
    match=re.match(r'([^:]+):(\d+): Assertion failed in cpu07_backlog3_predictor_tb.independent_predictor_oracle(?:\.[^: ]+)?: '+re.escape(diagnostic)+r'(?:\s|$)',fatals[0])
    if not match or not errors[0].endswith(match[1]+':'+match[2]+': Verilog $stop') or re.search(r'BACKLOG3_PREDICTOR_(?:CELL|PASS)',text):raise ValueError('predictor negative did not hit expected checker before coverage')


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
            '-j', str(jobs), '--top-module', f'cpu{cpu:02}_backlog3_predictor_tb',
            '--Mdir', str(origin / f'build/cpu{cpu:02}/backlog3predictor/obj'), '-o', 'sim',
            '-I' + str(origin / stage / 'verification/backlog3'), *[str(origin / p) for p in compile_sources(cpu)]]


def cases(cpu: int) -> list[dict]:
    return [dict(name='baseline',args=[],diagnostic=None),
            dict(name='wrong-target-observer',args=['+MUTATE=target'],diagnostic='CPU07_PREDICTOR_LOOKUP'),
            dict(name='wrong-stack-observer',args=['+MUTATE=stack'],diagnostic='CPU07_B3_STACK')]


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
    binary = str(origin / f'build/cpu{cpu:02}/backlog3predictor/obj/sim')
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
    flat={identity+'/'+key:value for identity,group in all_cells.items() for key,value in group.items()}
    if (record['cells'] != flat or record['defined'] != len(flat) or
            record['hit'] != record['defined'] or record['unhit']):
        raise ValueError('campaign totals differ from exact observed requirement cells')


def run(cpu: int, args) -> None:
    before = snapshot(cpu)
    stage = f'cores/cpu{cpu:02}'
    directory = ROOT / stage / 'verification/backlog3'
    work = ROOT / f'build/cpu{cpu:02}/backlog3predictor'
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
        print(f'BUILD CPU{cpu} backlog3', flush=True)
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
        print(f'REUSE CPU{cpu} source-valid backlog3 binary', flush=True)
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
            record['cells'] = {identity+'/'+key:value for identity,group in cells.items() for key,value in group.items()}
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
        print(f'PASS CPU{cpu} backlog3 {case["name"]}', flush=True)
    if before != snapshot(cpu):
        raise ValueError('source changed during campaign')
    artifacts = {record['build_log'], record['build_receipt']}
    artifacts.update(row[key] for row in record['rows'] for key in ('log', 'receipt'))
    record.update(artifact_hashes={p: digest(ROOT / p) for p in sorted(artifacts)},
                  defined=len(record['cells']),
                  hit=len(record['cells']), unhit=[])
    validate(cpu, record)
    (directory / 'results.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
    print(f'PASS CPU{cpu} backlog3 archive: {len(record["requirements"])} requirements, {record["defined"]} cells', flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'check'))
    parser.add_argument('--cpu', type=int, choices=(7,), action='append')
    parser.add_argument('--jobs', type=int, choices=(1, 2), default=2)
    parser.add_argument('--verilator', default=str(ROOT / '.tools/python/verilator/bin/verilator'))
    args = parser.parse_args()
    os.chdir(ROOT)
    try:
        for cpu in args.cpu or (7,):
            if args.action == 'run':
                run(cpu, args)
            else:
                record = read_json(ROOT / f'cores/cpu{cpu:02}/verification/backlog3/results.json')
                validate(cpu, record)
                print(f'PASS CPU{cpu} archived backlog3: {len(record["requirements"])} requirements, {record["defined"]} measured cells')
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
        print('FAIL backlog3:', exc, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

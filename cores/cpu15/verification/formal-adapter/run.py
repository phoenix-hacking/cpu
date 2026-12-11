#!/usr/bin/env python3
"""Execute or inspect source-bound, CPU15 physical-adapter actual-RTL formal evidence."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import signal
import stat
import subprocess
import sys
import time
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
FORMAL = 'cores/cpu15/verification/formal-adapter'
BUILD = 'build/cpu15/formal-adapter'
CERTIFICATE = HERE / 'evidence.json'
ARCHIVE = HERE / 'evidence-run.zip'
PIN_DIRECTORY = 'cores/cpu14/verification/formal'
RTL_INPUTS = (
    'cores/cpu05/rtl/cpu05_pkg.sv',
    'cores/cpu14/rtl/cpu14_scalable_pkg.sv',
    'cores/cpu15/rtl/integrated/cpu15_integration_pkg.sv',
    'cores/cpu15/rtl/runahead_integrated/cpu15_runahead_system_pkg.sv',
    'cores/cpu15/rtl/runahead/cpu15_runahead_credits.sv',
    'cores/cpu15/rtl/runahead_integrated/cpu15_runahead_adapter.sv',
)
SOURCES = RTL_INPUTS + (
    'cores/cpu15/rtl/runahead_integrated/engine-contract.md',
    FORMAL + '/formal_adapter.sv', FORMAL + '/cases.json',
    FORMAL + '/run.py', FORMAL + '/README.md', FORMAL + '/toolchain.json', FORMAL + '/tool.py',
    FORMAL + '/test_archive.py',
    PIN_DIRECTORY + '/requirements-linux-x86_64.txt',
    PIN_DIRECTORY + '/bootstrap.sh', PIN_DIRECTORY + '/counter_concat_regression.smt2',
)


class EvidenceError(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise EvidenceError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_hash(path):
    return digest(Path(path).read_bytes())


def write_json(path, value):
    Path(path).write_text(json.dumps(value, sort_keys=True, indent=2) + '\n')


def source_hashes(root):
    result = {}
    for name in SOURCES:
        path = root / name
        require(path.is_file() and not path.is_symlink(), 'missing or nonregular source: ' + name)
        result[name] = file_hash(path)
    return result


def manifest(root):
    data = json.loads((root / FORMAL / 'cases.json').read_text())
    require(data.get('schema_version') == 1 and data.get('scope') == 'actual_runahead_adapter_rtl',
            'unsupported formal manifest')
    cases = data.get('cases', [])
    require([c['name'] for c in cases] == ['adapter-safety', 'canceled-fill-negative'],
            'missing or extra formal cases')
    require([c['bound'] for c in cases] == [12, 10] and
            [c['negative'] for c in cases] == [False, True], 'changed case bounds or roles')
    for case in cases:
        for names_key, count_key in (('assertion_names', 'assertions'), ('cover_names', 'covers')):
            names = case[names_key]
            require(len(names) == len(set(names)) == case[count_key] and
                    all(re.fullmatch(r'[A-Za-z_][A-Za-z_0-9]*', name) for name in names),
                    'invalid named property inventory')
        require(case['production_assertions'] == 10, 'changed production assertion inventory')
    require(cases[1]['assertion_names'] == cases[0]['assertion_names'] and
            cases[1]['cover_names'] == cases[0]['cover_names'] and
            cases[1]['failed_assertion'] == 'formal_fill_valid',
            'negative control changed adapter checker properties')
    return cases


def environment():
    env = os.environ.copy()
    env['PYTHONPATH'] = str(ROOT / '.tools/formal')
    env['PATH'] = str(ROOT / '.tools/formal/bin') + os.pathsep + env.get('PATH', '')
    env['LC_ALL'] = 'C'
    return env


def tool_identity(env):
    base = ROOT / '.tools/formal'
    paths = [base / 'bin/z3', base / 'yowasp_runtime/__init__.py']
    for pattern in ('z3/lib/*.so', 'yowasp_yosys/*.wasm', 'yowasp_yosys/*.py',
                    'yowasp_yosys/share/python3/*.py', 'wasmtime/linux-x86_64/*.so'):
        paths.extend(base.glob(pattern))
    require(any(p.suffix == '.wasm' for p in paths), 'bootstrap pinned formal tools first')
    require(all(p.is_file() for p in paths), 'missing formal tool file')
    data = {'files': {p.relative_to(ROOT).as_posix(): file_hash(p) for p in sorted(set(paths))},
            'python': sys.version}
    for key, command in (('yosys', ['python3', FORMAL + '/tool.py', 'yosys', '--version']),
                         ('z3', ['.tools/formal/bin/z3', '--version'])):
        data[key] = subprocess.check_output(command, cwd=ROOT, env=env, text=True).strip()
    validate_tools(data)
    return data


def validate_tools(data, root=None):
    require(set(data) == {'files', 'python', 'yosys', 'z3'}, 'changed tool identity schema')
    require(data['yosys'].startswith('Yosys 0.71 (git sha1 b4c586fd3,') and
            data['z3'] == 'Z3 version 4.15.4 - 64 bit', 'unexpected Yosys or Z3 release')
    required = {'.tools/formal/bin/z3', '.tools/formal/yowasp_runtime/__init__.py'}
    require(required <= set(data['files']) and
            any(p.endswith('.wasm') for p in data['files']) and
            any(p.endswith('/smtio.py') for p in data['files']), 'incomplete tool-file identity')
    require(all(re.fullmatch(r'[0-9a-f]{64}', v) for v in data['files'].values()), 'bad tool digest')
    pins = json.loads(((Path(root) if root is not None else ROOT) / FORMAL / 'toolchain.json').read_text())
    require(pins == {key: data[key] for key in ('files', 'yosys', 'z3')},
            'tool file cohort differs from the source-bound pinned toolchain')


def mutation(case, root):
    text = (root / case['rtl']).read_text()
    old = case['mutation_from']
    require(text.count(old) == 1, 'mutation anchor is absent or ambiguous')
    return text.replace(old, case['mutation_to'], 1).encode()


def commands(case):
    out = BUILD + '/' + case['name']
    rtl = out + '/mutant.sv' if case['negative'] else case['rtl']
    script = ('read_slang --threads 1 --allow-use-before-declare --top ' + case['top'] +
              ' -D FORMAL -D SYNTHESIS ' + ' '.join(rtl if name == case['rtl'] else name for name in RTL_INPUTS) + ' ' + FORMAL + '/' + case['harness'] +
              '; opt -full; memory_map; opt -full; wreduce; opt -full; async2sync; '
              'dffunmap; opt_clean; write_smt2 -wires ' + out + '/model.smt2')
    base = ['python3', FORMAL + '/tool.py', 'smtbmc', '-s', 'z3', '--unroll', '--logic',
            'QF_BV', '-t', str(case['bound']), '--presat', '--noprogress']
    result = {'elaborate': ['python3', FORMAL + '/tool.py', 'yosys', '-Q', '-q', '-p', script]}
    if case['negative']:
        result['negative'] = base + ['--dump-vcd', out + '/failure.vcd', '--dump-smt2',
                                     out + '/negative-query.smt2', out + '/model.smt2']
    else:
        result['safety'] = base + ['--dump-vcd', out + '/failure.vcd', '--dump-smt2',
                                   out + '/safety-query.smt2', out + '/model.smt2']
        result['cover'] = base + ['-c', '--dump-vcd', out + '/cover-%.vcd', '--dump-smt2',
                                  out + '/cover-query.smt2', out + '/model.smt2']
    return result


def invoke(command, log_name, env, timeout, expected=0):
    path = ROOT / log_name
    path.parent.mkdir(parents=True, exist_ok=True)
    start = time.monotonic()
    with path.open('wb') as output:
        process = subprocess.Popen(command, cwd=ROOT, env=env, stdout=output,
                                   stderr=subprocess.STDOUT, start_new_session=True)
        try:
            code = process.wait(timeout=timeout)
        except (subprocess.TimeoutExpired, KeyboardInterrupt):
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()
            raise EvidenceError('formal execution interrupted or timed out: ' + log_name)
    require(code == expected, f'formal command exit {code}, expected {expected}: {log_name}')
    return {'command': command, 'exit_code': code, 'log': log_name,
            'log_sha256': file_hash(path), 'seconds': round(time.monotonic() - start, 6)}


def bytes_record(path):
    raw = (ROOT / path).read_bytes()
    return {'path': path, 'sha256': digest(raw), 'bytes': len(raw)}


def preflight_command():
    return ['.tools/formal/bin/z3', '-smt2', PIN_DIRECTORY + '/counter_concat_regression.smt2']


def witness_states(raw, top, reached_step):
    """Decode the pinned SMTBMC VCD's clocked states, excluding its trailing tick."""
    scope, names, widths, states = [], {}, {}, []
    timestamp = -1
    definitions_done = False
    for line in raw.decode().splitlines():
        words = line.split()
        if words[:1] == ['$scope']:
            scope.append(words[2])
        elif words[:1] == ['$upscope']:
            require(bool(scope), 'unbalanced VCD scope')
            scope.pop()
        elif words[:1] == ['$var']:
            code = words[3]
            require(code not in names, 'duplicate VCD signal code')
            names[code] = '.'.join(scope + [words[4]])
            widths[code] = int(words[2])
        elif words[:1] == ['$enddefinitions']:
            require(not scope and not definitions_done, 'unbalanced VCD definitions')
            definitions_done = True
        elif line.startswith('#'):
            next_timestamp = int(line[1:])
            require(definitions_done and next_timestamp > timestamp, 'nonmonotonic VCD time')
            timestamp = next_timestamp
        elif line.startswith('b'):
            bits, code = line[1:].split()
            require(definitions_done and code in names and
                    re.fullmatch(r'[01xz]+', bits) and len(bits) <= widths[code],
                    'invalid VCD vector update')
            if names[code] == 'smt_step':
                require(re.fullmatch(r'[01]+', bits) and int(bits, 2) == len(states) and
                        timestamp == 10 * len(states), 'missing or reordered concrete SMT step')
                states.append({})
            elif names[code].startswith(top + '.'):
                require(bool(states), 'VCD values precede its first SMT step')
                states[-1][names[code][len(top) + 1:]] = bits
    require(definitions_done and len(states) == reached_step + 2,
            'witness does not span the reported reach/failure step and trailing tick')

    def value(state, name):
        bits = state.get(name, '')
        require(re.fullmatch(r'[01]+', bits), 'missing or nonconcrete witness signal: ' + name)
        return int(bits, 2)

    for step, state in enumerate(states[:-1]):
        require(value(state, 'cycle') == step, 'witness cycle differs from concrete SMT step')
        if step == 0:
            require(value(state, 'rst_n') == 0 and value(state, 'formal_seen') == 0,
                    'witness lacks the required initial reset')
        else:
            previous = states[step - 1]
            expected_seen = value(previous, 'formal_seen')
            if value(previous, 'rst_n'):
                expected_seen |= value(previous, 'goals')
            require(value(state, 'formal_seen') == expected_seen,
                    'witness goal accumulator does not follow clocked observations')
    return states[:-1], value


def read_case(case, record, tools, hashes, reader, root):
    out = BUILD + '/' + case['name']
    require(set(record) == {'case', 'sources', 'tools', 'steps', 'artifacts', 'status'},
            'changed case receipt schema')
    require(record['case'] == case and record['sources'] == hashes and record['tools'] == tools,
            'stale case inputs or tool cohort')
    require(record['status'] == ('expected_failure' if case['negative'] else 'pass'), 'unaccepted case')
    expected = commands(case)
    require(set(record['steps']) == set(expected), 'missing or extra case commands')
    artifact_names = [a['path'] for a in record['artifacts']]
    require(len(artifact_names) == len(set(artifact_names)), 'duplicate case artifacts')
    for artifact in record['artifacts']:
        require(set(artifact) == {'path', 'sha256', 'bytes'}, 'changed artifact schema')
        raw = reader(artifact['path'])
        require(len(raw) == artifact['bytes'] and digest(raw) == artifact['sha256'],
                'changed raw formal artifact: ' + artifact['path'])

    logs = {}
    expected_files = {out + '/model.smt2'}
    for phase, command in expected.items():
        step = record['steps'][phase]
        expected_code = 1 if phase == 'negative' else 0
        log_path = out + '/' + phase + '.log'
        require(set(step) == {'command', 'exit_code', 'log', 'log_sha256', 'seconds'} and
                step['command'] == command and step['exit_code'] == expected_code and
                step['log'] == log_path, 'changed command, bound, phase or expected exit')
        raw = reader(log_path)
        require(digest(raw) == step['log_sha256'], 'changed command log')
        logs[phase] = raw.decode()
        expected_files.add(log_path)
        if phase != 'elaborate':
            query_path = out + '/' + phase + '-query.smt2'
            expected_files.add(query_path)
            query = reader(query_path).decode()
            require('(check-sat)' in query and '(set-logic QF_BV)' in query,
                    'missing actual solver query stream')
            require(logs[phase].count('Solver: z3') == 1 and
                    not re.search(r'Status: (PREUNSAT|UNKNOWN)|Traceback|Unexpected EOF', logs[phase]),
                    'solver did not execute the expected supported flow')

    model = reader(out + '/model.smt2').decode()
    require('(Array ' not in model and re.search(r'^; yosys-smt2-module ' + case['top'] + r'$', model, re.M),
            'wrong top or unmapped array model')
    named_assertions = re.findall(r'^; yosys-smt2-assert (\d+) (formal_\S+)$', model, re.M)
    production_assertions = re.findall(r'^; yosys-smt2-assert (\d+) (\$\S+) (\S+)$', model, re.M)
    covers = re.findall(r'^; yosys-smt2-cover (\d+) (\S+)$', model, re.M)
    require(sorted(name for _, name in named_assertions) == sorted(case['assertion_names']) and
            len(production_assertions) == case['production_assertions'] and
            sorted(int(i) for i, *_ in named_assertions + production_assertions) ==
                list(range(case['assertions'] + case['production_assertions'])),
            'changed named or production assertion inventory')
    production_source = out + '/mutant.sv' if case['negative'] else case['rtl']
    require(all(location.startswith(production_source + ':') for _, _, location in production_assertions),
            'production assertion belongs to an unexpected source')
    require(sorted(name for _, name in covers) == sorted(case['cover_names']) and
            sorted(int(i) for i, _ in covers) == list(range(case['covers'])),
            'changed actual model cover inventory')

    if case['negative']:
        expected_files.add(out + '/mutant.sv')
        require(reader(out + '/mutant.sv') == mutation(case, root), 'changed negative RTL mutation')
        log = logs['negative']
        require(log.count('Status: FAILED') == 1 and 'Status: PASSED' not in log,
                'negative control did not fail')
        failed = re.findall(r'Assert failed in (.+)', log)
        require(failed == [case['top'] + ': ' + case['failed_assertion']],
                'negative failed an unrelated or multiple assertion')
        checked_steps = []
        for kind in ('assumptions', 'assertions'):
            steps = [int(x) for x in re.findall('Checking ' + kind + r' in step (\d+)\.\.', log)]
            require(steps == list(range(len(steps))) and 1 < len(steps) <= case['bound'],
                    'negative has no complete bounded failure prefix')
            checked_steps.append(steps)
        require(checked_steps[0] == checked_steps[1], 'mismatched negative check prefixes')
        emitted = re.findall(r'Writing trace to VCD file: (.+)', log)
        require(emitted == [out + '/failure.vcd'], 'missing exact negative witness')
        expected_files.update(emitted)
        states, value = witness_states(reader(emitted[0]), case['top'], checked_steps[0][-1])
        sampled = states[-2]  # Clocked assertion failure is visible one SMT state later.
        require(value(sampled, 'rst_n') and value(sampled, 'response_fire') and
                value(sampled, 'response_index') == 2 and value(sampled, 'expected_killed') and
                not value(sampled, 'response_error_i') and value(sampled, 'fill_valid') and
                not value(sampled, 'expected_fill'),
                'negative witness does not install canceled exploratory data')
        require(any(value(state, 'rst_n') and value(state, 'goals') & (1 << 4)
                    for state in states[:-1]), 'negative lacks accepted canceled-response drainage')

    else:
        for phase in ('safety', 'cover'):
            require(logs[phase].count('Status: PASSED') == 1 and
                    not re.search(r'Status: FAILED|Unreached cover', logs[phase]),
                    'incomplete positive result')
        for kind in ('assumptions', 'assertions'):
            steps = [int(x) for x in re.findall('Checking ' + kind + r' in step (\d+)\.\.', logs['safety'])]
            require(steps == list(range(case['bound'])), 'incomplete positive safety bound')
        reached = re.findall(r'Reached cover statement in step (\d+) at (.+)', logs['cover'])
        require(len(reached) == case['covers'] and
                {location for _, location in reached} ==
                {case['top'] + ': ' + name for name in case['cover_names']} and
                all(int(step) < case['bound'] for step, _ in reached), 'missing concrete cover goal')
        emitted = re.findall(r'Writing trace to VCD file: (.+)', logs['cover'])
        require(emitted and len(emitted) == len(set(emitted)) and
                all(re.fullmatch(re.escape(out) + r'/cover-\d+\.vcd', p) for p in emitted),
                'bad cover witness inventory')
        expected_files.update(emitted)
        pending = []
        for line in logs['cover'].splitlines():
            hit = re.search(r'Reached cover statement in step (\d+) at (.+)', line)
            output = re.search(r'Writing trace to VCD file: (.+)', line)
            if hit:
                pending.append((int(hit[1]), hit[2]))
            if output:
                require(pending and len({step for step, _ in pending}) == 1,
                        'witness has no matching reached cover event')
                reached_step = pending[0][0]
                states, value = witness_states(reader(output[1]), case['top'], reached_step)
                require(reached_step > 0, 'cover witness precedes reset release')
                for _, location in pending:
                    name = location.removeprefix(case['top'] + ': ')
                    mask = 1 << case['cover_names'].index(name)
                    require(value(states[-2], 'rst_n') and
                            value(states[-2], 'goals') & mask and
                            value(states[-1], 'formal_seen') & mask,
                            'witness does not exercise its exact clocked cover goal')
                pending.clear()
        require(not pending, 'reached cover has no concrete emitted witness')
    require(set(artifact_names) == expected_files, 'missing or extra raw case artifacts')
    return expected_files


def summary_for(cases):
    positive = [case for case in cases if not case['negative']]
    return {'primary_safety_cases': len(positive),
            'primary_safety_assertions': sum(case['assertions'] for case in positive),
            'retained_production_assertions': sum(case['production_assertions'] for case in positive),
            'reached_cover_goals': sum(case['covers'] for case in positive),
            'exact_checker_negatives': sum(case['negative'] for case in cases),
            'state_bounds': {case['name']: case['bound'] for case in cases}}


def validate(certificate_path=None, archive_path=None, source_root=None):
    """Recompute acceptance from preserved bytes, without installed proof tools."""
    root = Path(source_root).resolve() if source_root is not None else ROOT
    certificate_path = Path(certificate_path) if certificate_path is not None else CERTIFICATE
    archive_path = Path(archive_path) if archive_path is not None else ARCHIVE
    cert = json.loads(certificate_path.read_text())
    require(set(cert) == {'schema_version', 'status', 'scope', 'source_hashes', 'tools',
                         'preflight', 'cases', 'summary', 'archive'}, 'changed certificate schema')
    require(cert['schema_version'] == 1 and cert['status'] == 'pass' and
            cert['scope'] == 'actual_runahead_adapter_rtl', 'unaccepted formal certificate')
    hashes = source_hashes(root)
    require(cert['source_hashes'] == hashes, 'stale current formal source bytes')
    cases = manifest(root)
    require(cert['cases'] == [case['name'] for case in cases], 'wrong certified case inventory')
    validate_tools(cert['tools'], root)
    archive_raw = archive_path.read_bytes()
    require(set(cert['archive']) == {'sha256', 'bytes', 'members'} and
            digest(archive_raw) == cert['archive']['sha256'] and
            len(archive_raw) == cert['archive']['bytes'], 'changed raw formal archive')
    with zipfile.ZipFile(archive_path) as archive:
        infos = archive.infolist()
        names = [info.filename for info in infos]
        require(len(names) == len(set(names)), 'duplicate ZIP member')
        for info in infos:
            path = PurePosixPath(info.filename)
            require(not info.is_dir() and not path.is_absolute() and
                    '..' not in path.parts and '\\' not in info.filename and
                    path.as_posix() == info.filename and not info.flag_bits & 1,
                    'unsafe or encrypted ZIP member')
            kind = stat.S_IFMT(info.external_attr >> 16)
            require(kind in (0, stat.S_IFREG), 'nonregular ZIP member')
        records = cert['archive']['members']
        require(set(records) == set(names), 'changed certificate/member inventory')
        for name in names:
            raw = archive.read(name)
            require(records[name] == {'sha256': digest(raw), 'bytes': len(raw)},
                    'changed member bytes: ' + name)
        for name, expected_hash in hashes.items():
            require(digest(archive.read(name)) == expected_hash, 'source snapshot differs from checkout')
        expected = set(SOURCES)
        preflight = cert['preflight']
        preflight_path = BUILD + '/preflight.log'
        require(preflight['command'] == preflight_command() and preflight['exit_code'] == 0 and
                preflight['log'] == preflight_path and
                digest(archive.read(preflight_path)) == preflight['log_sha256'] and
                archive.read(preflight_path).decode().strip() == 'unsat', 'failed solver preflight')
        expected.add(preflight_path)
        for case in cases:
            receipt_path = BUILD + '/' + case['name'] + '/result.json'
            record = json.loads(archive.read(receipt_path))
            expected.add(receipt_path)
            expected |= read_case(case, record, cert['tools'], hashes, archive.read, root)
        require(set(names) == expected, 'missing or unqualified archive member')
    summary = summary_for(cases)
    require(cert['summary'] == summary, 'incorrect formal count summary')
    return summary


def execute(timeout):
    cases = manifest(ROOT)
    hashes = source_hashes(ROOT)
    env = environment()
    tools = tool_identity(env)
    (ROOT / BUILD).mkdir(parents=True, exist_ok=True)
    preflight = invoke(preflight_command(), BUILD + '/preflight.log', env, min(timeout, 60))
    require((ROOT / preflight['log']).read_text().strip() == 'unsat', 'failed arithmetic solver control')
    members = set(SOURCES) | {preflight['log']}
    for case in cases:
        out = ROOT / BUILD / case['name']
        if out.exists():
            shutil.rmtree(out)
        out.mkdir(parents=True)
        if case['negative']:
            (out / 'mutant.sv').write_bytes(mutation(case, ROOT))
        record = {'case': case, 'sources': hashes, 'tools': tools, 'steps': {}, 'artifacts': [],
                  'status': 'expected_failure' if case['negative'] else 'pass'}
        print('CPU15_ADAPTER_FORMAL_START ' + case['name'], flush=True)
        for phase, command in commands(case).items():
            record['steps'][phase] = invoke(command, out.relative_to(ROOT).as_posix() + '/' + phase + '.log',
                                             env, timeout, 1 if phase == 'negative' else 0)
        paths = sorted(path for path in out.iterdir() if path.is_file())
        record['artifacts'] = [bytes_record(path.relative_to(ROOT).as_posix()) for path in paths]
        read_case(case, record, tools, hashes, lambda name: (ROOT / name).read_bytes(), ROOT)
        write_json(out / 'result.json', record)
        members.update(path.relative_to(ROOT).as_posix() for path in out.iterdir() if path.is_file())
        print('CPU15_ADAPTER_FORMAL_CASE_PASS ' + case['name'], flush=True)
    require(source_hashes(ROOT) == hashes and tool_identity(env) == tools,
            'source or tools changed during the formal execution cohort')
    records = {name: {'sha256': file_hash(ROOT / name), 'bytes': (ROOT / name).stat().st_size}
               for name in sorted(members)}
    with zipfile.ZipFile(ARCHIVE, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name in sorted(members):
            archive.write(ROOT / name, name)
    cert = {'schema_version': 1, 'status': 'pass', 'scope': 'actual_runahead_adapter_rtl',
            'source_hashes': hashes, 'tools': tools, 'preflight': preflight,
            'cases': [case['name'] for case in cases], 'summary': summary_for(cases),
            'archive': {'sha256': file_hash(ARCHIVE), 'bytes': ARCHIVE.stat().st_size, 'members': records}}
    write_json(CERTIFICATE, cert)
    result = validate()
    print('CPU15_ADAPTER_FORMAL_PASS ' + json.dumps(result, sort_keys=True), flush=True)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['run', 'validate'])
    parser.add_argument('--timeout', type=int, default=300)
    parser.add_argument('--certificate')
    parser.add_argument('--archive')
    parser.add_argument('--source-root')
    args = parser.parse_args()
    try:
        if args.command == 'run':
            require(args.timeout > 0 and not any((args.certificate, args.archive, args.source_root)),
                    'run requires a positive timeout and canonical output paths')
            execute(args.timeout)
        else:
            result = validate(args.certificate, args.archive, args.source_root)
            print('CPU15_ADAPTER_FORMAL_ARCHIVE_PASS ' + json.dumps(result, sort_keys=True), flush=True)
    except (EvidenceError, OSError, KeyError, TypeError, ValueError, zipfile.BadZipFile) as error:
        print('CPU15_ADAPTER_FORMAL_FAIL ' + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

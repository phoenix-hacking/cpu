#!/usr/bin/env python3
"""Execute and portably check the missing CPU06-V011 failed-quiesce retry evidence."""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
from pathlib import Path
import re
import resource
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SELF = 'tools/cpu06-backlog3-retry.py'
DIRECTORY = 'cores/cpu06/verification/backlog3/retry'
OUT = ROOT / DIRECTORY
TOP = 'cpu06_quiesce_retry_tb'
BENCH = 'cores/cpu06/tb/' + TOP + '.sv'
ORIGINAL = 'cores/cpu06/rtl/cpu06_fabric.sv'
MUTANT = DIRECTORY + '/mutant/cpu06_fabric.sv'
OLD = 'quiesce_error_o[hart_q]<=1; quiescing_q<=0; state_q<=IDLE;'
NEW = 'quiesce_done_o[hart_q]<=1; quiescing_q<=0; state_q<=IDLE;'
FATAL = 'CPU06_QUIESCE_FALSE_COMPLETE'
SOURCES = [f'cores/cpu06/rtl/{name}.sv' for name in
           ['cpu05_pkg', 'cpu05_l2', 'cpu06_pkg', 'cpu06_l1', 'cpu06_fabric']] + [BENCH]
TIMINGS = [(1, 0), (42, 7), (257, 31)]


def need(condition, message):
    if not condition:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def rel(path):
    return Path(path).relative_to(ROOT).as_posix()


def dump(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + '\n')


def inputs():
    names = SOURCES + [SELF, DIRECTORY + '/README.md',
                       'cores/cpu06/verification/contract.md']
    return {name: sha(ROOT / name) for name in sorted(names)}


def selected(variant):
    return [MUTANT if variant == 'false_complete' and name == ORIGINAL else name
            for name in SOURCES]


def generation(variant, tool, directory):
    return [tool, '--cc', '--exe', '--main', '--timing', '--assert', '-Wall',
            '-Wno-PINMISSING', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM',
            '-Wno-PINCONNECTEMPTY', '-Wno-DECLFILENAME',
            '--output-split-cfuncs', '500', '--output-groups', '16',
            '--top-module', TOP, *selected(variant), '--Mdir', directory, '-o', 'sim']


def linkage(directory, jobs):
    return ['make', '-C', directory, '-f', 'V' + TOP + '.mk', '-j', str(jobs),
            'OPT_FAST=-O0', 'OPT_SLOW=-O0', 'CXXFLAGS=-std=c++20']


def execute(command, path, metadata):
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with path.open('w') as stream:
        stream.write('COMMAND ' + json.dumps(command) + '\n')
        stream.write('PROVENANCE ' + json.dumps(metadata, sort_keys=True) + '\n')
        stream.flush()
        result = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                                preexec_fn=no_core, timeout=1800)
    return result.returncode


def payload(text, command, metadata):
    header = ('COMMAND ' + json.dumps(command) + '\nPROVENANCE ' +
              json.dumps(metadata, sort_keys=True) + '\n')
    need(text.startswith(header), 'raw command/provenance header mismatch')
    return text[len(header):]


def parse_positive(text, seed, delay):
    need(not re.search(r'%(?:Error|Fatal):|UVM_(?:ERROR|FATAL)', text),
         'positive contains an error')
    cases = re.findall(r'^CPU06_QUIESCE_CASE_PASS hart=(\d+) failed_beat=(\d+) '
                       r'seed=(\d+) max_delay=(\d+)$', text, re.M)
    expected = [(str(h), str(b), str(seed), str(delay)) for h in range(2) for b in range(2)]
    need(cases == expected, 'missing, duplicated, reordered or invented retry case')
    marker = (f'CPU06_QUIESCE_RETRY_PASS cases=4 injected_errors=4 hold_checks=80 '
              f'seed={seed} max_delay={delay}')
    need(text.splitlines().count(marker) == 1, 'missing complete retry summary')
    finishes = list(re.finditer(r'^- [^\n]+: Verilog \$finish$', text, re.M))
    need(len(finishes) == 1, 'missing or duplicated normal termination')
    need(text.index(marker) < finishes[0].start(), 'pass marker after termination')
    need(all(match.start() < text.index(marker) for match in
             re.finditer(r'^CPU06_QUIESCE_CASE_PASS ', text, re.M)),
         'case was reported after completion')
    allowed_cases = {f'CPU06_QUIESCE_CASE_PASS hart={h} failed_beat={b} '
                     f'seed={seed} max_delay={delay}' for h in range(2) for b in range(2)}
    need(all(line in allowed_cases or line == marker
             for line in text.splitlines() if '_PASS' in line),
         'unexpected positive marker')
    return {f'hart{h}/failed_beat{b}': 1 for h in range(2) for b in range(2)}


def parse_negative(text, code):
    fatals = re.findall(r'^\[\d+\] %Fatal: ([^:\n]+):(\d+): Assertion failed in '
                        r'([^:\n]+): ([^\n]+)$', text, re.M)
    need(code == 1 and len(fatals) == 1 and text.count('%Fatal:') == 1,
         'negative did not fail at one simulation assertion')
    file, line, scope, diagnostic = fatals[0]
    need(Path(file).name == TOP + '.sv' and
         (scope.startswith('TOP.' + TOP + '.') or scope.startswith(TOP + '.'))
         and diagnostic == FATAL, 'wrong actual rejecting assertion')
    errors = re.findall(r'^%Error: ([^\n]+)$', text, re.M)
    need(len(errors) == 1 and text.count('%Error:') == 1 and
         errors[0].endswith(file + ':' + line + ': Verilog $stop'),
         'unrelated simulator error')
    need(not re.search(r'_PASS|Verilog \$finish|UVM_(?:ERROR|FATAL)', text),
         'negative includes a passing outcome')


def build(variant, tool, jobs):
    directory = ROOT / 'build/cpu06/backlog3-retry' / variant
    directory.mkdir(parents=True, exist_ok=True)
    receipt = OUT / (variant + '-build.json')
    if receipt.is_file() and (directory / 'sim').is_file():
        saved = json.loads(receipt.read_text())
        try:
            binary = Path(validate_build(variant, saved))
            if (binary == directory / 'sim' and saved['generation'][0] == tool and
                    sha(binary) == saved['binary_sha256']):
                print('REUSE source-bound CPU06 retry binary ' + variant, flush=True)
                return binary, saved
        except (ValueError, KeyError, TypeError, IndexError):
            pass
    names = selected(variant)
    snapshot = {name: sha(ROOT / name) for name in names}
    gen = generation(variant, tool, str(directory))
    link = linkage(str(directory), jobs)
    metadata = {'source_hashes': snapshot, 'top': TOP, 'variant': variant}
    generation_log = OUT / (variant + '-generate.log')
    compilation_log = OUT / (variant + '-compile.log')
    first = execute(gen, generation_log, metadata)
    need(first == 0, 'generation failed: ' + str(generation_log))
    second = execute(link, compilation_log, metadata)
    need(second == 0, 'compilation failed: ' + str(compilation_log))
    need(snapshot == {name: sha(ROOT / name) for name in names}, 'build sources changed')
    binary = directory / 'sim'
    record = {'variant': variant, 'generation': gen, 'compilation': link,
              'generation_exit_code': first, 'compilation_exit_code': second,
              'source_hashes': snapshot, 'top': TOP, 'binary_sha256': sha(binary),
              'verilator': subprocess.check_output([tool, '--version'], text=True).strip(),
              'compiler': subprocess.check_output(['c++', '--version'], text=True).splitlines()[0],
              'generation_log': rel(generation_log), 'generation_log_sha256': sha(generation_log),
              'compilation_log': rel(compilation_log), 'compilation_log_sha256': sha(compilation_log)}
    dump(OUT / (variant + '-build.json'), record)
    return binary, record


def run(tool, jobs):
    OUT.mkdir(parents=True, exist_ok=True)
    original = (ROOT / ORIGINAL).read_text()
    need(original.count(OLD) == 1, 'nonunique mutation anchor')
    (ROOT / MUTANT).parent.mkdir(parents=True, exist_ok=True)
    (ROOT / MUTANT).write_text(original.replace(OLD, NEW))
    before = inputs()
    records, runs, cells = {}, [], {}
    for variant in ['baseline', 'false_complete']:
        binary, built = build(variant, tool, jobs)
        records[variant] = built
        timings = TIMINGS if variant == 'baseline' else [(42, 7)]
        for seed, delay in timings:
            name = variant + f'-seed{seed}-delay{delay}'
            path = OUT / (name + '.log')
            command = [str(binary), f'+SEED={seed}', f'+MAX_DELAY={delay}']
            metadata = {'binary_sha256': built['binary_sha256'], 'variant': variant}
            code = execute(command, path, metadata)
            need(sha(binary) == built['binary_sha256'], 'binary changed during run')
            body = payload(path.read_text(), command, metadata)
            if variant == 'baseline':
                need(code == 0, 'positive execution failed: ' + str(path))
                observed = parse_positive(body, seed, delay)
                cells.update({name + '/' + key: value for key, value in observed.items()})
            else:
                parse_negative(body, code)
                observed = None
            runs.append({'name': name, 'variant': variant, 'seed': seed, 'delay': delay,
                         'command': command, 'exit_code': code,
                         'binary_sha256': built['binary_sha256'], 'log': rel(path),
                         'log_sha256': sha(path), 'cells': observed})
            print('PASS CPU06 retry ' + name, flush=True)
    need(inputs() == before, 'campaign inputs changed during execution')
    report = {'schema_version': 1, 'cpu': 6, 'requirement': 'CPU06-V011', 'status': 'pass',
              'source_hashes': before, 'builds': records, 'runs': runs,
              'cells': cells, 'defined': 12, 'unhit': [],
              'mutation': {'source': ORIGINAL, 'path': MUTANT, 'old': OLD, 'new': NEW,
                           'sha256': sha(ROOT / MUTANT), 'fatal': FATAL},
              'functional_coverage_from_negatives': False}
    report['artifact_hashes'] = artifacts(report)
    dump(OUT / 'results.json', report)
    bind(report)
    check(report)


def artifacts(report):
    paths = {MUTANT}
    for variant, built in report['builds'].items():
        paths.update([DIRECTORY + '/' + variant + '-build.json',
                      built['generation_log'], built['compilation_log']])
    paths.update(row['log'] for row in report['runs'])
    return {name: sha(ROOT / name) for name in sorted(paths)}


def validate_build_body(text):
    need(not re.search(r'%(?:Error|Fatal):|UVM_(?:ERROR|FATAL)|\bfatal error:|\berror:|\*\*\*.*Error', text),
         'build output contains an error despite successful receipt')


def validate_build(variant, built):
    need(built['variant'] == variant and built['top'] == TOP, 'wrong build identity')
    need(built['source_hashes'] == {name: sha(ROOT / name) for name in selected(variant)},
         'stale compiled sources')
    command = built['generation']
    directory = command[command.index('--Mdir') + 1]
    need(Path(directory).is_absolute() and
         directory.endswith('/build/cpu06/backlog3-retry/' + variant), 'wrong build directory')
    need(command == generation(variant, command[0], directory), 'wrong complete generation command')
    link = built['compilation']
    need(link == linkage(directory, link[6]) and int(link[6]) > 0,
         'wrong complete compilation command')
    need(built['generation_exit_code'] == 0 and built['compilation_exit_code'] == 0,
         'unsuccessful build')
    need(bool(re.fullmatch(r'[a-f0-9]{64}', built['binary_sha256'])), 'missing binary identity')
    need(json.loads((OUT / (variant + '-build.json')).read_text()) == built,
         'independent build receipt changed')
    metadata = {'source_hashes': built['source_hashes'], 'top': TOP, 'variant': variant}
    for kind, suffix, cmd in [('generation', 'generate', command), ('compilation', 'compile', link)]:
        path = OUT / (variant + '-' + suffix + '.log')
        need(built[kind + '_log'] == rel(path) and
             built[kind + '_log_sha256'] == sha(path), 'changed build log')
        validate_build_body(payload(path.read_text(), cmd, metadata))
    return str(Path(directory) / 'sim')


def evidence_binding(report):
    return {'kind': 'coverage', 'path': DIRECTORY + '/results.json',
            'detail': 'Failed-quiesce retry supplement: both harts and both failed dirty-victim '
                      'writeback beats under three delay schedules; independent dirty-owner, '
                      'retry, peer-read and memory checks; exact false-completion RTL rejection.',
            'required_cells': sorted(report['cells']), 'hit_cells': sorted(report['cells'])}


def validate_binding(row, report):
    need(row['id'] == 'CPU06-V011' and row['status'] == 'checked', 'wrong requirement binding')
    matched = [item for item in row['evidence'] if item.get('path') == DIRECTORY + '/results.json']
    need(matched == [evidence_binding(report)], 'retry supplement missing or incomplete in V011')


def bind(report):
    path = ROOT / 'cores/cpu06/verification/requirements.json'
    ledger = json.loads(path.read_text())
    row = next(item for item in ledger['requirements'] if item['id'] == 'CPU06-V011')
    row['evidence'] = [item for item in row['evidence']
                       if item.get('path') != DIRECTORY + '/results.json'] + [evidence_binding(report)]
    # Preserve all original row wording, status and existing interaction cells.
    path.write_text(json.dumps(ledger, indent=2) + '\n')


def check(report=None):
    report = json.loads((OUT / 'results.json').read_text()) if report is None else report
    need(report['schema_version'] == 1 and report['cpu'] == 6 and
         report['requirement'] == 'CPU06-V011' and report['status'] == 'pass', 'wrong report')
    need(report['source_hashes'] == inputs(), 'stale campaign inputs')
    original = (ROOT / ORIGINAL).read_text()
    need(original.count(OLD) == 1 and (ROOT / MUTANT).read_text() == original.replace(OLD, NEW),
         'mutation differs from named error-to-completion defect')
    need(report['mutation'] == {'source': ORIGINAL, 'path': MUTANT, 'old': OLD, 'new': NEW,
                                'sha256': sha(ROOT / MUTANT), 'fatal': FATAL}, 'changed mutation metadata')
    need(set(report['builds']) == {'baseline', 'false_complete'}, 'wrong build inventory')
    binaries = {name: validate_build(name, built) for name, built in report['builds'].items()}
    planned = [('baseline', seed, delay) for seed, delay in TIMINGS] + [('false_complete', 42, 7)]
    need(len(report['runs']) == len(planned), 'wrong run inventory')
    cells = {}
    for row, (variant, seed, delay) in zip(report['runs'], planned):
        name = variant + f'-seed{seed}-delay{delay}'
        need((row['name'], row['variant'], row['seed'], row['delay']) ==
             (name, variant, seed, delay), 'changed run identity')
        command = [binaries[variant], f'+SEED={seed}', f'+MAX_DELAY={delay}']
        built = report['builds'][variant]
        path = OUT / (name + '.log')
        need(row['command'] == command and row['binary_sha256'] == built['binary_sha256']
             and row['log'] == rel(path) and row['log_sha256'] == sha(path), 'changed run provenance')
        body = payload(path.read_text(), command, {'binary_sha256': built['binary_sha256'],
                                                'variant': variant})
        if variant == 'baseline':
            need(row['exit_code'] == 0, 'positive execution failed')
            observed = parse_positive(body, seed, delay)
            need(row['cells'] == observed, 'invented observed cells')
            cells.update({name + '/' + key: value for key, value in observed.items()})
        else:
            parse_negative(body, row['exit_code'])
            need(row['cells'] is None, 'negative counted toward functional coverage')
    need(report['cells'] == cells and report['defined'] == 12 and report['unhit'] == []
         and report['functional_coverage_from_negatives'] is False, 'wrong finite accounting')
    need(report['artifact_hashes'] == artifacts(report), 'changed archive artifacts')
    ledger = json.loads((ROOT / 'cores/cpu06/verification/requirements.json').read_text())
    row = next(item for item in ledger['requirements'] if item['id'] == 'CPU06-V011')
    validate_binding(row, report)
    print('PASS CPU06 failed-quiesce retry archive: 12 checked cases, 1 exact RTL defect rejection')
    return report


def self_test():
    original = check()
    count = 0
    def reject(function):
        nonlocal count
        try:
            function()
        except (ValueError, TypeError, KeyError, IndexError):
            count += 1
        else:
            raise ValueError('corrupted retry evidence was accepted')
    for key in ['status', 'source_hashes', 'builds', 'runs', 'cells', 'defined', 'unhit',
                'mutation', 'artifact_hashes', 'functional_coverage_from_negatives']:
        damaged = copy.deepcopy(original)
        damaged[key] = None
        reject(lambda: check(damaged))
    for key, value in [('exit_code', 0), ('cells', {'invented': 1}),
                       ('binary_sha256', '0' * 64), ('command', ['false'])]:
        damaged = copy.deepcopy(original)
        damaged['runs'][-1][key] = value
        reject(lambda: check(damaged))
    positive = (ROOT / original['runs'][0]['log']).read_text().split('\n', 2)[2]
    cell = next(line for line in positive.splitlines() if line.startswith('CPU06_QUIESCE_CASE_PASS'))
    for damaged in [positive.replace(cell + '\n', '', 1), positive + cell + '\n',
                    positive.replace('failed_beat=0', 'failed_beat=9', 1),
                    positive.replace('injected_errors=4', 'injected_errors=0'),
                    positive + 'prefix %Fatal: unrelated\n', positive + 'prefix UVM_ERROR\n',
                    positive.replace('Verilog $finish', 'unfinished'),
                    positive.replace('CPU06_QUIESCE_RETRY_PASS', 'UNEXPECTED_PASS'),
                    positive + 'CPU06_QUIESCE_RETRY_PASS cases=0 invented=1\n',
                    positive.replace('CPU06_QUIESCE_RETRY_PASS',
                                     'CPU06_QUIESCE_CASE_PASS hart=invalid\nCPU06_QUIESCE_RETRY_PASS')]:
        reject(lambda: parse_positive(damaged, 1, 0))
    negative = (ROOT / original['runs'][-1]['log']).read_text().split('\n', 2)[2]
    for damaged in [negative.replace(FATAL, 'unrelated'), negative + positive,
                    negative + 'prefix %Fatal: unrelated\n', negative + 'prefix %Error: unrelated\n',
                    negative + 'prefix UVM_FATAL\n', negative.replace('Assertion failed in', 'quoted')]:
        reject(lambda: parse_negative(damaged, 1))
    ledger = json.loads((ROOT / 'cores/cpu06/verification/requirements.json').read_text())
    row = next(item for item in ledger['requirements'] if item['id'] == 'CPU06-V011')
    for edit in ['drop', 'cell', 'duplicate']:
        damaged = copy.deepcopy(row)
        binding = next(item for item in damaged['evidence'] if item.get('path') == DIRECTORY + '/results.json')
        if edit == 'drop':
            damaged['evidence'].remove(binding)
        elif edit == 'cell':
            binding['required_cells'].pop()
        else:
            damaged['evidence'].append(copy.deepcopy(binding))
        reject(lambda: validate_binding(damaged, original))
    for damaged in ['%Error: unrelated\n', 'source.sv:10: fatal error: failed\n',
                    'prefix UVM_FATAL\n', 'make: *** [unit.o] Error 1\n']:
        reject(lambda: validate_build_body(damaged))
    print(f'PASS CPU06 retry damaged-evidence controls={count}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['run', 'check', 'self-test'])
    parser.add_argument('--verilator', default=str(ROOT / '.tools/python/verilator/bin/verilator'))
    parser.add_argument('--jobs', type=int, default=1)
    args = parser.parse_args()
    try:
        if args.action == 'run':
            run(str(Path(shutil.which(args.verilator) or args.verilator).resolve()), args.jobs)
        elif args.action == 'check':
            check()
        else:
            self_test()
    except (OSError, ValueError, KeyError, TypeError, IndexError) as error:
        raise SystemExit('FAIL CPU06 retry evidence: ' + str(error)) from error

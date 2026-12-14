#!/usr/bin/env python3
"""Execute and portably validate CPU06-V005 response-boundary supplements.

The original backlog3 records are retained unchanged.  This separate campaign
binds real production responses to independent accepted-owner monitors, checks
deliberate passive replay errors, and checks two actual L2-wire corruptions at
the production fabric assertion.  Negative executions earn no functional cells.
"""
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
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SELF = 'tools/cpu06-backlog3-responses.py'
DIRECTORY = 'cores/cpu06/verification/backlog3/responses'
OUT = ROOT / DIRECTORY
TOP = 'cpu06_response_review_tb'
BENCH = DIRECTORY + '/' + TOP + '.sv'
SOURCES = [f'cores/cpu06/rtl/{name}.sv' for name in
           ('cpu05_pkg', 'cpu05_l2', 'cpu06_pkg', 'cpu06_l1', 'cpu06_fabric')] + [BENCH]
TIMINGS = ((1, 0), (42, 7))
COUNTS = (8, 8, 8, 36, 24, 24)
SCOPE = ('Finite CPU06-V005 supplement: six accepted-owner response boundaries; '
         'passive duplicate/late-response checker controls and actual L2 ID/type '
         'wire assertion controls. No negative-run functional coverage, no new '
         'requirement closure, and no unsupported untagged-L1 stale-epoch guarantee.')


def need(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def fingerprint(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def rel(path):
    return Path(path).relative_to(ROOT).as_posix()


def dump(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + '\n')


def inputs():
    return {path: sha(ROOT / path) for path in sorted(set(SOURCES) | {
        SELF, DIRECTORY + '/README.md', 'cores/cpu06/verification/contract.md'})}


def generation(tool, directory):
    return [tool, '--cc', '--exe', '--main', '--timing', '--assert', '-Wall',
            '-Wno-PINMISSING', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM',
            '-Wno-PINCONNECTEMPTY', '-Wno-DECLFILENAME',
            '--output-split-cfuncs', '500', '--output-groups', '16',
            '--top-module', TOP, *SOURCES, '--Mdir', directory, '-o', 'sim']


def linkage(directory, jobs):
    return ['make', '-C', directory, '-f', 'V' + TOP + '.mk', '-j', str(jobs),
            'OPT_FAST=-O0', 'OPT_SLOW=-O0', 'CXXFLAGS=-std=c++20']


def execute(command, path, metadata):
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('w') as stream:
        stream.write('COMMAND ' + json.dumps(command) + '\n')
        stream.write('PROVENANCE ' + json.dumps(metadata, sort_keys=True) + '\n')
        stream.flush()
        result = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                                preexec_fn=no_core, timeout=1800)
    return result.returncode


def payload(text, command, metadata):
    prefix = ('COMMAND ' + json.dumps(command) + '\nPROVENANCE ' +
              json.dumps(metadata, sort_keys=True) + '\n')
    need(text.startswith(prefix), 'command or provenance header mismatch')
    return text[len(prefix):]


def build_body(text):
    need(not re.search(r'%(?:Error|Fatal):|UVM_(?:ERROR|FATAL)|\bfatal error:|\berror:|\*\*\*.*Error', text),
         'successful build receipt contains a compiler error')


def validate_build(record):
    need(record['top'] == TOP and record['sources'] == {path: sha(ROOT / path) for path in SOURCES},
         'wrong top or changed compiled source inventory')
    command = record['generation']
    directory = command[command.index('--Mdir') + 1]
    origin = Path(record['origin_root'])
    need(origin.is_absolute() and '..' not in origin.parts and
         directory == str(origin / 'build/cpu06/backlog3-responses'), 'wrong original build location')
    need(Path(command[0]).is_absolute() and command == generation(command[0], directory),
         'incorrect complete generation command')
    compile_command = record['compilation']
    jobs = compile_command[6]
    need(int(jobs) > 0 and compile_command == linkage(directory, jobs), 'incorrect linkage command')
    need(record['generation_exit_code'] == 0 and record['compilation_exit_code'] == 0,
         'build was not successful')
    need(re.fullmatch(r'[a-f0-9]{64}', record['binary_sha256']) is not None and
         record['verilator'].startswith('Verilator ') and bool(record['compiler']), 'missing binary/tool identity')
    need(record['binary'] == str(Path(directory) / 'sim'), 'wrong executable owner')
    need(record['fingerprint'] == fingerprint({k: v for k, v in record.items() if k != 'fingerprint'}),
         'changed build receipt fingerprint')
    need(json.loads((OUT / 'build.json').read_text()) == record, 'independent build receipt differs')
    metadata = {'sources': record['sources'], 'top': TOP}
    for phase, suffix, cmd in [('generation', 'generate', command), ('compilation', 'compile', compile_command)]:
        path = OUT / (suffix + '.log')
        need(record[phase + '_log'] == rel(path) and record[phase + '_log_sha256'] == sha(path),
             'changed raw build log')
        build_body(payload(path.read_text(), cmd, metadata))
    return Path(record['binary'])


def build(tool, jobs):
    directory = ROOT / 'build/cpu06/backlog3-responses'
    directory.mkdir(parents=True, exist_ok=True)
    receipt = OUT / 'build.json'
    if receipt.is_file() and (directory / 'sim').is_file():
        saved = json.loads(receipt.read_text())
        try:
            binary = validate_build(saved)
            if binary == directory / 'sim' and saved['generation'][0] == tool and sha(binary) == saved['binary_sha256']:
                print('REUSE exact source-bound CPU06 response binary', flush=True)
                return binary, saved
        except (ValueError, OSError, KeyError, TypeError, IndexError):
            pass
    # A missing or rejected receipt cannot establish the provenance of existing
    # objects. Start clean so the retained successful log includes every compile
    # step; in particular, do not silently resume a failed partial build.
    shutil.rmtree(directory)
    directory.mkdir(parents=True, exist_ok=True)
    sources = {path: sha(ROOT / path) for path in SOURCES}
    metadata = {'sources': sources, 'top': TOP}
    gen = generation(tool, str(directory))
    link = linkage(str(directory), jobs)
    generate_log, compile_log = OUT / 'generate.log', OUT / 'compile.log'
    gen_code = execute(gen, generate_log, metadata)
    need(gen_code == 0, 'generation failed: ' + str(generate_log))
    link_code = execute(link, compile_log, metadata)
    need(link_code == 0, 'compilation failed: ' + str(compile_log))
    need(sources == {path: sha(ROOT / path) for path in SOURCES}, 'compiled sources changed during build')
    binary = directory / 'sim'
    record = dict(top=TOP, sources=sources, origin_root=str(ROOT), generation=gen, compilation=link,
                  generation_exit_code=gen_code, compilation_exit_code=link_code,
                  binary=str(binary), binary_sha256=sha(binary),
                  verilator=subprocess.check_output([tool, '--version'], text=True).strip(),
                  compiler=subprocess.check_output(['c++', '--version'], text=True).splitlines()[0],
                  generation_log=rel(generate_log), generation_log_sha256=sha(generate_log),
                  compilation_log=rel(compile_log), compilation_log_sha256=sha(compile_log))
    record['fingerprint'] = fingerprint(record)
    dump(receipt, record)
    validate_build(record)
    return binary, record


def cell_lines():
    return [f'CHANNEL_CELL master={master} gap={gap} generation={generation}'
            for master in range(3) for gap in range(2) for generation in range(4)]


def markers(text):
    return [(number, line) for number, line in enumerate(text.splitlines())
            if re.search(r'CHANNEL_|CPU06_RESPONSE_REVIEW_PASS|\b\w+_PASS\b', line)]


def parse_positive(text, code):
    need(code == 0 and not re.search(r'%(?:Error|Fatal):|UVM_(?:ERROR|FATAL)', text),
         'positive execution contains an error')
    lines = text.splitlines()
    semantic = markers(text)
    expected = cell_lines() + [f'CHANNEL_COUNTS channel={channel} accepted={count} completed={count}'
                              for channel, count in enumerate(COUNTS)]
    need(len(semantic) == len(expected) + 1 and [line for _, line in semantic[:-1]] == expected,
         'missing, duplicate, reordered, foreign or malformed observed channel event')
    summary = re.fullmatch(r'CPU06_RESPONSE_REVIEW_PASS cells=24 checks=([1-9]\d*)', semantic[-1][1])
    need(summary is not None and int(summary[1]) >= 2 * sum(COUNTS), 'missing or vacuous response summary')
    finishes = [n for n, line in enumerate(lines) if re.fullmatch(r'- [^\n]+: Verilog \$finish', line)]
    need(len(finishes) == 1 and text.count('Verilog $finish') == 1 and semantic[-1][0] < finishes[0],
         'completion does not follow the final checked summary')
    return {line.removeprefix('CHANNEL_CELL ').replace(' ', ':'): 1 for line in cell_lines()}


def expected_negative(channel, kind):
    if kind >= 2:
        need(channel == 3 and kind in (2, 3), 'unknown wire control')
        return 'CPU06_L2_RESPONSE_ID_OR_TYPE', 'cores/cpu06/rtl/cpu06_fabric.sv', TOP + '.dut'
    need(0 <= channel < 6 and kind in (0, 1), 'unknown passive control')
    label = ('CPU06_RESPONSE_REVIEW_NO_OWNER' if kind == 0 else
             'CPU06_RESPONSE_REVIEW_ID' if channel < 4 else 'CPU06_RESPONSE_REVIEW_L1_PAYLOAD')
    return label + f' channel={channel}', BENCH, TOP + ('.finish_owner' if channel < 4 else '.l1_finish')


def parse_negative(text, code, channel, kind):
    diagnostic, source, scope = expected_negative(channel, kind)
    need(code == 1 and text.count('%Fatal:') == 1 and text.count('%Error:') == 1 and
         not re.search(r'_PASS|Verilog \$finish|UVM_(?:ERROR|FATAL)', text), 'negative has an unrelated outcome')
    fatal = re.search(r'^\[\d+\] %Fatal: ([^:\n]+):(\d+): Assertion failed in ([^:\n]+): ([^\n]+)$', text, re.M)
    stop = re.search(r'^%Error: ([^:\n]+):(\d+): Verilog \$stop$', text, re.M)
    need(fatal is not None and stop is not None and fatal.start() < stop.start(), 'missing actual assertion and matching stop')
    need(Path(fatal[1]).name == Path(source).name and fatal[2] == stop[2] and
         Path(stop[1]).name == Path(source).name and fatal[3] in (scope, 'TOP.' + scope) and
         fatal[4] == diagnostic, 'wrong actual rejecting source/scope/diagnostic')
    source_lines = (ROOT / source).read_text().splitlines()
    line = int(fatal[2])
    need(0 < line <= len(source_lines) and diagnostic.split(' channel=')[0] in source_lines[line - 1],
         'assertion line does not match current compiled source')
    semantic = markers(text)
    need(bool(semantic), 'missing response replay/injection witness')
    prior = [line for _, line in semantic[:-1]]
    need(prior == cell_lines()[:len(prior)] and len(prior) < 24, 'negative preceding legal observations are not an ordered prefix')
    injection = semantic[-1][1]
    if kind >= 2:
        match = re.fullmatch(r'CHANNEL_WIRE_INJECT channel=3 kind=([23]) old_id=(\d+) active_id=(\d+)', injection)
        need(match is not None and int(match[1]) == kind and
             (kind == 3 or match[2] != match[3]), 'wrong actual-wire injection witness')
    elif kind == 0:
        pattern = rf'CHANNEL_REPLAY channel={channel} kind=0 ' + (r'old_id=\d+ ' if channel < 4 else '') + 'active=0'
        need(re.fullmatch(pattern, injection) is not None, 'wrong duplicate observation witness')
    else:
        field = 'id' if channel < 4 else 'state'
        match = re.fullmatch(rf'CHANNEL_REPLAY channel={channel} kind=1 old_{field}=(\d+) active_{field}=(\d+)', injection)
        need(match is not None and (channel >= 4 or match[1] != match[2]), 'wrong late observation witness')
    lines = text.splitlines()
    need(semantic[-1][0] < len(text[:fatal.start()].splitlines()), 'injection witness is after rejection')
    need(not any('CHANNEL_' in line for line in lines[semantic[-1][0] + 1:]), 'extra observation follows injection')


def plan():
    for seed, delay in TIMINGS:
        yield f'baseline-seed{seed}-delay{delay}', seed, delay, None, None
    for seed, delay in TIMINGS:
        for channel, kind in [(c, k) for c in range(6) for k in (0, 1)] + [(3, 2), (3, 3)]:
            yield f'negative-channel{channel}-kind{kind}-seed{seed}-delay{delay}', seed, delay, channel, kind


def arguments(seed, delay, channel, kind):
    result = [f'+SEED={seed}', f'+MAX_DELAY={delay}']
    if channel is not None:
        result += [f'+NEG_CHANNEL={channel}', f'+NEG_KIND={kind}']
    return result


def artifact_paths(report):
    return {DIRECTORY + '/' + path for path in ('build.json', 'generate.log', 'compile.log')} | {
        row['log'] for row in report['runs']}


def evidence(report):
    return dict(kind='coverage', path=DIRECTORY + '/results.json',
                detail='Six response boundaries with independent accepted-owner/payload observations: both harts, DMA, L2 and both L1 links. Two timing schedules yield 48 legal ID-wrap/hold cells; 28 exact passive replay or production L2-wire controls contribute no functional coverage.',
                required_cells=sorted(report['cells']), hit_cells=sorted(report['cells']))


def validate_binding(row, report):
    need(row['id'] == 'CPU06-V005' and row['status'] == 'checked' and not row['open'], 'wrong V005 closure binding')
    matched = [item for item in row['evidence'] if item.get('path') == DIRECTORY + '/results.json']
    need(matched == [evidence(report)], 'V005 response supplement binding is missing, duplicated or incomplete')


def bind(report):
    path = ROOT / 'cores/cpu06/verification/requirements.json'
    ledger = json.loads(path.read_text())
    row = next(item for item in ledger['requirements'] if item['id'] == 'CPU06-V005')
    row['evidence'] = [item for item in row['evidence'] if item.get('path') != DIRECTORY + '/results.json'] + [evidence(report)]
    path.write_text(json.dumps(ledger, indent=2) + '\n')


def check(report=None, binding=True):
    report = json.loads((OUT / 'results.json').read_text()) if report is None else report
    need(report['schema_version'] == 1 and report['cpu'] == 6 and report['requirement'] == 'CPU06-V005' and
         report['status'] == 'pass' and report['scope'] == SCOPE and report['source_hashes'] == inputs(),
         'incorrect report identity, scope or current source inventory')
    binary = validate_build(report['build'])
    need(len(report['runs']) == len(list(plan())), 'missing execution records')
    cells = {}
    for row, (name, seed, delay, channel, kind) in zip(report['runs'], plan()):
        command = [str(binary), *arguments(seed, delay, channel, kind)]
        path = OUT / (name + '.log')
        need((row['name'], row['seed'], row['delay'], row['channel'], row['kind']) ==
             (name, seed, delay, channel, kind), 'changed run identity or ordering')
        need(row['command'] == command and row['binary_sha256'] == report['build']['binary_sha256'] and
             row['build_fingerprint'] == report['build']['fingerprint'] and row['log'] == rel(path) and
             row['log_sha256'] == sha(path), 'run source/binary/command/log provenance mismatch')
        metadata = {key: row[key] for key in ('name', 'binary_sha256', 'build_fingerprint')}
        body = payload(path.read_text(), command, metadata)
        if channel is None:
            observed = parse_positive(body, row['exit_code'])
            need(row['cells'] == observed and row['diagnostic'] is None, 'incorrect positive observation record')
            cells.update({name + '/' + key: value for key, value in observed.items()})
        else:
            parse_negative(body, row['exit_code'], channel, kind)
            need(row['cells'] is None and row['diagnostic'] == expected_negative(channel, kind)[0],
                 'negative contributes functional coverage or wrong diagnostic')
    need(report['cells'] == cells and report['defined'] == 48 and report['hit'] == 48 and not report['unhit'] and
         report['functional_coverage_from_negatives'] is False, 'incorrect functional accounting')
    need(report['artifact_hashes'] == {path: sha(ROOT / path) for path in sorted(artifact_paths(report))},
         'artifact inventory is missing, altered or unexpected')
    if binding:
        ledger = json.loads((ROOT / 'cores/cpu06/verification/requirements.json').read_text())
        validate_binding(next(row for row in ledger['requirements'] if row['id'] == 'CPU06-V005'), report)
    print('PASS CPU06 response archive: 48 functional cells, 24 passive negative executions, 4 production-wire assertion rejections', flush=True)
    return report


def run(tool, jobs):
    OUT.mkdir(parents=True, exist_ok=True)
    snapshot = inputs()
    binary, built = build(tool, jobs)
    runs, cells = [], {}
    for name, seed, delay, channel, kind in plan():
        command = [str(binary), *arguments(seed, delay, channel, kind)]
        metadata = dict(name=name, binary_sha256=built['binary_sha256'], build_fingerprint=built['fingerprint'])
        path = OUT / (name + '.log')
        need(sha(binary) == built['binary_sha256'], 'binary changed before execution')
        code = execute(command, path, metadata)
        need(sha(binary) == built['binary_sha256'], 'binary changed during execution')
        body = payload(path.read_text(), command, metadata)
        if channel is None:
            observed = parse_positive(body, code)
            cells.update({name + '/' + key: value for key, value in observed.items()})
            diagnostic = None
        else:
            parse_negative(body, code, channel, kind)
            observed = None
            diagnostic = expected_negative(channel, kind)[0]
        runs.append(dict(name=name, seed=seed, delay=delay, channel=channel, kind=kind,
                         command=command, exit_code=code, binary_sha256=built['binary_sha256'],
                         build_fingerprint=built['fingerprint'], log=rel(path), log_sha256=sha(path),
                         cells=observed, diagnostic=diagnostic))
        print('PASS CPU06 response ' + name, flush=True)
    need(inputs() == snapshot, 'campaign source changed while running')
    report = dict(schema_version=1, cpu=6, requirement='CPU06-V005', status='pass', scope=SCOPE,
                  source_hashes=snapshot, build=built, runs=runs, cells=cells, defined=48, hit=48,
                  unhit=[], functional_coverage_from_negatives=False)
    report['artifact_hashes'] = {path: sha(ROOT / path) for path in sorted(artifact_paths(report))}
    dump(OUT / 'results.json', report)
    check(report, False)
    bind(report)
    check(report)


def self_test():
    global ROOT, OUT
    original = check()
    original_root, original_out = ROOT, OUT
    count = 0

    def reject(label, function):
        nonlocal count
        try:
            function()
        except (ValueError, OSError, KeyError, TypeError, IndexError, StopIteration):
            count += 1
        else:
            raise ValueError('damaged response evidence accepted: ' + label)

    for key, value in [('status', 'failed'), ('source_hashes', {}), ('runs', []), ('cells', {}),
                       ('defined', 47), ('hit', 47), ('unhit', ['missing']), ('scope', 'unbounded proof'),
                       ('artifact_hashes', {}), ('functional_coverage_from_negatives', True)]:
        damaged = copy.deepcopy(original)
        damaged[key] = value
        reject(key, lambda: check(damaged))
    for key, value in [('exit_code', 0), ('binary_sha256', '0' * 64), ('build_fingerprint', '0' * 64),
                       ('command', ['false']), ('cells', {'invented': 1}), ('diagnostic', 'unrelated')]:
        damaged = copy.deepcopy(original)
        damaged['runs'][-1][key] = value
        reject(key, lambda: check(damaged))
    with tempfile.TemporaryDirectory(prefix='cpu06-response-archive-') as directory:
        location = Path(directory)
        paths = set(original['source_hashes']) | set(original['artifact_hashes']) | {
            DIRECTORY + '/results.json', 'cores/cpu06/verification/requirements.json'}
        for name in paths:
            target = location / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(original_root / name, target)
        ROOT, OUT = location, location / DIRECTORY
        try:
            # This is also a real relocation check without a build directory.
            check()
            need(not (ROOT / 'build').exists(), 'relocation unexpectedly includes simulator output')

            def raw_case(label, index, edit):
                damaged = copy.deepcopy(original)
                row = damaged['runs'][index]
                path = ROOT / row['log']
                prior = path.read_text()
                path.write_text(edit(prior))
                row['log_sha256'] = sha(path)
                damaged['artifact_hashes'][rel(path)] = sha(path)
                reject(label, lambda: check(damaged))
                path.write_text(prior)

            raw_case('missing observed cell', 0, lambda t: t.replace(cell_lines()[0] + '\n', '', 1))
            raw_case('duplicate observed cell', 0, lambda t: t + cell_lines()[0] + '\n')
            raw_case('reordered cells', 0, lambda t: t.replace(cell_lines()[0], 'SWAP', 1).replace(cell_lines()[1], cell_lines()[0], 1).replace('SWAP', cell_lines()[1], 1))
            raw_case('malformed extra cell', 0, lambda t: t + 'CHANNEL_CELL master=invalid\n')
            raw_case('false channel count', 0, lambda t: t.replace('channel=3 accepted=36 completed=36', 'channel=3 accepted=0 completed=0'))
            raw_case('hidden positive diagnostic', 0, lambda t: t + '[transport] UVM_ERROR unrelated\n')
            raw_case('foreign pass', 0, lambda t: t + 'OTHER_PASS cells=1\n')
            raw_case('missing normal finish', 0, lambda t: t.replace('Verilog $finish', 'unfinished'))
            def move_summary(t):
                lines = t.splitlines()
                index = next(n for n, line in enumerate(lines) if line.startswith('CPU06_RESPONSE_REVIEW_PASS '))
                summary = lines.pop(index)
                return '\n'.join(lines + [summary]) + '\n'
            raw_case('summary after finish', 0, move_summary)
            # Re-sign each negative log after corrupting its actual rejection.
            for index, row in enumerate(original['runs']):
                if row['channel'] is not None:
                    raw_case('wrong negative assertion', index, lambda t, d=row['diagnostic']: t.replace(': ' + d, ': UNRELATED ' + d))
            index = 2
            raw_case('negative extra error', index, lambda t: t + 'logger %Error: unrelated\n')
            raw_case('negative hidden UVM error', index, lambda t: t + 'logger UVM_FATAL unrelated\n')
            raw_case('negative normal finish', index, lambda t: t + '- injected.sv:1: Verilog $finish\n')
            raw_case('negative final pass', index, lambda t: t + 'CPU06_RESPONSE_REVIEW_PASS cells=24 checks=999\n')
            raw_case('missing replay witness', index, lambda t: '\n'.join(line for line in t.splitlines() if not line.startswith('CHANNEL_REPLAY ')) + '\n')
            raw_case('prefixed replay witness', index, lambda t: t.replace('CHANNEL_REPLAY ', 'logger CHANNEL_REPLAY '))
            for phase in ('generation', 'compilation'):
                damaged = copy.deepcopy(original)
                path = ROOT / damaged['build'][phase + '_log']
                prior = path.read_text()
                path.write_text(prior + 'logger %Error: unrelated compiler failure\n')
                damaged['build'][phase + '_log_sha256'] = sha(path)
                damaged['build']['fingerprint'] = fingerprint({k: v for k, v in damaged['build'].items() if k != 'fingerprint'})
                dump(OUT / 'build.json', damaged['build'])
                reject('re-signed build diagnostic', lambda: validate_build(damaged['build']))
                path.write_text(prior)
                dump(OUT / 'build.json', original['build'])
            ledger = json.loads((ROOT / 'cores/cpu06/verification/requirements.json').read_text())
            original_row = next(row for row in ledger['requirements'] if row['id'] == 'CPU06-V005')
            for mode in ('missing', 'duplicate', 'missing-cell'):
                row = copy.deepcopy(original_row)
                item = next(item for item in row['evidence'] if item.get('path') == DIRECTORY + '/results.json')
                if mode == 'missing':
                    row['evidence'].remove(item)
                elif mode == 'duplicate':
                    row['evidence'].append(copy.deepcopy(item))
                else:
                    item['required_cells'].pop()
                reject('binding ' + mode, lambda: validate_binding(row, original))
        finally:
            ROOT, OUT = original_root, original_out
    print(f'PASS CPU06 response damaged-evidence controls={count}; portable relocation passed without simulator/build tree')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'check', 'self-test'))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    options = parser.parse_args()
    try:
        if options.action == 'run':
            run(str(Path(shutil.which(options.verilator) or options.verilator).resolve()), options.jobs)
        elif options.action == 'check':
            check()
        else:
            self_test()
    except (ValueError, OSError, KeyError, TypeError, IndexError, StopIteration) as error:
        raise SystemExit('FAIL CPU06 response evidence: ' + str(error)) from error

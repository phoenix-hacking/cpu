#!/usr/bin/env python3
"""Native policy-core recovery/ownership campaign and source-bound archive audit."""
from __future__ import annotations
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import zipfile

BASE = Path(__file__).resolve().parent
ROOT = BASE.parents[3]
BUILD = ROOT / 'build/cpu15-policy-recovery'
MANIFEST = BASE / 'sources.json'
CERTIFICATE = BASE / 'evidence.json'
ARCHIVE = BASE / 'evidence-run.zip'

def require(condition, message):
    if not condition:
        raise ValueError(message)

def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def read(path):
    return json.loads(Path(path).read_text())

def save(path, value):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_text(json.dumps(value, indent=2, sort_keys=True) + '\n')

def rel(path):
    return str(Path(path).relative_to(ROOT))

def config(m, name):
    row = m['builds'][name]
    return m['builds'][row['base']] if 'base' in row else row

def compile_config(m, name):
    row = config(m, name)
    return {key: row[key] for key in ('top', 'sources', 'parameters') if key in row}

def manifest():
    m = read(MANIFEST)
    healthy = {'runahead-reset', 'active-reset'}
    negative = {'policy-reset-mutation'}
    require(m['schema_version'] == 1 and m['cpu'] == 15 and m['scope'] == 'policy_core_recovery_and_owner_lifetime'
            and m['stage_graduation'] == 'open', 'Changed scoped recovery contract')
    require(set(m['builds']) == healthy | negative, 'Missing or extra build inventory')
    wanted = {(name, seed) for name in healthy for seed in (1, 42)} | {(name, 1) for name in negative}
    require(len(m['runs']) == len(wanted) and {(r['build'], r['seed']) for r in m['runs']} == wanted,
            'Missing or extra execution inventory')
    require(len({r['name'] for r in m['runs']}) == len(m['runs']), 'Duplicate run identity')
    require(set(m['coverage_inventory']) == healthy and set(m['case_contracts']) == healthy,
            'Incomplete functional/profile inventory')
    require(m['aggregate_minimum'] == {'active-reset': {'reused_owners': 4}},
            'Changed observed exact local-owner reuse obligation')
    for run in m['runs']:
        require(bool(run.get('fatal_id')) == (run['build'] in negative), 'Wrong negative classification')
        if run.get('fatal_id'):
            require(run['fatal_id'] == m['builds'][run['build']]['mutation']['fatal_id'], 'Changed negative checker')
    for name in healthy:
        row = config(m, name)
        require(row['sources'] and len(row['sources']) == len(set(row['sources'])) and
                len(row['metrics']) == len(set(row['metrics'])), 'Duplicate source or metric identity')
        for kind in ('ordinary', 'illegal'):
            bins = m['coverage_inventory'][name][kind]
            require(bins == sorted(set(bins)) and bins, 'Invalid declared coverage identities')
    return m

def source_hashes(m):
    names = {rel(MANIFEST), rel(Path(__file__)), 'cores/cpu15/verification/wave1-toolchain.json'}
    for row in m['builds']:
        names.update(config(m, row)['sources'])
    names.update(m.get('evidence_inputs', []))
    origins = read(BASE / 'origins.json')['sources']
    for name, expected in origins.items():
        require(sha(ROOT / name) == expected, 'Inherited fixture origin changed: ' + name)
    names.update(origins)
    return {name: sha(ROOT / name) for name in sorted(names)}

def execute(command, log, timeout):
    log.parent.mkdir(parents=True, exist_ok=True)
    with log.open('w') as stream:
        try:
            proc = subprocess.run(command, cwd=ROOT, stdout=stream,
                                  stderr=subprocess.STDOUT, timeout=timeout)
            code, expired = proc.returncode, False
        except subprocess.TimeoutExpired:
            code, expired = -1, True
    return dict(command=command, log=rel(log), exit_code=code,
                timed_out=expired, log_sha256=sha(log))

def sources(m, name, materialize=False):
    row = m['builds'][name]
    order = config(m, name)['sources'].copy()
    mutation = None
    if 'mutation' in row:
        mutation = dict(row['mutation'])
        original = (ROOT / mutation['source']).read_text()
        require(mutation['source'] in order and original.count(mutation['old']) == 1,
                'Mutation must replace exactly one compiled production expression')
        altered = original.replace(mutation['old'], mutation['new'])
        require(altered != original, 'Mutation is a no-op')
        path = BUILD / 'variants' / name / Path(mutation['source']).name
        order[order.index(mutation['source'])] = rel(path)
        mutation.update(original_sha256=sha(ROOT / mutation['source']),
                        variant=rel(path), variant_sha256=hashlib.sha256(altered.encode()).hexdigest())
        if materialize:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(altered)
    return order, mutation

def toolchain():
    verify_runtime()
    compiler = ROOT / '.tools/python/verilator/bin/verilator'
    host = shutil.which('g++')
    require(compiler.is_file() and host, 'Bootstrap Verilator and g++ before running')
    result = subprocess.run([str(compiler), '--version'], cwd=ROOT, capture_output=True, text=True, check=True)
    require(result.stdout.strip() == read(ROOT / 'cores/cpu15/verification/wave1-toolchain.json')['version'], 'Expected pinned Verilator version')
    return dict(compiler=str(compiler), compiler_sha256=sha(compiler),
                version=result.stdout.strip(), host_compiler=host, host_sha256=sha(host))

def compile_directory(workspace, name):
    identity = hashlib.sha256(str(Path(workspace)).encode()).hexdigest()[:12]
    return Path('/tmp') / ('cpu15-policy-recovery-' + identity) / name

def commands(m, name, jobs, tool, workspace=None):
    row = config(m, name)
    order, _ = sources(m, name)
    obj = compile_directory(workspace or ROOT, name)
    generate = [tool['compiler'], '--cc', '--exe', '--main', '--timing', '--assert', '--coverage-user',
                '--output-split-cfuncs', '500', '--unroll-count', '4', '--output-groups', '16',
                '--output-groups-size', '8388608', '-Wall', '-Wno-UNUSEDSIGNAL',
                '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY',
                *['-G' + k + '=' + str(v) for k, v in sorted(row.get('parameters', {}).items())],
                *order, '--top-module', row['top'], '--Mdir', str(obj), '-o', 'cpu15_policy_recovery']
    link = ['make', '-C', str(obj), '-f', 'V' + row['top'] + '.mk', '-j', str(jobs),
            'CXX=' + tool['host_compiler'], 'LINK=' + tool['host_compiler'], 'OPT_FAST=-O0',
            'OPT_SLOW=-O0', 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384']
    return generate, link

def build(m, name, jobs):
    tool = toolchain()
    order, mutation = sources(m, name, True)
    generate, link = commands(m, name, jobs, tool)
    identity = dict(source_hashes={p: sha(ROOT / p) for p in order}, source_order=order,
                    tool=tool, config=compile_config(m, name), mutation=mutation, generate=generate, link=link)
    receipt = BUILD / 'builds' / (name + '.json')
    binary = BUILD / 'bin' / name
    if receipt.is_file() and binary.is_file():
        old = read(receipt)
        if old['identity'] == identity and old['binary_sha256'] == sha(binary) and all(old[k]['exit_code'] == 0 and not old[k]['timed_out'] and sha(ROOT / old[k]['log']) == old[k]['log_sha256'] for k in ('generate', 'link')):
            print('CPU15_POLICY_RECOVERY_BUILD_CURRENT ' + name, flush=True)
            return old
    obj = compile_directory(ROOT, name)
    # Re-run generation for the exact current source set. Verilator preserves
    # unchanged generated units; make may reuse those units after an interrupted
    # build. Successful builds still remove objects after retaining the ELF.
    obj.mkdir(parents=True, exist_ok=True)
    print('CPU15_POLICY_RECOVERY_BUILD ' + name, flush=True)
    generated = execute(generate, BUILD / 'build-logs' / (name + '-generate.log'), 900)
    require(not generated['timed_out'] and generated['exit_code'] == 0,
            'Verilator failed: ' + generated['log'])
    linked = execute(link, BUILD / 'build-logs' / (name + '-link.log'), 3600)
    require(not linked['timed_out'] and linked['exit_code'] == 0,
            'Native build failed: ' + linked['log'])
    require(identity['source_hashes'] == {p: sha(ROOT / p) for p in order}, 'Sources changed during compilation')
    binary.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(obj / 'cpu15_policy_recovery', binary)
    record = dict(name=name, workspace=str(ROOT), jobs=jobs, identity=identity,
                  binary=rel(binary), binary_sha256=sha(binary), generate=generated, link=linked)
    save(receipt, record)
    shutil.rmtree(obj)
    return record

def metrics(line, marker):
    require(line.startswith(marker + ' '), 'Wrong result marker')
    fields = line[len(marker)+1:].split()
    require(fields and all(re.fullmatch(r'[a-z][a-z0-9_]*=[0-9]+', x) for x in fields), 'Malformed metrics')
    result = {k: int(v) for k, v in [x.split('=') for x in fields]}
    require(len(result) == len(fields), 'Duplicate result metric')
    return result

def outcome(text, run, row):
    lines = text.splitlines()
    begins = [line for line in lines if line.startswith(row['begin'] + ' ')]
    require(len(begins) == 1 and metrics(begins[0], row['begin']) == {'seed': run['seed'], **row['begin_fields']},
            'Wrong execution identity')
    require(not re.search(r'Segmentation fault|TIMEOUT|WATCHDOG|%Warning|AddressSanitizer|runtime error:', text),
            'Unexpected runtime diagnostic')
    passes = [line for line in lines if re.search(r'\bCPU15_[A-Z0-9_]+_PASS\b', line)]
    errors = [line for line in lines if re.search(r'%Fatal:|%Error:', line)]
    if 'fatal_id' in run:
        require(not passes, 'Mutation printed a positive pass')
        fatal = run['fatal_id']
        pattern = r'^\[([0-9]+)\] %Fatal: ([^:\n]+):([0-9]+): Assertion failed in [^:\n]+: ' + re.escape(fatal) + r'(?: .*)?$'
        found = [re.fullmatch(pattern, line) for line in errors]
        found = [match for match in found if match]
        require(len(found) == 1 and text.count(fatal) == 1, 'Mutation did not fail at its exact independent checker')
        match = found[0]
        sources = [name for name in row['checker_sources'] if match.group(2) in (name, Path(name).name)]
        require(len(sources) == 1, 'Negative failed outside its independent SV checker')
        require(errors == [match.group(0), '%Error: ' + sources[0] + ':' + match.group(3) + ': Verilog $stop'],
                'Additional or mismatched native failure')
        require(lines.index(begins[0]) < lines.index(match.group(0)), 'Failure precedes execution identity')
        return dict(fatal_id=fatal, diagnostic=match.group(0), checker_source=sources[0], checker_line=int(match.group(3)), tick=int(match.group(1)))
    require(not errors and not re.search(r'Assertion failed|\bFATAL\b|Aborting', text), 'Positive native execution failed')
    require(len(passes) == 1 and passes[0].startswith(row['pass'] + ' '), 'Missing or duplicate positive completion')
    result = metrics(passes[0], row['pass'])
    require(set(result) == set(row['metrics']), 'Missing or extra result metric')
    require(result['coverage_hit'] == result['coverage_defined'] > 0, 'Unclosed observation coverage')
    for key, expected in row.get('exact', {}).items():
        require(result.get(key) == expected, 'Wrong exact observation: ' + key)
    for key, expected in row.get('minimum', {}).items():
        require(result.get(key, -1) >= expected, 'Vacuous observation: ' + key)
    require(lines.index(begins[0]) < lines.index(passes[0]), 'Reordered execution markers')
    return result

def check_cases(text, run, m):
    if 'fatal_id' in run:
        return
    name = run['build'];contract = m['case_contracts'][name];row = config(m, name)
    observed = outcome(text, run, row)
    lines = text.splitlines();start = next(i for i,line in enumerate(lines) if line.startswith(row['begin']+' '))
    end = next(i for i,line in enumerate(lines) if line.startswith(row['pass']+' '))
    records = [(i,metrics(line,contract['marker'])) for i,line in enumerate(lines) if line.startswith(contract['marker']+' ')]
    require(len(records) == len(contract['rows']) == observed['cases'], 'Missing or extra native profile result')
    for (index,actual),expected in zip(records,contract['rows']):
        require(start < index < end and set(actual) == set(contract['fields']), 'Malformed or misplaced native profile')
        require(all(actual[key] == value for key,value in expected.items()), 'Changed native profile product')
        require(all(actual[key] >= value for key,value in contract['minimum'].items()), 'Vacuous native profile')
        if name == 'runahead-reset':
            require(actual['owners'] == actual['provider_accepted'] == actual['provider_returned'], 'Undrained recovery ownership')
    for case_key,total_key in contract['sums'].items():
        require(sum(actual[case_key] for _,actual in records) == observed[total_key], 'Native profile totals disagree')

def native_coverage(raw, m, name):
    base = m['builds'][name].get('base', name)
    declared = m['coverage_inventory'][base]
    observed = {'ordinary': {}, 'illegal': {}}
    lines = raw.decode('utf-8').splitlines()
    require(lines and lines[0] == '# SystemC::Coverage-3', 'Wrong native coverage format')
    for line in lines[1:]:
        match = re.fullmatch(r"C '(.*)' ([0-9]+)", line)
        require(match is not None, 'Malformed native coverage counter')
        fields = dict(item.split('\x02', 1) for item in match.group(1).split('\x01')[1:])
        require(len(fields) == len(match.group(1).split('\x01')[1:]), 'Duplicate native metadata')
        require(fields.get('t') == 'covergroup' and fields.get('f') == declared['source'], 'Unexpected native coverage source')
        kind = 'illegal' if fields.get('Bt') == 'illegal' else 'ordinary'
        require(fields.get('Bt', '') in ('', 'illegal'), 'Unexpected coverage counter category')
        key = fields['h']
        require(key.endswith('.' + fields['B']), 'Native bin hierarchy disagrees')
        require(key not in observed[kind], 'Repeated native bin identity')
        observed[kind][key] = int(match.group(2))
    require({kind: sorted(bins) for kind, bins in observed.items()} ==
            {kind: declared[kind] for kind in observed}, 'Changed native functional inventory')
    require(all(value > 0 for value in observed['ordinary'].values()) and
            not any(observed['illegal'].values()), 'Unclosed or illegal native coverage')
    return observed

def verify_runtime():
    pinned = read(ROOT / 'cores/cpu15/verification/wave1-toolchain.json')
    for name, expected in pinned['files'].items():
        require(sha(ROOT / name) == expected, 'Changed pinned runtime file: ' + name)
    return pinned['files']

def aggregate_observations(m, observations):
    result = {}
    for build_name, requirements in m['aggregate_minimum'].items():
        selected = [observations[row['name']] for row in m['runs']
                    if row['build'] == build_name and 'fatal_id' not in row]
        result[build_name] = {metric: sum(row[metric] for row in selected)
                              for metric in requirements}
        for metric, minimum in requirements.items():
            require(result[build_name][metric] >= minimum,
                    'Unobserved aggregate case: ' + build_name + '/' + metric)
    return result

def run_tests(m, jobs, selected):
    for run in m['runs']:
        if selected and run['name'] not in selected and run['build'] not in selected:
            continue
        built = build(m, run['build'], jobs)
        before = source_hashes(m)
        runtime = verify_runtime()
        cov = BUILD / 'coverage' / (run['name'] + '.dat')
        cov.parent.mkdir(parents=True, exist_ok=True)
        cov.unlink(missing_ok=True)
        command = [str(ROOT / built['binary']), '+SEED=' + str(run['seed']), *run.get('arguments', []),
                   '+verilator+coverage+file+' + str(cov)]
        executed = execute(command, BUILD / 'logs' / (run['name'] + '.log'), 600)
        require(not executed['timed_out'] and executed['exit_code'] in ((1, -6) if 'fatal_id' in run else (0,)),
                'Unexpected native result: ' + run['name'])
        log_text = (ROOT / executed['log']).read_text()
        observed = outcome(log_text, run, config(m, run['build']))
        check_cases(log_text, run, m)
        coverage = None
        if 'fatal_id' not in run:
            require(cov.is_file(), 'Missing native coverage database')
            raw = cov.read_bytes()
            compressed = cov.with_suffix('.dat.gz')
            compressed.write_bytes(gzip.compress(raw, compresslevel=9, mtime=0))
            coverage = dict(path=rel(compressed), sha256=sha(compressed), raw_sha256=hashlib.sha256(raw).hexdigest(), raw_bytes=len(raw),
                            functional=native_coverage(raw, m, run['build']))
        require(source_hashes(m) == before, 'Inputs changed during native execution')
        save(BUILD / 'receipts' / (run['name'] + '.json'), dict(run=run, source_hashes=before,
             build_sha256=sha(BUILD / 'builds' / (run['build'] + '.json')), binary_sha256=built['binary_sha256'],
             execution=executed, observations=observed, coverage=coverage, runtime_binding=runtime))
        print('CPU15_POLICY_RECOVERY_RUN_PASS ' + run['name'], flush=True)

def collect(m, root=ROOT):
    current = source_hashes(m)
    require({p.name for p in (root / rel(BUILD / 'receipts')).glob('*.json')} == {r['name'] + '.json' for r in m['runs']}, 'Missing or extra native receipts')
    require({p.name for p in (root / rel(BUILD / 'builds')).glob('*.json')} == {name + '.json' for name in m['builds']}, 'Missing or extra build receipts')
    paths = set()
    builds = {}
    def get(path):
        return root / rel(path)
    for name in m['builds']:
        path = BUILD / 'builds' / (name + '.json')
        record = read(get(path)); paths.add(rel(path))
        order, mutation = sources(m, name)
        wanted = {p: sha((root if mutation and p == mutation['variant'] else ROOT) / p) for p in order}
        identity = record['identity']
        pinned = read(ROOT / 'cores/cpu15/verification/wave1-toolchain.json')
        require(record['name'] == name and Path(record['workspace']).is_absolute() and
                '..' not in Path(record['workspace']).parts and record['jobs'] in (1, 2), 'Invalid build identity')
        require(identity['tool']['compiler'] == str(Path(record['workspace']) / '.tools/python/verilator/bin/verilator') and Path(identity['tool']['host_compiler']).is_absolute() and re.fullmatch(r'[0-9a-f]{64}', identity['tool']['host_sha256']), 'Changed tool paths or identity')
        require(identity['tool']['version'] == pinned['version'] and identity['tool']['compiler_sha256'] ==
                pinned['files']['.tools/python/verilator/bin/verilator'], 'Changed pinned compiler identity')
        require(identity['source_hashes'] == wanted and identity['source_order'] == order and
                identity['config'] == compile_config(m, name) and identity['mutation'] == mutation, 'Stale compiled source/configuration')
        generate, link = commands(m, name, record['jobs'], identity['tool'], record['workspace'])
        require(identity['generate'] == generate and identity['link'] == link, 'Changed compiler recipe')
        for kind, command in [('generate', generate), ('link', link)]:
            result = record[kind]
            require(result['log'] == rel(BUILD / 'build-logs' / (name + '-' + kind + '.log')), 'Changed compiler log path')
            require(result['command'] == command and result['exit_code'] == 0 and not result['timed_out'] and
                    sha(root / result['log']) == result['log_sha256'], 'Altered compiler execution')
            paths.add(result['log'])
        require(record['binary'] == rel(BUILD / 'bin' / name) and sha(root / record['binary']) == record['binary_sha256'] and
                (root / record['binary']).read_bytes()[:4] == b'\x7fELF', 'Changed or missing native binary')
        paths.add(record['binary'])
        if mutation:
            require(sha(root / mutation['variant']) == mutation['variant_sha256'], 'Changed compiled production mutant')
            paths.add(mutation['variant'])
        builds[name] = record
    observations = {}
    for run in m['runs']:
        path = BUILD / 'receipts' / (run['name'] + '.json')
        record = read(get(path)); paths.add(rel(path))
        built = builds[run['build']]
        require(record['run'] == run and record['source_hashes'] == current and
                record['build_sha256'] == sha(get(BUILD / 'builds' / (run['build'] + '.json'))) and
                record['binary_sha256'] == built['binary_sha256'] and
                record['runtime_binding'] == read(ROOT / 'cores/cpu15/verification/wave1-toolchain.json')['files'], 'Stale execution identity')
        execution = record['execution']
        cov = BUILD / 'coverage' / (run['name'] + '.dat')
        expected_command = [str(Path(built['workspace']) / built['binary']), '+SEED=' + str(run['seed']), *run.get('arguments', []),
                            '+verilator+coverage+file+' + str(Path(built['workspace']) / rel(cov))]
        require(execution['log'] == rel(BUILD / 'logs' / (run['name'] + '.log')), 'Changed execution log path')
        require(execution['command'] == expected_command and not execution['timed_out'] and
                execution['exit_code'] in ((1, -6) if 'fatal_id' in run else (0,)) and
                sha(root / execution['log']) == execution['log_sha256'], 'Altered native execution')
        log_text = (root / execution['log']).read_text()
        observed = outcome(log_text, run, config(m, run['build']))
        check_cases(log_text, run, m)
        require(observed == record['observations'], 'Altered native observations')
        observations[run['name']] = observed; paths.add(execution['log'])
        coverage = record['coverage']
        if 'fatal_id' in run:
            require(coverage is None, 'Failed mutation earned coverage credit')
        else:
            require(coverage['path'] == rel(cov) + '.gz' and sha(root / coverage['path']) == coverage['sha256'], 'Altered coverage archive')
            raw = gzip.decompress((root / coverage['path']).read_bytes())
            require(hashlib.sha256(raw).hexdigest() == coverage['raw_sha256'] and len(raw) == coverage['raw_bytes'], 'Changed native coverage')
            require(native_coverage(raw, m, run['build']) == coverage['functional'], 'Changed native bin observations')
            paths.add(coverage['path'])
    return dict(schema_version=1, cpu=15, status='pass', scope=m['scope'], stage_graduation='open',
                verification_closure='not_claimed', source_hashes=current, observations=observations,
                aggregate_observations=aggregate_observations(m, observations),
                artifacts={p: dict(sha256=sha(root / p), bytes=(root / p).stat().st_size) for p in sorted(paths)})

def publish(m):
    record = collect(m)
    with zipfile.ZipFile(ARCHIVE, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name in record['artifacts']:
            archive.write(ROOT / name, name)
    record['archive'] = dict(path=rel(ARCHIVE), sha256=sha(ARCHIVE), bytes=ARCHIVE.stat().st_size)
    save(CERTIFICATE, record)
    validate(m)

def validate(m):
    record = read(CERTIFICATE)
    require(record['archive'] == dict(path=rel(ARCHIVE), sha256=sha(ARCHIVE), bytes=ARCHIVE.stat().st_size), 'Changed evidence archive')
    with tempfile.TemporaryDirectory(prefix='cpu15-policy-recovery-audit-') as temp:
        root = Path(temp)
        with zipfile.ZipFile(ARCHIVE) as archive:
            require(len(archive.namelist()) == len(set(archive.namelist())) and set(archive.namelist()) == set(record['artifacts']), 'Changed archive membership')
            for name in archive.namelist():
                require(not Path(name).is_absolute() and '..' not in Path(name).parts, 'Unsafe archive path')
                data = archive.read(name)
                require(record['artifacts'][name] == dict(sha256=hashlib.sha256(data).hexdigest(), bytes=len(data)), 'Changed archive bytes')
                target = root / name; target.parent.mkdir(parents=True, exist_ok=True); target.write_bytes(data)
        actual = collect(m, root)
        require({k: v for k, v in record.items() if k != 'archive'} == actual, 'Altered or overstated evidence certificate')
    print('CPU15_POLICY_RECOVERY_ARCHIVE_PASS stage_graduation=open', flush=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['build', 'test', 'run', 'publish', 'validate'])
    parser.add_argument('--only', action='append')
    parser.add_argument('--jobs', type=int, choices=[1, 2], default=1)
    args = parser.parse_args(); m = manifest()
    require(not args.only or set(args.only) <= set(m['builds']) | {r['name'] for r in m['runs']}, 'Unknown run or build')
    if args.action == 'build':
        for name in m['builds']:
            if not args.only or name in args.only:
                build(m, name, args.jobs)
    if args.action in ['test', 'run']:
        run_tests(m, args.jobs, args.only)
    if args.action in ['run', 'publish']:
        publish(m)
    if args.action == 'validate':
        validate(m)

if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, KeyError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        print('CPU15_POLICY_RECOVERY_REJECT ' + str(error), flush=True)
        raise SystemExit(1)

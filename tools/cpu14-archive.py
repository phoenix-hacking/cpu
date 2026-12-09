#!/usr/bin/env python3
"""Recheck native CPU14 receipts, raw logs and coverage in a clean checkout.

No compiler or simulator is executed. Executable hashes describe the recorded
execution; they do not assert that those executables are installed here. All
current source bytes, commands, inventory, outcomes and coverage remain checked.
"""
from __future__ import annotations
import argparse
from collections import Counter
from datetime import datetime
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import tarfile
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]

def require(ok, message):
    if not ok:
        raise ValueError(message)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def safe(name):
    path = PurePosixPath(name)
    require(isinstance(name, str) and name and not path.is_absolute() and
            '..' not in path.parts and str(path) == name, 'unsafe relative path')
    return name

def load_runner(driver, root=ROOT):
    path = root / safe(driver)
    spec = importlib.util.spec_from_file_location('cpu14_archive_driver', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return getattr(module, 'runner', module)

def validate(driver='tools/cpu14-wave3.py', root=ROOT):
    runner = load_runner(driver, root)
    data = runner.read_manifest()
    report = json.loads(runner.EVIDENCE.read_text())
    wave = data['wave']
    require(report['schema_version'] == 1 and report['cpu'] == 14 and
            wave in (1,2,3) and report['wave'] == wave and report['status'] == 'pass', 'wrong native report')
    sources = runner.source_hashes(data)
    require(report['source_hashes'] == sources, 'native evidence has stale source bytes: ' + driver)
    archive = report['execution_archive']
    require(archive['path'] == runner.relative(runner.EVIDENCE.with_name(f'wave{wave}-run.zip')),
            'unexpected native archive location')
    archive_path = root / safe(archive['path'])
    require(digest(archive_path.read_bytes()) == archive['sha256'], 'native archive digest changed')
    with zipfile.ZipFile(archive_path) as saved:
        names = saved.namelist()
        require(len(names) == len(set(names)) and set(names) == set(archive['files']),
                'native ZIP inventory changed')
        files = {}
        for name in names:
            safe(name)
            files[name] = saved.read(name)
            require(digest(files[name]) == archive['files'][name], 'changed member: ' + name)
    used = set()
    build_prefix = str(runner.BUILD.relative_to(root)) + '/'
    def member(name):
        safe(name)
        require(name in files, 'missing native member: ' + name)
        used.add(name)
        return files[name]
    def record(name):
        return json.loads(member(name))
    def log_path(relative):
        require(relative.startswith(build_prefix), 'execution log escaped build directory')
        return relative[len(build_prefix):]
    def execution(row):
        require(type(row['exit_code']) is int and row['timed_out'] is False and
                row['elapsed_seconds'] >= 0 and
                datetime.fromisoformat(row['finished_at']) >= datetime.fromisoformat(row['started_at']),
                'invalid native execution receipt')
        payload = member(log_path(row['log']))
        require(digest(payload) == row['log_sha256'], 'execution log hash changed')
        return payload.decode()
    tool = report['tool']
    require(tool['version'].startswith('Verilator 5.054 ') and
            all(re.fullmatch('[0-9a-f]{64}', tool[k]) for k in
                ('sha256', 'verilator_bin_sha256', 'cxx_sha256')), 'invalid pinned compiler identity')
    # An old checkout may be absent. Relocate only the exact recorded repository
    # prefix in argv tokens; never replace source text, flags or tool versions.
    roots = set()
    recorded_directories = {}
    builds = {}
    for name in dict.fromkeys(row['tier'] for row in data['runs']):
        built = record('builds/' + name + '.json')
        command = built['steps'][0]['command']
        require(command.count('--Mdir') == 1, 'ambiguous compiler output directory')
        directory = command[command.index('--Mdir') + 1]
        if wave == 3:
            suffix = '/' + data['tiers'][name].get('build_directory', 'build/cpu14-wave3/native/' + name)
            require(directory.startswith('/') and directory.endswith(suffix), 'wrong build directory')
            roots.add(directory[:-len(suffix)])
        else:
            require(Path(directory).is_absolute() and Path(directory).name.startswith(f'cpu14-wave{wave}-{name}-'),
                    'wrong original temporary compiler directory')
            suffix = '/.tools/python/verilator/bin/verilator'
            require(tool['path'].startswith('/') and tool['path'].endswith(suffix), 'wrong original compiler path')
            roots.add(tool['path'][:-len(suffix)])
        recorded_directories[name] = directory
        builds[name] = built
    require(len(roots) == 1, 'inconsistent native checkout roots')
    previous_root = roots.pop()
    def relocate(value):
        if isinstance(value, list):
            return [relocate(v) for v in value]
        if isinstance(value, dict):
            return {k: relocate(v) for k, v in value.items()}
        if isinstance(value, str):
            if value.startswith(previous_root + '/'):
                return str(root) + value[len(previous_root):]
            for prefix in ('+incdir+', '+verilator+coverage+file+'):
                if value.startswith(prefix + previous_root + '/'):
                    return prefix + str(root) + value[len(prefix + previous_root):]
        return value
    current_tool = relocate(tool)
    def dependency():
        path = root / 'third_party/accellera/uvm-2020.3.2.tar.gz'
        sha = digest(path.read_bytes())
        require(sha == '4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb',
                'pinned UVM archive changed')
        result = {}
        with tarfile.open(path, 'r:gz') as bundle:
            for item in bundle.getmembers():
                parts = PurePosixPath(item.name).parts[1:]
                if item.isfile() and parts and parts[0] == 'src':
                    result['.tools/uvm/' + '/'.join(parts)] = digest(bundle.extractfile(item).read())
        require(result, 'empty UVM archive')
        return {'archive_sha256': sha, 'files': dict(sorted(result.items()))}
    runner.uvm_identity = dependency
    for name, built in builds.items():
        tier = data['tiers'][name]
        binary, _ = runner.build_paths(name)
        require(built['status'] == 'pass' and built['tier'] == name and
                relocate(built['inputs']) == runner.build_inputs(tier, current_tool) and
                built['fingerprint'] == runner.fingerprint(built['inputs']) and
                built['binary'] == runner.relative(binary) and
                re.fullmatch('[0-9a-f]{64}', built['binary_sha256']), 'changed build identity: ' + name)
        steps = built['steps']
        require(len(steps) == 2, 'wrong compiler step inventory')
        directory = (root / tier.get('build_directory', 'build/cpu14-wave3/native/' + name)
                     if wave == 3 else Path(recorded_directories[name]))
        link = steps[1]['command']
        require(link.count('-j') == 1 and link[link.index('-j') + 1].isdigit(), 'invalid compiler workers')
        jobs = int(link[link.index('-j') + 1])
        require(jobs >= 1, 'no compiler worker')
        commands = (runner.generation_command(name, tier, current_tool, directory),
                    runner.link_command(tier, directory, jobs))
        for suffix, step, command in zip(('generate', 'link'), steps, commands):
            execution(step)
            require(step['exit_code'] == 0 and relocate(step['command']) == command and
                    step['log'] == build_prefix + 'builds/' + name + '-' + suffix + '.log',
                    'changed compiler invocation: ' + name)
    lint = record('lint.json')
    require(lint == report['lint'] and lint['status'] == 'pass' and lint['tool'] == tool and
            lint['source_hashes'] == sources and len(lint['runs']) == len(data['lint']), 'stale lint inventory')
    for spec, row in zip(data['lint'], lint['runs']):
        execution(row)
        require(row['exit_code'] == 0 and relocate(row['command']) == runner.lint_command(spec, current_tool) and
                row['log'] == build_prefix + 'lint/' + spec['name'] + '.log', 'changed strict lint invocation')
    bins = {kind: Counter() for kind in ('ordinary', 'ignore', 'illegal')}
    inventory = None
    records = []
    with tempfile.TemporaryDirectory(prefix='cpu14-native-coverage-') as temporary:
        for spec in data['runs']:
            name, tier = spec['name'], data['tiers'][spec['tier']]
            row = record('results/' + name + '.run.json')
            text = execution(row)
            expected = 'expected_failure' if spec.get('fatal_id') else 'pass'
            built = builds[spec['tier']]
            binary, _ = runner.build_paths(spec['tier'])
            command, coverage = (runner.run_command(data, spec, binary) if wave == 3 else
                                 ([str(binary), '+SEED=' + str(spec['seed']), *spec.get('arguments', [])], None))
            accepted_exit = (runner.accepted_exit(spec, tier, row['exit_code']) if wave == 3 else
                             row['exit_code'] != 0 if spec.get('fatal_id') else row['exit_code'] == 0)
            require(row['name'] == name and row['tier'] == spec['tier'] and row['seed'] == spec['seed'] and
                    row['status'] == expected and row['source_hashes'] == sources and
                    row['log'] == build_prefix + 'results/' + name + '.log' and
                    row['binary_sha256'] == built['binary_sha256'] and row['build_fingerprint'] == built['fingerprint'] and
                    relocate(row['command']) == command and accepted_exit and
                    row['observations'] == runner.observations(text, spec, tier), 'changed native outcome: ' + name)
            if coverage:
                relative = runner.relative(coverage)
                payload = member(log_path(relative))
                require(row['coverage'] == {'path': relative, 'sha256': digest(payload)}, 'changed raw coverage')
                path = Path(temporary) / (name + '.dat.gz')
                path.write_bytes(payload)
                observed = runner.coverage_bins(path, set(data['coverage_sources']))
                defined = {kind: set(values) for kind, values in observed.items()}
                require(inventory is None or inventory == defined, 'coverage bin inventory changed')
                inventory = defined
                for kind in bins:
                    bins[kind].update(observed[kind])
            else:
                require(row.get('coverage') is None, 'nonpositive/non-UVM coverage contribution')
            records.append(row)
    functional = {kind: {'defined': len(values), 'hit': sum(n > 0 for n in values.values()),
                  'unhit': sorted(k for k, n in values.items() if n == 0),
                  'counts': dict(sorted(values.items()))} for kind, values in bins.items()}
    if any(tier.get('uvm') for tier in data['tiers'].values()):
        require(functional['ordinary']['defined'] and not functional['ordinary']['unhit'] and
                functional['illegal']['hit'] == 0, 'functional coverage gate failed')
    require(report['runs'] == records and (report['functional_coverage'] == functional if wave == 3 else 'functional_coverage' not in report) and
            report['positive_runs'] == sum(r['status'] == 'pass' for r in records) and
            report['checker_negatives'] == sum(r['status'] == 'expected_failure' for r in records) and
            report['wave_milestones'] == data['wave_milestones'] and report['implementation_waves'] == 3 and
            used == set(files), 'report summary or exact artifact inventory changed')
    return {'driver': driver, 'positive_runs': report['positive_runs'], 'checker_negatives': report['checker_negatives'],
            'functional_coverage': {kind: {k: v for k, v in values.items() if k != 'counts'} for kind, values in functional.items()},
            'source_hashes': sources, 'archive_sha256': archive['sha256'],
            'report_sha256': digest(runner.EVIDENCE.read_bytes())}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--driver', default='tools/cpu14-wave3.py')
    args = parser.parse_args()
    try:
        result = validate(args.driver)
        print('CPU14_NATIVE_ARCHIVE_PASS ' + json.dumps({k: v for k, v in result.items() if k != 'source_hashes'}, sort_keys=True))
        return 0
    except (ValueError, OSError, KeyError, RuntimeError, zipfile.BadZipFile) as error:
        print('FAIL CPU14 native archive:', error)
        return 1

if __name__ == '__main__':
    raise SystemExit(main())

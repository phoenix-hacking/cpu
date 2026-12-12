#!/usr/bin/env python3
"""Archive and recheck inherited native compiler logs without installed tools.

The executors and their existing receipts are unchanged. This companion derives
the exact compiler recipes from the frozen inherited builder's configuration and
the pinned dependencies, then checks its recorded commands and raw build logs.
Only the recorded checkout prefix is relocated. No compiler, simulator, or
subprocess is invoked by validation.
"""
from __future__ import annotations

import argparse
from datetime import datetime
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import sys
import tarfile

ROOT = Path(__file__).resolve().parents[1]
UVM_ARCHIVE = 'third_party/accellera/uvm-2020.3.2.tar.gz'
UVM_SHA256 = '4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb'
TOOL_PATH = '.tools/python/verilator/bin/verilator'
VERSION = 'Verilator 5.054 2026-11-01 rev v5.054'
CAMPAIGNS = {
    'canonical': ('cores/cpu14/verification/inherited', 'build/cpu14-inherited'),
    'width': ('cores/cpu14/verification/inherited/width', 'build/cpu14-inherited-width'),
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read(path):
    return json.loads(path.read_text())


def fingerprint(value):
    return sha(json.dumps(value, sort_keys=True, separators=(',', ':')).encode())


def loader(root):
    # Imported modules supply path discovery and the unchanged CPU13 make recipe;
    # their compiler/tool-detection functions are never called here.
    sys.path.insert(0, str(root / 'tools'))
    try:
        spec = importlib.util.spec_from_file_location(
            'cpu14_inherited_build_archive_runner', root / 'tools/cpu14-inherited.py')
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
    finally:
        sys.path.pop(0)
    return runner


def pinned_uvm(root):
    archive = root / UVM_ARCHIVE
    require(sha(archive.read_bytes()) == UVM_SHA256, 'pinned UVM archive changed')
    files = {}
    with tarfile.open(archive, 'r:gz') as bundle:
        for member in bundle.getmembers():
            parts = PurePosixPath(member.name).parts[1:]
            if member.isfile() and parts and parts[0] == 'src':
                files['.tools/uvm/' + '/'.join(parts)] = sha(bundle.extractfile(member).read())
    require(files, 'pinned UVM source archive is empty')
    return files


def expected_commands(config, receipt, build_directory, runner):
    """Reconstruct the frozen builder's argv, retaining only its original root."""
    group, top = config['build_group'], config['top']
    binary = build_directory + '/bin/' + group + '/V' + top
    generation, link = receipt['generation_command'], receipt['link_command']
    require(isinstance(generation, list) and isinstance(link, list) and
            all(isinstance(arg, str) for arg in generation + link), 'invalid compiler argv')
    require(generation.count('-o') == 1 and link.count('-j') == 1, 'ambiguous build argv')
    output = generation[generation.index('-o') + 1]
    suffix = '/' + binary
    require(output.startswith('/') and output.endswith(suffix), 'wrong native compiler output')
    old_root = output[:-len(suffix)]
    require(old_root and '..' not in PurePosixPath(old_root).parts and
            str(PurePosixPath(old_root)) == old_root, 'invalid recorded checkout prefix')
    workers = link[link.index('-j') + 1]
    require(re.fullmatch('[1-9][0-9]*', workers) is not None, 'invalid compiler worker count')
    work = build_directory + '/generated/' + group
    command = [old_root + '/' + TOOL_PATH, '--cc', '--exe', '--main',
               '--output-split-cfuncs', '500', '--timing', '--assert', '-j', workers]
    if group == 'uvm':
        uvm = old_root + '/.tools/uvm'
        command += ['--coverage', '--trace', '--output-groups', '64',
                    '--output-groups-size', '33554432', '-MAKEFLAGS',
                    'OPT_FAST=-O0 OPT_SLOW=-O0', '-Wno-fatal', '-Wno-lint',
                    '-Wno-style', '-Wno-TIMESCALEMOD', '+define+UVM_NO_DPI',
                    '+incdir+' + uvm + '/src', uvm + '/src/uvm_pkg.sv']
    else:
        command += ['--output-groups', '16', '--output-groups-size', '8388608',
                    '-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY']
    command += [f'-G{key}={value}' for key, value in config.get('parameters', {}).items()]
    command += config['sources'] + ['--top-module', top, '--Mdir', work, '-o', output]
    expected_link = runner.oracle.staged_link_command(Path(old_root) / work, top, int(workers))
    if 'host_recipe' in config:
        if group == 'frontend-matrix':
            require(config['host_recipe'] == 'frontend-matrix-hot-o1-slow-o0-v1' and
                    config.get('mapped_actual_path') == 'unchanged_isolated_component' and
                    all(path in config.get('assets', []) for path in
                        ('tools/cpu14-inherited-frontend-matrix.py', 'tools/cpu14-inherited-optimized.py')),
                    'unknown or unbound isolated frontend matrix host recipe')
        else:
            expected_recipe = 'uvm-hot-o1-slow-o0-v1' if group == 'uvm' else 'core-hot-o1-slow-o0-v1'
            require(config['host_recipe'] == expected_recipe and
                    (group == 'uvm' or config.get('mapped_actual_path') == 'qualified_core') and
                    'tools/cpu14-inherited-optimized.py' in config.get('assets', []),
                    'unknown or unbound inherited host compilation recipe')
        expected_link[expected_link.index('OPT_FAST=-O0')] = 'OPT_FAST=-O1'
    require(generation == command and link == expected_link, 'native compiler command changed')
    require(receipt['binary'] == binary, 'native binary path changed')
    return old_root


def validate_build(config, receipt, group, build_directory, runner, root, logs, uvm_files=None):
    """Check one declared build; logs maps generation/link to exact raw bytes."""
    require(receipt['schema_version'] == 1 and receipt['status'] == 'built' and
            config['build_group'] == group, 'invalid inherited build receipt')
    require(datetime.fromisoformat(receipt['built_at']).tzinfo is not None,
            'build timestamp has no timezone')
    inputs = receipt['inputs']
    require(receipt['build_fingerprint'] == fingerprint(inputs) and
            inputs['configuration'] == config, 'inherited build identity changed')
    require(re.fullmatch('[0-9a-f]{64}', receipt['binary_sha256']) is not None,
            'invalid recorded native binary digest')
    sources = {path.relative_to(root).as_posix(): sha(path.read_bytes())
               for path in runner.source_files(config)}
    require(inputs['source_hashes'] == sources and
            inputs['origin_sha256'] == sha((root / 'cores/cpu14/verification/inherited/original-contract.json').read_bytes()),
            'inherited compiler input bytes changed')
    tool = inputs['tool']
    require(set(tool) == {'path', 'sha256', 'version'} and tool['path'] == TOOL_PATH and
            tool['version'] == VERSION and re.fullmatch('[0-9a-f]{64}', tool['sha256']) is not None,
            'invalid pinned inherited compiler identity')
    keys = {'configuration', 'source_hashes', 'origin_sha256', 'tool'}
    if group == 'uvm':
        keys |= {'uvm_archive_sha256', 'uvm_sources'}
        require(inputs['uvm_archive_sha256'] == UVM_SHA256 and
                inputs['uvm_sources'] == (pinned_uvm(root) if uvm_files is None else uvm_files),
                'inherited build used different UVM source bytes')
    require(set(inputs) == keys, 'compiler input inventory changed')
    old_root = expected_commands(config, receipt, build_directory, runner)
    require(set(logs) == {'generation', 'link'}, 'compiler log inventory changed')
    for kind, suffix in (('generation', 'generate'), ('link', 'link')):
        relative = build_directory + '/build-logs/' + group + '-' + suffix + '.log'
        require(receipt[kind + '_log'] == relative and
                sha(logs[kind]) == receipt[kind + '_log_sha256'], 'compiler log bytes changed')
        text = logs[kind].decode()
        require(re.search(r'^%Error|^make(?:\[[0-9]+\])?: \*\*\*|^(?:g\+\+|gcc|cc1plus): (?:fatal )?error:',
                          text, re.M) is None, 'failed compiler step in archived log')
        if kind == 'generation':
            require(VERSION in text, 'native generation log omitted pinned compiler report')
        else:
            directory = old_root + '/' + build_directory + '/generated/' + group
            require("make: Leaving directory '" + directory + "'" in text,
                    'native link log omitted completed make step')
    return [group + '-generate.log', group + '-link.log']


def campaign(name, root, copy=False):
    base, build_directory = CAMPAIGNS[name]
    manifest = read(root / base / 'sources.json')
    evidence = root / base / 'evidence'
    summary = read(evidence / 'summary.json')
    runner = loader(root)
    configurations = {}
    for tier, config in manifest['tiers'].items():
        normalized = manifest['tiers']['fast'] if tier == 'inherited' else config
        configurations[normalized['build_group']] = normalized
    require(set(summary['builds']) == set(configurations), 'inherited build archive is incomplete')
    files = []
    sources = {path: sha((root / path).read_bytes()) for path in (
        'tools/cpu14-inherited-build-archive.py', 'tools/cpu14-inherited.py',
        'tools/cpu13.py', 'tools/cpu13_evidence.py', 'tools/cpu14-inherited-coverage.py',
        'cores/cpu14/verification/inherited/original-contract.json', base + '/sources.json')}
    uvm_files = pinned_uvm(root) if 'uvm' in configurations else None
    if uvm_files is not None:
        sources[UVM_ARCHIVE] = UVM_SHA256
    for group, config in sorted(configurations.items()):
        receipt = read(evidence / 'builds' / (group + '.build.json'))
        require(receipt == summary['builds'][group], 'summary/build receipt mismatch')
        source = root / build_directory / 'build-logs' if copy else evidence / 'build-logs'
        logs = {kind: (source / (group + '-' + suffix + '.log')).read_bytes()
                for kind, suffix in (('generation', 'generate'), ('link', 'link'))}
        names = validate_build(config, receipt, group, build_directory, runner, root, logs, uvm_files)
        for path, digest in receipt['inputs']['source_hashes'].items():
            require(path not in sources or sources[path] == digest, 'conflicting compiler source identity')
            sources[path] = digest
        if copy:
            (evidence / 'build-logs').mkdir(parents=True, exist_ok=True)
            for file in names:
                shutil.copyfile(source / file, evidence / 'build-logs' / file)
        files.extend(base + '/evidence/build-logs/' + file for file in names)
    expected = {Path(path).name for path in files}
    directory = evidence / 'build-logs'
    actual = {path.name for path in directory.iterdir()}
    if copy:
        for orphan in actual - expected:
            require((directory / orphan).is_file(), 'unexpected directory in compiler archive')
            (directory / orphan).unlink()
    else:
        require(actual == expected, 'extra or missing archived compiler log')
    return {'campaign': name, 'builds': len(configurations), 'files': sorted(files),
            'artifacts': {path: sha((root / path).read_bytes()) for path in sorted(files)},
            'source_hashes': dict(sorted(sources.items()))}


def prepare(selected='all', root=ROOT):
    names = CAMPAIGNS if selected == 'all' else [selected]
    return [campaign(name, Path(root), copy=True) for name in names]


def validate(selected='all', root=ROOT):
    names = CAMPAIGNS if selected == 'all' else [selected]
    return [campaign(name, Path(root)) for name in names]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', nargs='?', default='validate', choices=['prepare', 'validate'])
    parser.add_argument('--campaign', choices=['all', *CAMPAIGNS], default='all')
    args = parser.parse_args()
    try:
        result = (prepare if args.action == 'prepare' else validate)(args.campaign)
        print('CPU14_INHERITED_BUILD_ARCHIVE_PASS ' + json.dumps([
            {'campaign': item['campaign'], 'builds': item['builds'],
             'archived_logs': len(item['files']), 'source_files': len(item['source_hashes'])}
            for item in result], sort_keys=True))
        return 0
    except (ValueError, OSError, KeyError, IndexError) as error:
        print('FAIL CPU14 inherited compiler archive:', error, file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())

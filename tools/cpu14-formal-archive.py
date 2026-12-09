#!/usr/bin/env python3
"""Validate CPU14 formal receipts from their archives without executing a solver.

The original formal runner is unchanged. Its checker runs in a temporary relocated
checkout containing only current source files and the exact archived execution
members. Only argv[0]'s recorded checkout root is relocated; every remaining tool
argument, model, lowering, log, bound, property and witness is checked unchanged.
Recorded tool hashes attest the archived execution, not installed local tools.
"""
from __future__ import annotations
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import shutil
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]

def digest(data):
    return hashlib.sha256(data).hexdigest()

def checked_archive(root, report, target):
    meta = report['execution_archive']
    archive = root / meta['path']
    data = archive.read_bytes()
    if digest(data) != meta['sha256'] or len(data) != meta['bytes']:
        raise ValueError('archive bytes differ from receipt')
    members = meta['members']
    with zipfile.ZipFile(archive) as saved:
        names = saved.namelist()
        if len(names) != len(set(names)) or len(names) != meta['member_count'] or set(names) != set(members):
            raise ValueError('archive inventory differs from exact receipt')
        for name in names:
            path = PurePosixPath(name)
            if path.is_absolute() or '..' in path.parts or not name.startswith('build/cpu14/formal'):
                raise ValueError('unsafe archive path')
            data = saved.read(name)
            if members[name] != {'sha256': digest(data), 'bytes': len(data)}:
                raise ValueError('archive member differs: ' + name)
            destination = target / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_bytes(data)
    return archive

def validate_original(root=ROOT):
    source = root / 'cores/cpu14/verification/formal'
    report = json.loads((source / 'evidence.json').read_text())
    with tempfile.TemporaryDirectory(prefix='cpu14-formal-archive-') as directory:
        relocated = Path(directory)
        archive = checked_archive(root, report, relocated)
        for name, expected in report['source_hashes'].items():
            path = PurePosixPath(name)
            if path.is_absolute() or '..' in path.parts:
                raise ValueError('unsafe source path')
            original = root / name
            data = original.read_bytes()
            if digest(data) != expected:
                raise ValueError('current source differs: ' + name)
            copy = relocated / name
            copy.parent.mkdir(parents=True, exist_ok=True)
            copy.write_bytes(data)
        here = relocated / source.relative_to(root)
        shutil.copyfile(source / 'evidence.json', here / 'evidence.json')
        shutil.copyfile(archive, here / 'evidence-run.zip')
        spec = importlib.util.spec_from_file_location('cpu14_original_formal', here / 'run.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        manifest = json.loads((here / 'cases.json').read_text())
        prefixes = set()
        for case in manifest['cases'] + manifest['negatives']:
            record = json.loads((module.BUILD / case['name'] / 'result.json').read_text())
            for step in ('elaborate', 'safety', 'cover', 'negative'):
                if step in record:
                    executable = record[step]['command'][0]
                    suffix = '/.tools/formal/bin/' + ('yowasp-yosys' if step == 'elaborate' else 'yowasp-yosys-smtbmc')
                    if not executable.endswith(suffix) or not executable.startswith('/'):
                        raise ValueError('unexpected archived executable')
                    prefixes.add(executable[:-len(suffix)])
        if len(prefixes) != 1:
            raise ValueError('inconsistent archived checkout roots')
        recorded_root = prefixes.pop()
        original_commands = module.commands
        def relocated_commands(*args):
            commands = original_commands(*args)
            for command in commands.values():
                command[0] = recorded_root + '/' + str(Path(command[0]).relative_to(relocated))
            return commands
        module.commands = relocated_commands
        module.tool_identity = lambda env: report['tool_identity']
        previous = sys.argv
        sys.argv = [str(here / 'run.py'), '--validate']
        try:
            if module.main() != 0:
                raise ValueError('original archived formal validator failed')
        finally:
            sys.argv = previous
    return {'safety_cases': report['safety_cases'], 'reached_covers': report['reached_covers'],
            'checker_negative_count': report['checker_negative_count'],
            'archive_sha256': report['execution_archive']['sha256'],
            'certificate_sha256': digest((source / 'evidence.json').read_bytes())}

def validate_issue(root=ROOT):
    here = root / 'cores/cpu14/verification/formal-issue'
    spec = importlib.util.spec_from_file_location('cpu14_issue_formal', here / 'run.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.validate_archive()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--suite', choices=['original', 'issue', 'all'], default='all')
    args = parser.parse_args()
    try:
        results = {}
        if args.suite in ('original', 'all'):
            results['original'] = validate_original()
        if args.suite in ('issue', 'all'):
            results['issue'] = validate_issue()
        print('CPU14_FORMAL_ARCHIVE_PASS ' + json.dumps(results, sort_keys=True))
        return 0
    except (ValueError, KeyError, OSError, zipfile.BadZipFile) as error:
        print('FAIL CPU14 formal archive:', error, file=sys.stderr)
        return 1

if __name__ == '__main__':
    raise SystemExit(main())

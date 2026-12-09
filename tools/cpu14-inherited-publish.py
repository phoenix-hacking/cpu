#!/usr/bin/env python3
"""Publish both complete inherited archives with rollback on any failure.

The frozen runners copy coverage assets only when their destination is absent.
This companion first validates every current canonical/width execution and raw
compiler log, then gives both archivers fresh owned evidence directories. The
previous archives are restored if publication or independent validation fails.
No executor, codec, source program, outcome contract or coverage bin is changed.
"""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import re
import shutil
import sys
import tempfile
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[1]
DIRECTORIES = {
    'canonical': 'cores/cpu14/verification/inherited/evidence',
    'width': 'cores/cpu14/verification/inherited/width/evidence',
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def safe_path(root, relative):
    """Reject an escaping path or a symlink in any existing path component."""
    relative = Path(relative)
    require(not relative.is_absolute() and '..' not in relative.parts,
            'escaping publication path')
    current = root
    for part in relative.parts:
        current = current / part
        require(not current.is_symlink(), 'symlink in publication path: ' + str(current))
    require(current.resolve().is_relative_to(root), 'publication path escapes checkout')
    return current


def safe_tree(root, relative):
    path = safe_path(root, relative)
    if path.exists():
        require(path.is_dir(), 'publication evidence path is not a directory: ' + str(path))
        for child in path.rglob('*'):
            require(not child.is_symlink(), 'symlink inside publication evidence: ' + str(child))
            require(child.is_file() or child.is_dir(),
                    'unsupported entry inside publication evidence: ' + str(child))
    return path


def load(root):
    def module(name, filename):
        spec = importlib.util.spec_from_file_location(name, root / 'tools' / filename)
        value = importlib.util.module_from_spec(spec)
        sys.modules[name] = value
        spec.loader.exec_module(value)
        return value

    return SimpleNamespace(
        canonical=module('cpu14_publish_canonical', 'cpu14-inherited.py'),
        width=module('cpu14_publish_width', 'cpu14-inherited-width.py'),
        compiler=module('cpu14_publish_compiler', 'cpu14-inherited-build-archive.py'),
        policy=module('cpu14_publish_policy', 'finish-cpu14.py'),
    )


def prevalidate(root, modules):
    """Read every required live run and compiler log before touching evidence."""
    canonical, width = modules.canonical, modules.width
    data, original = canonical.manifest()
    width_data, width_original = width.load()
    modules.policy.inherited_contracts(data, original, width_data)
    campaigns = []
    for name, runner, manifest, origin in (
            ('canonical', canonical, data, original),
            ('width', width.ir, width_data, width_original)):
        runs = manifest['runs'] + manifest['adapter_controls']
        require(runs and len({row['name'] for row in runs}) == len(runs),
                'missing or duplicated publication outcome')
        summary = runner.report(manifest, origin, runs, archive=False)
        require([row['name'] for row in summary['runs']] == [row['name'] for row in runs],
                'prepublication report omitted a required outcome')
        configurations = {}
        for tier in manifest['tiers']:
            config = runner.normalized_config(manifest, tier)
            group = config['build_group']
            require(isinstance(group, str) and re.fullmatch(r'[A-Za-z0-9_-]+', group),
                    'invalid publication build group')
            require(group not in configurations or configurations[group] == config,
                    'conflicting shared build configurations')
            configurations[group] = config
        require(set(summary['builds']) == set(configurations),
                'prepublication compiler inventory is incomplete')
        campaigns.append({'name': name, 'runner': runner, 'manifest': manifest,
                          'summary': summary, 'configurations': configurations})

    # Reconstruct exact commands and inspect the actual generation/link bytes.
    # Archive validation alone is insufficient here: it could still refer to
    # a previous checkout's accepted compiler logs.
    uvm_files = modules.compiler.pinned_uvm(root)
    for campaign in campaigns:
        runner = campaign['runner']
        build_directory = runner.BUILD.relative_to(root).as_posix()
        for group, config in sorted(campaign['configurations'].items()):
            receipt = campaign['summary']['builds'][group]
            logs = {}
            for kind, suffix in (('generation', 'generate'), ('link', 'link')):
                relative = build_directory + '/build-logs/' + group + '-' + suffix + '.log'
                require(receipt[kind + '_log'] == relative, 'compiler log path changed')
                logs[kind] = safe_path(root, relative).read_bytes()
            modules.compiler.validate_build(config, receipt, group, build_directory,
                                            runner, root, logs, uvm_files)
    return campaigns


def publish_current(root, modules, campaigns):
    for campaign in campaigns:
        campaign['runner'].archive_report(campaign['manifest'], campaign['summary'])
    modules.compiler.prepare(root=root)
    canonical = modules.canonical.validate_archive()
    width = modules.width.validate_archive()
    union = modules.width.compute_union(canonical, width)
    modules.canonical.dump(modules.canonical.BASE / 'evidence/coverage-union.json', union)
    modules.width.validate_union(canonical, width)
    compiler = modules.compiler.validate(root=root)
    modules.policy.inherited_artifacts(canonical, modules.canonical.BASE / 'evidence', True)
    modules.policy.inherited_artifacts(width, modules.width.ir.BASE / 'evidence', False)
    return {'canonical': canonical['summary'], 'width': width['summary'],
            'compiler_campaigns': [{'campaign': row['campaign'], 'builds': row['builds']}
                                   for row in compiler],
            'ordinary_bins': {name: {'defined': values['ordinary']['defined'],
                                     'hit': values['ordinary']['hit']}
                              for name, values in union['profiles'].items()}}


def replace_archives(root, action):
    """Replace only the two fixed evidence trees; retain backups on rollback error."""
    paths = {name: safe_tree(root, relative) for name, relative in DIRECTORIES.items()}
    parent = safe_path(root, 'build')
    parent.mkdir(parents=True, exist_ok=True)
    require(parent.is_dir(), 'publication backup parent is not a directory')
    backup = Path(tempfile.mkdtemp(prefix='cpu14-inherited-publication-', dir=parent))
    touched = []
    try:
        for name, path in paths.items():
            safe_tree(root, DIRECTORIES[name])
            if path.exists():
                path.rename(backup / name)
            touched.append(name)
        result = action()
    except BaseException as failure:
        errors = []
        for name in reversed(touched):
            path = paths[name]
            try:
                safe_tree(root, DIRECTORIES[name])
                if path.exists():
                    shutil.rmtree(path)
                previous = backup / name
                if previous.exists():
                    previous.rename(path)
            except BaseException as rollback:
                errors.append(name + ': ' + str(rollback))
        if errors:
            raise RuntimeError('Publication failed and rollback requires repair; previous archives remain at '
                               + str(backup) + ': ' + '; '.join(errors)) from failure
        shutil.rmtree(backup)
        raise
    else:
        shutil.rmtree(backup)
        return result


def publish(root=ROOT):
    root = Path(root).resolve(strict=True)
    for relative in DIRECTORIES.values():
        safe_tree(root, relative)
    safe_path(root, 'build')
    modules = load(root)
    campaigns = prevalidate(root, modules)
    return replace_archives(root, lambda: publish_current(root, modules, campaigns))


def main():
    if sys.argv[1:]:
        print('Usage: python3 tools/cpu14-inherited-publish.py', file=sys.stderr)
        return 2
    try:
        result = publish()
        print('CPU14_INHERITED_PUBLICATION_PASS ' + json.dumps(result, sort_keys=True))
        return 0
    except (OSError, ValueError, KeyError, RuntimeError) as error:
        print('FAIL CPU14 inherited publication: ' + str(error), file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())

#!/usr/bin/env python3
"""Source-bound host optimization for the unchanged inherited frontend matrix.

Only frontend-matrix gains this additional O1-hot/O0-slow recipe. The frozen
optimized companion continues to handle complete-core/UVM tiers, and every
other isolated/backend tier retains its original options. No program, checker,
seed, acceptance gate, native timeout or coverage format changes.
"""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import shutil
import sys

ROOT = Path(__file__).resolve().parents[1]
GROUP = 'frontend-matrix'
RECIPE = 'frontend-matrix-hot-o1-slow-o0-v1'
ASSET = 'tools/cpu14-inherited-frontend-matrix.py'
DELEGATE = 'tools/cpu14-inherited-optimized.py'


def load(file, name):
    spec = importlib.util.spec_from_file_location(name, ROOT / 'tools' / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def prepare():
    runner = load('cpu14-inherited.py', 'cpu14_frontend_recipe_prepare')
    data = runner.read(runner.MANIFEST)
    config = data['tiers'][GROUP]
    if (config['build_group'] != GROUP or
            config.get('mapped_actual_path') != 'unchanged_isolated_component'):
        raise runner.EvidenceError('frontend optimization requires its unchanged isolated tier')
    config['host_recipe'] = RECIPE
    config['assets'] = list(dict.fromkeys(config.get('assets', []) + [ASSET, DELEGATE]))
    runner.dump(runner.MANIFEST, data)
    print('Prepared the source-bound frontend-matrix O1-hot/O0-slow recipe')


def install(runner):
    original_build = runner.build
    delegate = load('cpu14-inherited-optimized.py', 'cpu14_frontend_recipe_delegate')
    delegate.install(runner)
    delegated_build = runner.build

    def build(config, args):
        if config['build_group'] != GROUP:
            return delegated_build(config, args)
        if (config.get('host_recipe') != RECIPE or
                config.get('mapped_actual_path') != 'unchanged_isolated_component' or
                not {ASSET, DELEGATE} <= set(config.get('assets', []))):
            raise runner.EvidenceError('frontend build requires its exact declared host recipe and assets')
        try:
            previous = runner.check_build(config, args)
            link = previous['link_command']
            if (link.count('OPT_FAST=-O1') != 1 or link.count('OPT_SLOW=-O0') != 1 or
                    'OPT_FAST=-O0' in link):
                raise runner.EvidenceError('frontend build has a mismatched host recipe')
            print('REUSE', GROUP, previous['build_fingerprint'][:12], flush=True)
            return runner.binary_for(config)
        except (OSError, ValueError, KeyError):
            pass

        # A changed make variable alone does not rebuild existing C++ objects.
        # Remove an older recipe's objects; retain interrupted objects only when
        # this exact source/tool/configuration snapshot created them under O1.
        work = runner.BUILD / 'generated' / GROUP
        if work.is_symlink() or not work.resolve().is_relative_to(runner.BUILD.resolve()):
            raise runner.EvidenceError('unsafe frontend generated-work directory')
        stamp = work / 'cpu14-host-recipe.json'
        expected = {'recipe': RECIPE,
                    'inputs': runner.fingerprint(runner.source_snapshot(config, args))}
        try:
            reusable = runner.read(stamp) == expected
        except (OSError, ValueError, KeyError):
            reusable = False
        if work.exists() and not reusable:
            shutil.rmtree(work)
        work.mkdir(parents=True, exist_ok=True)
        runner.dump(stamp, expected)
        Path(str(runner.binary_for(config)) + '.build.json').unlink(missing_ok=True)

        original_link = runner.oracle.staged_link_command

        def hot_link(directory, top, jobs):
            command = original_link(directory, top, jobs)
            if command.count('OPT_FAST=-O0') != 1 or command.count('OPT_SLOW=-O0') != 1:
                raise runner.EvidenceError('original isolated compiler recipe changed')
            command[command.index('OPT_FAST=-O0')] = 'OPT_FAST=-O1'
            return command

        runner.oracle.staged_link_command = hot_link
        try:
            return original_build(config, args)
        finally:
            runner.oracle.staged_link_command = original_link

    runner.build = build
    return runner


def main():
    if sys.argv[1:] == ['prepare']:
        prepare()
        return 0
    runner = load('cpu14-inherited.py', 'cpu14_frontend_recipe_canonical')
    install(runner)
    try:
        runner.main()
        return 0
    except (runner.EvidenceError, OSError, ValueError, KeyError) as error:
        print('CPU14 inherited frontend recipe error:', error, file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())

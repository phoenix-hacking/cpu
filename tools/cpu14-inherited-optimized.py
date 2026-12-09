#!/usr/bin/env python3
"""Source-bound O1-hot/O0-slow UVM build and execution entrypoint.

This companion leaves the inherited executors, SystemVerilog, independent
oracles, seeds, outcome contracts and full native coverage format unchanged.
Only the generated hot C++ compilation option changes. Every affected binary,
run and coverage database must be rebuilt and re-executed under its new source
and recipe identity. An explicit separate recipe can select the same option for
complete-core tiers; unchanged isolated and backend tiers retain their options.
"""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
ASSET = 'tools/cpu14-inherited-optimized.py'
RECIPE = 'uvm-hot-o1-slow-o0-v1'
CORE_RECIPE = 'core-hot-o1-slow-o0-v1'


def load(file, name):
    spec = importlib.util.spec_from_file_location(name, ROOT / 'tools' / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def configured(config):
    result = json.loads(json.dumps(config))
    if result['build_group'] == 'uvm':
        result['host_recipe'] = RECIPE
    elif result.get('mapped_actual_path') == 'qualified_core':
        result['host_recipe'] = CORE_RECIPE
    else:
        raise ValueError('host optimization is limited to explicitly declared complete-core tiers')
    result['assets'] = list(dict.fromkeys(result.get('assets', []) + [ASSET]))
    return result


def prepare(include_core=False):
    runner = load('cpu14-inherited.py', 'cpu14_inherited_recipe_prepare')
    for suffix in ('', '/width'):
        path = ROOT / ('cores/cpu14/verification/inherited' + suffix + '/sources.json')
        data = runner.read(path)
        data['tiers']['uvm'] = configured(data['tiers']['uvm'])
        if include_core:
            for tier, config in data['tiers'].items():
                if config.get('mapped_actual_path') == 'qualified_core':
                    data['tiers'][tier] = configured(config)
        runner.dump(path, data)
    print('Prepared source-bound hot O1 / slow O0 recipe for canonical and width',
          '(all complete-core tiers)' if include_core else '(UVM only)')


def install(runner):
    original_build, original_run = runner.build, runner.run_one

    def build(config, args):
        if config['build_group'] != 'uvm' and 'host_recipe' not in config:
            return original_build(config, args)
        expected = RECIPE if config['build_group'] == 'uvm' else CORE_RECIPE
        if (config.get('host_recipe') != expected or ASSET not in config.get('assets', []) or
                config['build_group'] != 'uvm' and config.get('mapped_actual_path') != 'qualified_core'):
            raise runner.EvidenceError('optimized build requires its declared source-bound complete-core recipe')
        original_link = runner.oracle.staged_link_command

        def hot_link(directory, top, jobs):
            command = original_link(directory, top, jobs)
            if command.count('OPT_FAST=-O0') != 1 or command.count('OPT_SLOW=-O0') != 1:
                raise runner.EvidenceError('original staged C++ compilation recipe changed')
            command[command.index('OPT_FAST=-O0')] = 'OPT_FAST=-O1'
            return command

        runner.oracle.staged_link_command = hot_link
        try:
            return original_build(config, args)
        finally:
            runner.oracle.staged_link_command = original_link

    def run_one(data, original, run, config, build_record, resume=False):
        # Recheck current source and binary bytes at every outcome boundary.
        # The original validator still authorizes every architectural result.
        current = runner.check_build(config)
        if current != build_record:
            raise runner.EvidenceError('native build identity changed before inherited outcome')
        original_run(data, original, run, config, build_record, resume)
        if runner.check_build(config) != build_record:
            side = runner.BUILD / 'results' / (run['name'] + '.log.run.json')
            side.unlink(missing_ok=True)
            raise runner.EvidenceError('native build identity changed during inherited outcome')

    runner.build, runner.run_one = build, run_one
    return runner


def main():
    if sys.argv[1:] in (['prepare'], ['prepare-all-core']):
        prepare(include_core=sys.argv[1] == 'prepare-all-core')
        return 0
    width = len(sys.argv) > 1 and sys.argv[1] == '--width'
    if width:
        del sys.argv[1]
        module = load('cpu14-inherited-width.py', 'cpu14_inherited_optimized_width')
        runner = module.ir
    else:
        module = runner = load('cpu14-inherited.py', 'cpu14_inherited_optimized_canonical')
    install(runner)
    try:
        module.main()
        return 0
    except (runner.EvidenceError, OSError, ValueError, KeyError) as error:
        print('CPU14 inherited optimized evidence error:', error, file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())

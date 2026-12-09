#!/usr/bin/env python3
"""Declare exact SMP/SoC passive durability-checker controls.

These controls mutate copied observations only. The original 751 programs and
contracts remain intact, and every control has one exact standalone fatal ID.
"""
from __future__ import annotations

from copy import deepcopy
import importlib.util
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
ASSET = 'tools/cpu14-inherited-smp-controls.py'
PROFILES = ('centralized', 'banked', 'clustered', 'steered')
MUTATIONS = (
    ('durable-value', '+CPU14_SMP_DURABLE_VALUE_NEGATIVE', 'CPU14_INHERITED_SMP_DURABLE_VALUE'),
    ('durable-owner', '+CPU14_SMP_DURABLE_OWNER_NEGATIVE', 'CPU14_INHERITED_SMP_DURABLE_OWNER'),
    ('early-retire', '+CPU14_SMP_EARLY_RETIRE_NEGATIVE', 'CPU14_INHERITED_SMP_EARLY_RETIRE'),
)


def controls(original):
    rows = []
    for tier in ('smp', 'soc'):
        name = tier + '-p0-seed-1-delay-0-f0c0'
        candidates = [row for row in original['runs'] if row['name'] == name]
        if len(candidates) != 1:
            raise ValueError('missing unique original SMP/SoC control program: ' + name)
        base = candidates[0]
        if (base['tier'] != tier or base['feature_mode'] != {'fusion': 0, 'opcache': 0}
                or base['args'] != ['+SEED=1', '+MAX_DELAY=0', '+POLICY=0', '+FUSION_OFF', '+OPCACHE_OFF']):
            raise ValueError('original SMP/SoC control program changed')
        for profile, profile_name in enumerate(PROFILES):
            for mutation, argument, fatal in MUTATIONS:
                origin = deepcopy(base)
                origin['name'] = 'adapter-' + tier + '-' + mutation + '-negative'
                origin['args'] = origin['args'] + [argument]
                origin['standalone_fatal'] = fatal
                row = deepcopy(origin)
                row.update(name=origin['name'] + '--' + profile_name,
                           campaign='smp-adapter-negative', profile=profile,
                           origin_name=None, origin_contract=origin)
                rows.append(row)
    return rows


def prepare():
    spec = importlib.util.spec_from_file_location('cpu14_smp_control_runner',
                                                 ROOT / 'tools/cpu14-inherited.py')
    runner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runner)
    data, original = runner.manifest()
    retained = [row for row in data['adapter_controls']
                if row.get('campaign') != 'smp-adapter-negative']
    if len(retained) != 8 or any(row['tier'] != 'uvm' for row in retained):
        raise ValueError('original eight operand adapter controls changed')
    data['adapter_controls'] = retained + controls(original)
    for tier in ('smp', 'soc'):
        config = data['tiers'][tier]
        config['assets'] = list(dict.fromkeys(config.get('assets', []) + [ASSET]))
    runner.dump(runner.MANIFEST, data)
    print('Prepared 24 exact SMP/SoC durability controls; all 751 original contracts retained')


if __name__ == '__main__':
    if sys.argv[1:] != ['prepare']:
        raise SystemExit('Usage: python3 tools/cpu14-inherited-smp-controls.py prepare')
    prepare()

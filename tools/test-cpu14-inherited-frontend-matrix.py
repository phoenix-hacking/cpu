#!/usr/bin/env python3
"""Check isolated host-recipe ownership and stale-object handling, not RTL."""
from copy import deepcopy
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location(
    'cpu14_frontend_recipe_tested', ROOT / 'tools/cpu14-inherited-frontend-matrix.py')
recipe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recipe)


class RunnerFixture:
    EvidenceError = ValueError

    def __init__(self, root):
        self.BUILD = root / 'build'
        self.receipt = None
        self.version = 'source-a'
        self.commands = []
        self.oracle = SimpleNamespace(staged_link_command=lambda directory, top, jobs:
            ['make', '-C', str(directory), '-j', str(jobs), 'OPT_FAST=-O0', 'OPT_SLOW=-O0'])

    def binary_for(self, config):
        return self.BUILD / 'bin' / config['build_group'] / ('V' + config['top'])

    def source_snapshot(self, config, args):
        return {'configuration': config, 'source_version': self.version}

    @staticmethod
    def fingerprint(value):
        return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()

    @staticmethod
    def read(path):
        return json.loads(path.read_text())

    @staticmethod
    def dump(path, value):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(value))

    def check_build(self, config, args=None):
        if self.receipt is None:
            raise ValueError('no accepted build')
        return self.receipt

    def build(self, config, args):
        self.commands.append(self.oracle.staged_link_command(
            self.BUILD / 'generated' / config['build_group'], config['top'], args.jobs))
        return self.binary_for(config)

    def run_one(self, *args, **kwargs):
        raise AssertionError('host-recipe tests cannot execute a native outcome')


class HostRecipe(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='cpu14-frontend-recipe-')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.runner = RunnerFixture(self.root)
        self.original_link = self.runner.oracle.staged_link_command
        recipe.install(self.runner)
        self.args = SimpleNamespace(jobs=1)
        self.config = {'build_group': recipe.GROUP, 'top': 'fixture',
                       'host_recipe': recipe.RECIPE,
                       'mapped_actual_path': 'unchanged_isolated_component',
                       'assets': [recipe.ASSET, recipe.DELEGATE]}
        self.work = self.runner.BUILD / 'generated' / recipe.GROUP

    def execute(self):
        self.runner.build(self.config, self.args)

    def test_old_recipe_objects_are_removed_before_o1_link(self):
        self.work.mkdir(parents=True)
        stale = self.work / 'compiled-at-o0.o'
        stale.write_bytes(b'stale')
        self.execute()
        self.assertFalse(stale.exists())
        self.assertIn('OPT_FAST=-O1', self.runner.commands[-1])
        self.assertIn('OPT_SLOW=-O0', self.runner.commands[-1])
        self.assertIs(self.runner.oracle.staged_link_command, self.original_link)

    def test_only_identical_interrupted_objects_are_reusable(self):
        self.execute()
        current = self.work / 'partial-o1.o'
        current.write_bytes(b'current')
        self.execute()
        self.assertTrue(current.exists())
        self.runner.version = 'different-source'
        self.execute()
        self.assertFalse(current.exists())

    def test_self_consistent_config_does_not_authorize_cached_o0(self):
        self.runner.receipt = {'link_command': ['OPT_FAST=-O0', 'OPT_SLOW=-O0'],
                               'build_fingerprint': '0' * 64}
        self.execute()
        self.assertEqual(len(self.runner.commands), 1)
        self.assertIn('OPT_FAST=-O1', self.runner.commands[0])

    def test_current_o1_binary_is_reused_without_rebuild(self):
        self.runner.receipt = {'link_command': ['OPT_FAST=-O1', 'OPT_SLOW=-O0'],
                               'build_fingerprint': '1' * 64}
        self.execute()
        self.assertEqual(self.runner.commands, [])

    def test_wrong_recipe_or_missing_source_asset_is_rejected(self):
        for field, value in [('host_recipe', 'unreviewed'),
                             ('mapped_actual_path', 'qualified_core'),
                             ('assets', [recipe.ASSET])]:
            with self.subTest(field=field):
                config = deepcopy(self.config)
                config[field] = value
                with self.assertRaises(ValueError):
                    self.runner.build(config, self.args)

    def test_other_isolated_tier_retains_original_options(self):
        config = {'build_group': 'cache', 'top': 'fixture',
                  'mapped_actual_path': 'unchanged_isolated_component'}
        self.runner.build(config, self.args)
        self.assertIn('OPT_FAST=-O0', self.runner.commands[-1])
        self.assertIn('OPT_SLOW=-O0', self.runner.commands[-1])
        self.assertFalse(self.work.exists())

    def test_prepare_preserves_all_other_tiers_and_original_runs(self):
        self.runner.MANIFEST = self.root / 'sources.json'
        original = json.loads((ROOT / 'cores/cpu14/verification/inherited/sources.json').read_text())
        self.runner.dump(self.runner.MANIFEST, original)
        with patch.object(recipe, 'load', return_value=self.runner):
            recipe.prepare()
        updated = self.runner.read(self.runner.MANIFEST)
        self.assertEqual(updated['runs'], original['runs'])
        self.assertEqual(updated['adapter_controls'], original['adapter_controls'])
        for name in original['tiers']:
            if name != recipe.GROUP:
                self.assertEqual(updated['tiers'][name], original['tiers'][name])
        config = updated['tiers'][recipe.GROUP]
        self.assertEqual(config['host_recipe'], recipe.RECIPE)
        self.assertTrue({recipe.ASSET, recipe.DELEGATE} <= set(config['assets']))


if __name__ == '__main__':
    unittest.main()

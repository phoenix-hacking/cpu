#!/usr/bin/env python3
"""Host recipe and per-outcome identity sensitivity tests."""
from copy import deepcopy
import importlib.util
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('inherited_optimized', ROOT / 'tools/cpu14-inherited-optimized.py')
optimized = importlib.util.module_from_spec(spec)
spec.loader.exec_module(optimized)


class OptimizedRecipeTests(unittest.TestCase):
    def test_configuration_preserves_every_existing_field(self):
        original = {'build_group': 'uvm', 'top': 'native_top', 'sources': ['oracle.sv', 'dut.sv'],
                    'parameters': {'WIDTH': 6}, 'assets': ['golden.bin']}
        snapshot = deepcopy(original)
        result = optimized.configured(original)
        self.assertEqual(original, snapshot)
        self.assertEqual({k: v for k, v in result.items() if k not in ('host_recipe', 'assets')},
                         {k: v for k, v in original.items() if k != 'assets'})
        self.assertEqual(result['assets'], ['golden.bin', optimized.ASSET])
        self.assertEqual(optimized.configured(result), result)

    def fake(self):
        oracle = SimpleNamespace(staged_link_command=lambda directory, top, jobs:
                                 ['make', '-j', str(jobs), 'OPT_FAST=-O0', 'OPT_SLOW=-O0'])
        calls = []
        runner = SimpleNamespace(oracle=oracle, EvidenceError=ValueError,
                                 build=lambda config, args: oracle.staged_link_command('dir', 'top', 1),
                                 check_build=lambda config: {'binary': 'checked'},
                                 run_one=lambda *args: calls.append(args), BUILD=ROOT)
        optimized.install(runner)
        return runner, calls

    def test_only_declared_uvm_hot_option_changes(self):
        runner, _ = self.fake()
        config = optimized.configured({'build_group': 'uvm'})
        self.assertEqual(runner.build(config, None), ['make', '-j', '1', 'OPT_FAST=-O1', 'OPT_SLOW=-O0'])
        self.assertEqual(runner.build({'build_group': 'unit'}, None),
                         ['make', '-j', '1', 'OPT_FAST=-O0', 'OPT_SLOW=-O0'])
        with self.assertRaises(ValueError):
            runner.build({'build_group': 'uvm'}, None)

    def test_changed_binary_blocks_execution(self):
        runner, calls = self.fake()
        with self.assertRaises(ValueError):
            runner.run_one({}, {}, {'name': 'case'}, {}, {'binary': 'different'})
        self.assertEqual(calls, [])
        runner.run_one({}, {}, {'name': 'case'}, {}, {'binary': 'checked'})
        self.assertEqual(len(calls), 1)

    def test_complete_core_option_does_not_admit_isolated_tiers(self):
        runner, _ = self.fake()
        config = optimized.configured({'build_group': 'fast', 'mapped_actual_path': 'qualified_core'})
        self.assertEqual(config['host_recipe'], optimized.CORE_RECIPE)
        self.assertIn('OPT_FAST=-O1', runner.build(config, None))
        with self.assertRaises(ValueError):
            optimized.configured({'build_group': 'unit', 'mapped_actual_path': 'qualified_backend'})
        config['mapped_actual_path'] = 'unchanged_isolated_component'
        with self.assertRaises(ValueError):
            runner.build(config, None)

    def test_midrun_identity_change_discards_receipt(self):
        runner, calls = self.fake()
        values = iter([{'binary': 'checked'}, {'binary': 'changed'}])
        runner.check_build = lambda config: next(values)
        with TemporaryDirectory() as temporary:
            runner.BUILD = Path(temporary)
            receipt = runner.BUILD / 'results/case.log.run.json'
            receipt.parent.mkdir()
            receipt.write_text('stale')
            with self.assertRaises(ValueError):
                runner.run_one({}, {}, {'name': 'case'}, {}, {'binary': 'checked'})
            self.assertFalse(receipt.exists())
            self.assertEqual(len(calls), 1)


if __name__ == '__main__':
    unittest.main()

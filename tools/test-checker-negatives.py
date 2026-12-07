#!/usr/bin/env python3
"""Adversarial log checks for the checker-negative graduation extractor."""
import importlib.util
import json
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    'checker_negatives', Path(__file__).with_name('report-checker-negatives.py'))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

UVM = '''UVM_FATAL checker.sv(17) @ 20: scoreboard [CPU01_DIFF] corrupted load
UVM_ERROR : 0
UVM_FATAL : 1
- uvm_runner.svh:322: Verilog $finish
'''
STANDALONE = '''[15625000] %Fatal: cpu08_backend_tb.sv:128: Assertion failed in tb.check: CPU08_UNIT_ORDERED_VALUE
%Error: cores/cpu08/tb/cpu08_backend_tb.sv:128: Verilog $stop
Aborting...
'''


class ExactCheckerFailures(unittest.TestCase):
    def uvm(self, text):
        module.check_negative_log(text, 1, 'CPU01_DIFF', True)

    def standalone(self, text):
        module.check_negative_log(text, 8, 'CPU08_UNIT_ORDERED_VALUE', False)

    def test_expected_failures_are_accepted(self):
        self.uvm(UVM)
        self.standalone(STANDALONE)

    def test_wrong_checker_is_rejected(self):
        with self.assertRaises(module.EvidenceError):
            self.uvm(UVM.replace('[CPU01_DIFF]', '[WATCHDOG]'))

    def test_deferred_fatal_continuation_is_rejected(self):
        # A single summary count cannot hide extra callbacks after $finish.
        with self.assertRaises(module.EvidenceError):
            self.uvm(UVM + UVM.splitlines()[0] + '\n')

    def test_unrelated_error_is_rejected(self):
        with self.assertRaises(module.EvidenceError):
            self.uvm(UVM + 'UVM_ERROR checker.sv(18) @ 20: scoreboard [OTHER] failure\n')

    def test_positive_marker_is_rejected(self):
        with self.assertRaises(module.EvidenceError):
            self.uvm(UVM + 'UVM_INFO checker.sv(18) @ 20: scoreboard [CPU01_CHECKED] completed_cases=1\n')
        with self.assertRaises(module.EvidenceError):
            self.standalone(STANDALONE + 'CPU08_UNIT_PASS checks=100\n')
        # CPU12 executes inherited CPU11 units; their positive marker retains
        # the unit's CPU11 name and must still disqualify a negative campaign.
        with self.assertRaises(module.EvidenceError):
            module.check_negative_log(STANDALONE.replace('CPU08_UNIT_ORDERED_VALUE', 'CPU11_BACKEND_LIFETIME') +
                                      'CPU11_BACKEND_PASS checks=100\n', 12, 'CPU11_BACKEND_LIFETIME', False)

    def test_inconsistent_summary_is_rejected(self):
        with self.assertRaises(module.EvidenceError):
            self.uvm(UVM.replace('UVM_FATAL : 1', 'UVM_FATAL : 0'))

    def test_additional_simulator_failure_is_rejected(self):
        with self.assertRaises(module.EvidenceError):
            self.uvm(UVM + '%Error: unrelated simulator failure\n')

    def test_mismatched_stop_location_is_rejected(self):
        with self.assertRaises(module.EvidenceError):
            self.standalone(STANDALONE.replace('tb.sv:128: Verilog $stop', 'tb.sv:129: Verilog $stop'))

    def test_multiple_standalone_failures_are_rejected(self):
        with self.assertRaises(module.EvidenceError):
            self.standalone(STANDALONE + STANDALONE.splitlines()[0] + '\n')


class DeclaredCheckerControls(unittest.TestCase):
    def manifest(self, cpu):
        return json.loads((module.ROOT / f'cores/cpu{cpu:02d}/verification/sources.json').read_text())

    def test_all_cpu11_and_cpu12_controls_exist_and_match(self):
        for cpu in (11, 12):
            with self.subTest(cpu=cpu):
                module.validate_declared_experiments(cpu, self.manifest(cpu))

    def test_missing_ftq_positive_control_is_rejected(self):
        manifest = self.manifest(12)
        # Reproduce the reporting failure without running a simulator: a control
        # name that differs from the declared manifest must never be adopted.
        row = next(row for row in manifest['runs'] if row['name'] == 'wide_versions-seed-1')
        row['name'] = 'wide_versions-p2-seed-1'
        with self.assertRaisesRegex(module.EvidenceError, 'missing declared positive control'):
            module.validate_declared_experiments(12, manifest)

    def test_wrong_ftq_fatal_is_rejected(self):
        manifest = self.manifest(12)
        row = next(row for row in manifest['runs'] if row['name'] == 'ftq-checker-negative')
        row['fatal_id'] = 'WATCHDOG'
        with self.assertRaises(module.EvidenceError):
            module.validate_declared_experiments(12, manifest)

    def test_different_binary_tier_is_rejected(self):
        manifest = self.manifest(12)
        row = next(row for row in manifest['runs'] if row['name'] == 'wide_versions-seed-1')
        row['tier'] = 'frontend'
        with self.assertRaises(module.EvidenceError):
            module.validate_declared_experiments(12, manifest)

    def test_unmapped_negative_is_rejected(self):
        manifest = self.manifest(12)
        manifest['runs'].append({'name': 'unmapped-negative', 'tier': 'uvm', 'fatal_id': 'CPU12_OTHER'})
        with self.assertRaises(module.EvidenceError):
            module.validate_declared_experiments(12, manifest)

    def test_negative_positive_control_is_rejected(self):
        manifest = self.manifest(12)
        row = next(row for row in manifest['runs'] if row['name'] == 'wide_versions-seed-1')
        row['fatal_id'] = 'CPU12_FTQ_REUSE'
        with self.assertRaises(module.EvidenceError):
            module.validate_declared_experiments(12, manifest)

    def test_duplicate_manifest_names_are_rejected(self):
        manifest = self.manifest(11)
        manifest['runs'].append(dict(manifest['runs'][0]))
        with self.assertRaisesRegex(module.EvidenceError, 'duplicate declared run names'):
            module.validate_declared_experiments(11, manifest)


if __name__ == '__main__':
    unittest.main()

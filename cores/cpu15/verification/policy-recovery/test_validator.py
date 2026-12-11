#!/usr/bin/env python3
"""Adversarial checks for the source-bound policy recovery result validator."""
import copy
import gzip
import importlib.util
from pathlib import Path
import unittest
import zipfile

BASE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('policy_recovery_runner', BASE / 'run.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)

class EvidenceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.manifest = runner.read(runner.MANIFEST)
        cls.record = runner.read(runner.CERTIFICATE)
        cls.execution_case = next(row for row in cls.manifest['runs'] if row['name'] == 'active-reset-seed-1')
        cls.config = runner.config(cls.manifest, cls.execution_case['build'])
        with zipfile.ZipFile(runner.ARCHIVE) as archive:
            cls.log = archive.read('build/cpu15-policy-recovery/logs/active-reset-seed-1.log').decode()
            cls.coverage = gzip.decompress(archive.read('build/cpu15-policy-recovery/coverage/active-reset-seed-1.dat.gz'))
            cls.negative = archive.read('build/cpu15-policy-recovery/logs/policy-reset-mutation-seed-1.log').decode()

    def test_current_archive(self):
        runner.validate(self.manifest)

    def test_native_positive(self):
        runner.outcome(self.log, self.execution_case, self.config)
        runner.check_cases(self.log, self.execution_case, self.manifest)
        runner.native_coverage(self.coverage, self.manifest, self.execution_case['build'])

    def test_observed_local_owner_reuse(self):
        runner.aggregate_observations(self.manifest, self.record['observations'])

    def test_missing_local_owner_reuse(self):
        changed = copy.deepcopy(self.record['observations'])
        for row in self.manifest['runs']:
            if row['build'] == 'active-reset':
                changed[row['name']]['reused_owners'] = 0
        with self.assertRaises(ValueError):
            runner.aggregate_observations(self.manifest, changed)

    def test_wrong_seed(self):
        changed = dict(self.execution_case, seed=41)
        with self.assertRaises(ValueError):
            runner.outcome(self.log, changed, self.config)

    def test_missing_profile(self):
        changed = '\n'.join(line for line in self.log.splitlines() if not line.startswith('CPU15_ACTIVE_CASE profile=1 '))
        with self.assertRaises(ValueError):
            runner.check_cases(changed, self.execution_case, self.manifest)

    def test_altered_profile_identity(self):
        changed = self.log.replace('CPU15_ACTIVE_CASE profile=1 ', 'CPU15_ACTIVE_CASE profile=0 ')
        with self.assertRaises(ValueError):
            runner.check_cases(changed, self.execution_case, self.manifest)

    def test_forged_total(self):
        changed = self.log.replace('warm_resets=4 ', 'warm_resets=0 ')
        with self.assertRaises(ValueError):
            runner.outcome(changed, self.execution_case, self.config)

    def test_duplicate_positive(self):
        line = next(line for line in self.log.splitlines() if line.startswith('CPU15_ACTIVE_PASS '))
        with self.assertRaises(ValueError):
            runner.outcome(self.log + '\n' + line, self.execution_case, self.config)

    def test_runtime_error_after_pass(self):
        with self.assertRaises(ValueError):
            runner.outcome(self.log + '\n%Error: unexplained failure\n', self.execution_case, self.config)

    def test_missing_native_bin(self):
        lines = self.coverage.decode().splitlines()
        with self.assertRaises(ValueError):
            runner.native_coverage(('\n'.join(lines[:-1]) + '\n').encode(), self.manifest, self.execution_case['build'])

    def test_zero_native_bin(self):
        lines = self.coverage.decode().splitlines()
        for index, line in enumerate(lines):
            if line.startswith("C '") and '\x02illegal' not in line:
                lines[index] = line.rsplit(' ', 1)[0] + ' 0'
                break
        with self.assertRaises(ValueError):
            runner.native_coverage(('\n'.join(lines) + '\n').encode(), self.manifest, self.execution_case['build'])

    def test_nonzero_illegal_bin(self):
        lines = self.coverage.decode().splitlines()
        for index, line in enumerate(lines):
            if '\x02illegal' in line:
                lines[index] = line.rsplit(' ', 1)[0] + ' 1'
                break
        with self.assertRaises(ValueError):
            runner.native_coverage(('\n'.join(lines) + '\n').encode(), self.manifest, self.execution_case['build'])

    def test_wrong_native_source(self):
        changed = self.coverage.replace(b'cpu15_policy_active_cov_pkg.sv', b'unrelated_cov_pkg.sv')
        with self.assertRaises(ValueError):
            runner.native_coverage(changed, self.manifest, self.execution_case['build'])

    def test_exact_production_negative(self):
        row = next(row for row in self.manifest['runs'] if 'fatal_id' in row)
        runner.outcome(self.negative, row, runner.config(self.manifest, row['build']))

    def test_unrelated_negative(self):
        row = next(row for row in self.manifest['runs'] if 'fatal_id' in row)
        changed = self.negative.replace('CPU15_ACTIVE_POLICY_RESET', 'UNRELATED_CHECKER')
        with self.assertRaises(ValueError):
            runner.outcome(changed, row, runner.config(self.manifest, row['build']))

    def test_wrong_checker_source(self):
        row = next(row for row in self.manifest['runs'] if 'fatal_id' in row)
        changed = self.negative.replace('cpu15_policy_active_reset_tb.sv', 'production_module.sv')
        with self.assertRaises(ValueError):
            runner.outcome(changed, row, runner.config(self.manifest, row['build']))

if __name__ == '__main__':
    unittest.main()

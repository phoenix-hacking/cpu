#!/usr/bin/env python3
"""Test exact-command resumption and failure cleanup without running a CPU.

Only the subprocess and prior compilation/manifest boundaries are replaced in
the lifecycle fixture. Original command generation, positive/negative log
acceptance, coverage transport, source hashing, run-stamp creation, supervision
validation and stamp revalidation execute for real against temporary files.
These fixture stamps are never repository qualification evidence.
"""
from __future__ import annotations

from contextlib import ExitStack, redirect_stdout
import copy
import gzip
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import cpu13_evidence as evidence


spec = importlib.util.spec_from_file_location('cpu13_resume_under_test',
                                            Path(__file__).with_name('cpu13-resume.py'))
resume = importlib.util.module_from_spec(spec)
spec.loader.exec_module(resume)
original = resume.original
ROOT = resume.ROOT
MANIFEST = original.read_manifest(13)


class DeadlinePolicy(unittest.TestCase):
    def test_larger_host_budget_does_not_change_canonical_configuration(self):
        configured = {'name': 'example', 'timeout_seconds': 600}
        saved = dict(configured)
        self.assertEqual(resume.host_timeout(configured, 7200), 7200)
        self.assertEqual(configured, saved)

    def test_original_longer_budget_is_preserved(self):
        self.assertEqual(resume.host_timeout({'timeout_seconds': 9000}, 7200), 9000)

    def test_invalid_requested_deadlines_are_rejected(self):
        for value in (0, -1, 599, True, 7200.0, '7200', None):
            with self.subTest(value=value), self.assertRaises(evidence.EvidenceError):
                resume.host_timeout({}, value)

    def test_invalid_original_deadline_is_rejected(self):
        for value in (0, -1, True, 600.0, '600'):
            with self.subTest(value=value), self.assertRaises(evidence.EvidenceError):
                resume.host_timeout({'timeout_seconds': value}, 7200)


class CanonicalSelection(unittest.TestCase):
    def test_all_canonical_commands_preserve_order_and_identity(self):
        selected = resume.select_runs(MANIFEST, None, None)
        self.assertEqual(selected, MANIFEST['runs'])
        self.assertTrue(all(a is b for a,b in zip(selected, MANIFEST['runs'])))

    def test_named_selection_preserves_manifest_order_and_arguments(self):
        a, b = MANIFEST['runs'][0], MANIFEST['runs'][-1]
        self.assertEqual(resume.select_runs(MANIFEST, None, [b['name'], a['name']]), [a,b])

    def test_groups_are_an_exact_disjoint_partition(self):
        selected = [r['name'] for group in resume.groups()
                    for r in resume.select_runs(MANIFEST, group, None)]
        self.assertEqual(len(selected), len(set(selected)))
        self.assertEqual(set(selected), {r['name'] for r in MANIFEST['runs']})

    def test_unknown_or_duplicate_requested_runs_are_rejected(self):
        first = MANIFEST['runs'][0]['name']
        for requested in ([], ['invented'], [first, first]):
            with self.subTest(requested=requested), self.assertRaises(evidence.EvidenceError):
                resume.select_runs(MANIFEST, None, requested)

    def test_wrong_group_is_rejected(self):
        with self.assertRaises(evidence.EvidenceError):
            resume.select_runs(MANIFEST, 'invented', None)
        groups = resume.groups()
        group = next(iter(groups))
        outside = next(r['name'] for r in MANIFEST['runs'] if r['tier'] not in groups[group])
        with self.assertRaises(evidence.EvidenceError):
            resume.select_runs(MANIFEST, group, [outside])

    def test_omitted_or_duplicate_partition_tier_is_rejected(self):
        for duplicate in (False, True):
            groups = copy.deepcopy(resume.groups())
            group = next(iter(groups))
            tier = next(iter(groups[group]))
            if duplicate:
                other = next(g for g in groups if g != group)
                groups[other].add(tier)
            else:
                groups[group].remove(tier)
            with self.subTest(duplicate=duplicate), patch.object(resume, 'groups', return_value=groups), \
                    self.assertRaisesRegex(evidence.EvidenceError, 'partition omits, duplicates or adds'):
                resume.select_runs(MANIFEST, None, None)


class RunLifecycle(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='cpu13-resume-gate-')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        for module in (resume, original, evidence):
            self.stack.enter_context(patch.object(module, 'ROOT', self.root))
        self.check_manifest = self.stack.enter_context(patch.object(original, 'check_manifest'))
        self.stack.enter_context(patch.object(resume, 'check_build', side_effect=lambda p: self.build))
        self.stack.enter_context(patch.object(evidence, 'check_build', side_effect=lambda p: self.build))
        self.stack.enter_context(patch.object(resume.subprocess, 'run', side_effect=self.process))
        self.emit_coverage = True
        self.process_status = None
        self.timeout = False
        self.interrupt = False
        self.text = None
        self.payload = b"complete coverage fixture\x00with every byte\n"
        self.deadline = 7200
        self.commands = []

    def process(self, command, **kwargs):
        self.commands.append(list(command))
        self.assertEqual(command, self.expected_command)
        self.assertEqual(kwargs['cwd'], self.root)
        self.assertEqual(kwargs['timeout'], self.deadline)
        self.assertNotIn('preexec_fn', kwargs)
        self.assertFalse(self.stamp.exists(), 'old provenance must be gone before execution')
        if self.coverage is not None:
            self.assertFalse(self.coverage.exists(), 'old compressed positive coverage must be gone')
            self.assertFalse(self.raw.exists(), 'old raw positive coverage must be gone')
            if self.emit_coverage:
                self.raw.write_bytes(self.payload)
        kwargs['stdout'].write(self.text if self.text is not None else self.accepted_text())
        if self.timeout:
            raise subprocess.TimeoutExpired(command, kwargs['timeout'])
        if self.interrupt:
            raise KeyboardInterrupt()
        status = self.process_status
        if status is None:
            status = 1 if self.configured.get('standalone_fatal') else 0
        return subprocess.CompletedProcess(command, status)

    def accepted_text(self):
        negative = self.configured.get('fatal_id') or self.configured.get('standalone_fatal')
        if self.configured.get('standalone_fatal'):
            return (f'[1] %Fatal: fixture.sv:2: Assertion failed in TOP: {negative}\n'
                    '%Error: fixture.sv:2: Verilog $stop\n')
        if self.configured['tier'] == 'uvm':
            observation = (f'UVM_FATAL fixture.sv(2) @ 1: reporter [{negative}] deliberate observation\n'
                           if negative else 'UVM_INFO fixture.sv(2) @ 1: reporter [CPU13_CHECKED] checks=1\n')
            return observation+f'UVM_WARNING : 0\nUVM_ERROR : 0\nUVM_FATAL : {int(bool(negative))}\n'
        return 'CPU13_FIXTURE_PASS checks=1\n'

    def execute(self, tier='fast', negative=None):
        self.data = {'cpu': 13, 'tiers': {
            'fast': {'marker': 'CPU13_FIXTURE_PASS', 'minimum': {'checks': 1}},
            'uvm': {'marker': 'CPU13_CHECKED', 'minimum': {'checks': 1}}}}
        self.configured = {'name': 'acceptance-fixture', 'tier': tier, 'args': ['+SEED=7']}
        if tier == 'uvm':
            self.configured.update(test='acceptance_fixture', seed=7)
        if negative:
            self.configured['fatal_id' if tier == 'uvm' else 'standalone_fatal'] = negative
        self.binary = self.root/f'build/cpu13/{tier}/fixture-binary'
        self.binary.parent.mkdir(parents=True, exist_ok=True)
        self.binary.write_bytes(b'compiled boundary is replaced in this lifecycle test\n')
        self.build = {'inputs': {'cpu': 13, 'tier': tier},
                      'binary_sha256': original.digest(self.binary),
                      'input_fingerprint': 'a'*64, 'build_fingerprint': 'b'*64}
        self.expected_command, self.coverage = original.run_command(self.data, self.configured, self.binary)
        self.raw = self.coverage.with_suffix('') if self.coverage else None
        self.log = self.root/'build/cpu13/results/acceptance-fixture.log'
        self.log.parent.mkdir(parents=True, exist_ok=True)
        self.stamp = Path(str(self.log)+'.run.json')
        self.stamp.write_text('stale provenance must be removed')
        if self.coverage:
            self.coverage.parent.mkdir(parents=True, exist_ok=True)
            self.coverage.write_bytes(b'stale coverage')
            self.raw.write_bytes(b'stale raw coverage')
        with redirect_stdout(io.StringIO()):
            resume.run_one(self.data, self.configured, self.binary, self.deadline)
        return evidence.validate_run(self.log, coverage=self.coverage, binary=self.binary)

    def assert_rejected_artifacts_removed(self):
        self.assertTrue(self.log.is_file(), 'retain diagnostic output')
        self.assertFalse(self.stamp.exists(), 'failed execution must have no accepted stamp')
        if self.coverage:
            self.assertFalse(self.coverage.exists())
            self.assertFalse(self.raw.exists())

    def test_exact_original_command_and_all_runner_identities_are_recorded(self):
        record = self.execute()
        self.assertEqual(self.commands, [self.expected_command])
        self.assertEqual(record['command'], self.expected_command)
        for path in resume.RUNNERS:
            self.assertEqual(record['runner_hashes'][original.relative(path)], original.digest(path))
        self.assertEqual(record['host_supervision']['timeout_seconds'], self.deadline)
        self.assertEqual(record['result'], 'pass')
        self.assertIsNone(record['coverage'])
        resume.validate_supervision(record, self.configured)

    def test_positive_uvm_preserves_the_complete_coverage_database(self):
        record = self.execute('uvm')
        self.assertEqual(gzip.decompress(self.coverage.read_bytes()), self.payload)
        self.assertFalse(self.raw.exists())
        self.assertIsNotNone(record['coverage_sha256'])

    def test_missing_positive_uvm_coverage_is_not_a_pass(self):
        self.emit_coverage = False
        with self.assertRaisesRegex(evidence.EvidenceError, 'did not write positive coverage'):
            self.execute('uvm')
        self.assert_rejected_artifacts_removed()

    def test_intended_uvm_negative_has_no_positive_coverage(self):
        record = self.execute('uvm', 'CPU13_GATE_NEGATIVE')
        self.assertEqual(record['result'], 'expected_failure')
        self.assertIsNone(record['coverage'])
        self.assertEqual(record['host_supervision']['exit_code'], 0)

    def test_intended_standalone_negative_requires_its_actual_exit(self):
        record = self.execute('fast', 'CPU13_GATE_NEGATIVE')
        self.assertEqual(record['result'], 'expected_failure')
        self.assertEqual(record['host_supervision']['exit_code'], 1)
        self.assertIsNone(record['coverage'])

    def test_unexpected_failed_process_cannot_reuse_positive_text(self):
        self.process_status = 1
        with self.assertRaisesRegex(evidence.EvidenceError, 'positive run contains'):
            self.execute('uvm')
        self.assert_rejected_artifacts_removed()

    def test_standalone_negative_with_wrong_exit_is_not_accepted(self):
        self.process_status = 0
        with self.assertRaisesRegex(evidence.EvidenceError, 'normal simulator exit 1'):
            self.execute('fast', 'CPU13_GATE_NEGATIVE')
        self.assert_rejected_artifacts_removed()

    def test_unrelated_crash_is_not_an_expected_checker_failure(self):
        self.text = '[1] %Fatal: fixture.sv:2: Assertion failed in TOP: WATCHDOG\n%Error: fixture.sv:2: Verilog $stop\n'
        with self.assertRaisesRegex(evidence.EvidenceError, 'intended checker'):
            self.execute('fast', 'CPU13_GATE_NEGATIVE')
        self.assert_rejected_artifacts_removed()

    def test_timeout_cannot_leave_a_stamp_or_positive_coverage(self):
        self.timeout = True
        with self.assertRaises(subprocess.TimeoutExpired):
            self.execute('uvm')
        self.assert_rejected_artifacts_removed()

    def test_interruption_cannot_leave_a_stamp_or_positive_coverage(self):
        self.interrupt = True
        with self.assertRaises(KeyboardInterrupt):
            self.execute('uvm')
        self.assert_rejected_artifacts_removed()

    def test_manifest_change_after_execution_cannot_be_stamped(self):
        self.check_manifest.side_effect = [None, evidence.EvidenceError('manifest changed')]
        with self.assertRaisesRegex(evidence.EvidenceError, 'manifest changed'):
            self.execute('uvm')
        self.assert_rejected_artifacts_removed()

    def test_missing_or_stale_evidence_cannot_be_skipped_on_resume(self):
        self.execute('uvm')
        with patch.object(resume.qualification, 'validate_canonical') as canonical:
            self.assertTrue(resume.is_current(self.data, self.configured))
            canonical.assert_called_once_with(13, self.data, self.configured['name'])
            self.coverage.unlink()
            self.assertFalse(resume.is_current(self.data, self.configured))
        self.stamp.unlink()
        with patch.object(resume.qualification, 'validate_canonical') as canonical:
            self.assertFalse(resume.is_current(self.data, self.configured))
            canonical.assert_not_called()

    def test_canonical_source_rejection_prevents_skipping(self):
        self.execute()
        with patch.object(resume.qualification, 'validate_canonical',
                          side_effect=evidence.EvidenceError('source snapshot changed')):
            self.assertFalse(resume.is_current(self.data, self.configured))

    def test_changed_log_prevents_skipping(self):
        self.execute()
        self.log.write_text(self.log.read_text()+'changed after acceptance\n')
        with patch.object(resume.qualification, 'validate_canonical'):
            self.assertFalse(resume.is_current(self.data, self.configured))


class AvailableCanonicalArtifact(unittest.TestCase):
    def test_actual_original_artifact_is_revalidated_without_adapter_metadata(self):
        configured = next(r for r in MANIFEST['runs'] if r['name']=='fusion-seed-1')
        log = ROOT/'build/cpu13/results/fusion-seed-1.log'
        binary = original.binary_path(13, configured['tier'], MANIFEST['tiers'][configured['tier']])
        if not all(p.is_file() for p in (log, Path(str(log)+'.run.json'), binary, Path(str(binary)+'.build.json'))):
            self.skipTest('complete actual fusion artifact is not present')
        self.assertTrue(resume.is_current(MANIFEST, configured))


if __name__ == '__main__':
    unittest.main()

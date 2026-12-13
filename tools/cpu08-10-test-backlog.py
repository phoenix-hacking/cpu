#!/usr/bin/env python3
"""Targeted negative tests for archived backlog provenance and diagnostics."""
import copy
import importlib.util
import json
from pathlib import Path
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('cpu08_10_backlog', HERE / 'cpu08-10-backlog.py')
b = importlib.util.module_from_spec(spec)
spec.loader.exec_module(b)


class EvidenceRejections(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.records = {cpu: b.read_json(b.ROOT / f'cores/cpu{cpu:02}/verification/backlog/results.json')
                       for cpu in (8, 9, 10)}

    def test_unmodified_archives(self):
        for cpu, record in self.records.items():
            b.validate(cpu, record)

    def test_missing_artifact_hash_rejected(self):
        record = copy.deepcopy(self.records[9])
        del record['artifact_hashes'][record['rows'][0]['log']]
        with self.assertRaisesRegex(ValueError, 'artifact inventory'):
            b.validate(9, record)

    def test_missing_receipt_field_rejected(self):
        record = copy.deepcopy(self.records[10])
        del record['rows'][0]['build_receipt']
        with self.assertRaisesRegex(ValueError, 'artifact field'):
            b.validate(10, record)

    def test_rehashed_wrong_build_sources_rejected(self):
        record = self.records[10]
        target = b.ROOT / record['rows'][0]['build_receipt']
        changed = b.read_json(target)
        source = 'cores/cpu10/rtl/cpu10_backend.sv'
        changed['inputs']['source_hashes'][source] = '0' * 64
        # Even self-consistent derived fingerprints cannot substitute another RTL snapshot.
        changed['input_fingerprint'] = b.evidence._fingerprint(changed['inputs'])
        identity = {key: changed[key] for key in ('binary', 'binary_sha256', 'input_fingerprint')}
        changed['build_fingerprint'] = b.evidence._fingerprint(identity)
        original = b.read_json
        with patch.object(b, 'read_json', side_effect=lambda p: changed if p == target else original(p)):
            with self.assertRaisesRegex(ValueError, 'build source inventory'):
                b.validate(10, record)

    def test_different_run_binary_rejected(self):
        record = self.records[9]
        target = b.ROOT / record['rows'][0]['provenance']
        changed = b.read_json(target)
        changed['binary_sha256'] = '0' * 64
        original = b.read_json
        with patch.object(b, 'read_json', side_effect=lambda p: changed if p == target else original(p)):
            with self.assertRaisesRegex(ValueError, 'different build'):
                b.validate(9, record)

    def test_wrong_matrix_transformation_rejected(self):
        record = copy.deepcopy(self.records[8])
        row = next(r for r in record['rows'] if r['name'] == 'matrix-ignore_waw')
        row['compiled_backend_sha256'] = '0' * 64
        with self.assertRaisesRegex(ValueError, 'reviewed transformation'):
            b.validate(8, record)

    def test_unrelated_failure_does_not_count(self):
        row = next(r for r in self.records[10]['rows'] if r['expected_fatal'])
        text = (b.ROOT / row['log']).read_text().replace(row['expected_fatal'], 'UNRELATED_FAILURE')
        with self.assertRaisesRegex(ValueError, 'intended diagnostic'):
            b.exact_rejection(text, 1, row['expected_fatal'])

    def test_negative_cannot_carry_positive_banner(self):
        row = next(r for r in self.records[10]['rows'] if r['expected_fatal'])
        text = (b.ROOT / row['log']).read_text() + '\nCPU10_BACKEND_PASS bogus=1\n'
        with self.assertRaisesRegex(ValueError, 'intended diagnostic'):
            b.exact_rejection(text, 1, row['expected_fatal'])


if __name__ == '__main__':
    unittest.main(verbosity=2)

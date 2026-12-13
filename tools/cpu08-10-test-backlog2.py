#!/usr/bin/env python3
"""Standalone negative controls for CPU8--10 backlog2 archive validation."""
import copy
import importlib.util
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('cpu08_10_backlog2', HERE / 'cpu08-10-backlog2.py')
b = importlib.util.module_from_spec(spec)
spec.loader.exec_module(b)


class ArchiveRejections(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.records = {cpu: b.read_json(b.ROOT / f'cores/cpu{cpu:02}/verification/backlog2/results.json')
                       for cpu in (8, 9, 10)}

    def test_unchanged_archives(self):
        for cpu, record in self.records.items():
            b.validate(cpu, record)

    def test_relocated_archive_without_build_tree(self):
        record = self.records[8]
        with tempfile.TemporaryDirectory(prefix='cpu0810-relocated-') as directory:
            relocated = Path(directory)
            for name in set(record['source_hashes']) | set(record['artifact_hashes']):
                target = relocated / name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(b.ROOT / name, target)
            with patch.object(b, 'ROOT', relocated):
                b.validate(8, record)

    def test_missing_source_rejected(self):
        record = copy.deepcopy(self.records[8])
        del record['source_hashes']['cores/cpu08/rtl/cpu08_backend.sv']
        with self.assertRaisesRegex(ValueError, 'source inventory'):
            b.validate(8, record)

    def test_missing_artifact_rejected(self):
        record = copy.deepcopy(self.records[9])
        del record['artifact_hashes'][record['rows'][0]['receipt']]
        with self.assertRaisesRegex(ValueError, 'artifact inventory'):
            b.validate(9, record)

    def test_missing_build_receipt_rejected(self):
        record = copy.deepcopy(self.records[8])
        del record['build_receipt']
        with self.assertRaisesRegex(ValueError, 'build/run artifact fields'):
            b.validate(8, record)

    def test_missing_run_receipt_rejected(self):
        record = copy.deepcopy(self.records[10])
        del record['rows'][0]['receipt']
        with self.assertRaisesRegex(ValueError, 'receipt/artifact field'):
            b.validate(10, record)

    def test_extra_requirement_rejected(self):
        record = copy.deepcopy(self.records[10])
        record['requirements'].append('CPU10-G007')
        with self.assertRaisesRegex(ValueError, 'eligible requirement inventory'):
            b.validate(10, record)

    def test_fabricated_cell_rejected(self):
        record = copy.deepcopy(self.records[8])
        record['rows'][0]['cells']['CPU08-V002']['fabricated=1'] = 1
        with self.assertRaisesRegex(ValueError, 'raw execution'):
            b.validate(8, record)

    def test_missing_raw_cell_rejected(self):
        record = self.records[9]
        text = (b.ROOT / record['rows'][0]['log']).read_text()
        text = '\n'.join(line for line in text.splitlines() if 'key=fanout=6:mask=7:reuse=1 ' not in line)
        with self.assertRaisesRegex(ValueError, 'missing, duplicate or unexpected cells'):
            b.positive(9, text, 0)

    def test_rehashed_wrong_build_sources_rejected(self):
        record = self.records[10]
        target = b.ROOT / record['build_receipt']
        changed = b.read_json(target)
        changed['inputs']['sources']['cores/cpu10/rtl/cpu10_backend.sv'] = '0' * 64
        changed['input_fingerprint'] = b.fingerprint(changed['inputs'])
        changed['build_fingerprint'] = b.fingerprint({k: changed[k] for k in ('binary', 'binary_sha256', 'input_fingerprint')})
        original = b.read_json
        with patch.object(b, 'read_json', side_effect=lambda p: changed if p == target else original(p)):
            with self.assertRaisesRegex(ValueError, 'build receipt source'):
                b.validate(10, record)

    def test_rehashed_wrong_top_rejected(self):
        record = self.records[9]
        target = b.ROOT / record['build_receipt']
        changed = b.read_json(target)
        command = changed['inputs']['command']
        command[command.index('--top-module') + 1] = 'unrelated_empty_top'
        changed['input_fingerprint'] = b.fingerprint(changed['inputs'])
        changed['build_fingerprint'] = b.fingerprint({k: changed[k] for k in ('binary', 'binary_sha256', 'input_fingerprint')})
        original = b.read_json
        with patch.object(b, 'read_json', side_effect=lambda p: changed if p == target else original(p)):
            with self.assertRaisesRegex(ValueError, 'build receipt source'):
                b.validate(9, record)

    def test_rehashed_wrong_compiler_source_argument_rejected(self):
        record = self.records[8]
        target = b.ROOT / record['build_receipt']
        changed = b.read_json(target)
        changed['inputs']['command'][-1] = '/tmp/unrelated_testbench.sv'
        changed['input_fingerprint'] = b.fingerprint(changed['inputs'])
        changed['build_fingerprint'] = b.fingerprint({k: changed[k] for k in ('binary', 'binary_sha256', 'input_fingerprint')})
        original = b.read_json
        with patch.object(b, 'read_json', side_effect=lambda p: changed if p == target else original(p)):
            with self.assertRaisesRegex(ValueError, 'build receipt source'):
                b.validate(8, record)

    def test_wrong_run_build_rejected(self):
        record = self.records[9]
        target = b.ROOT / record['rows'][0]['receipt']
        changed = b.read_json(target)
        changed['binary_sha256'] = '0' * 64
        original = b.read_json
        with patch.object(b, 'read_json', side_effect=lambda p: changed if p == target else original(p)):
            with self.assertRaisesRegex(ValueError, 'run receipt'):
                b.validate(9, record)

    def test_unrelated_failure_rejected(self):
        row = self.records[8]['rows'][1]
        text = (b.ROOT / row['log']).read_text().replace(row['diagnostic'], 'UNRELATED_FAILURE')
        with self.assertRaisesRegex(ValueError, 'intended diagnostic'):
            b.negative(text, 1, row['diagnostic'])

    def test_misleading_diagnostic_mention_rejected(self):
        row = self.records[9]['rows'][1]
        text = (b.ROOT / row['log']).read_text().replace(
            ': ' + row['diagnostic'] + ' ', ': UNRELATED_FAILURE mentioning ' + row['diagnostic'] + ' ')
        with self.assertRaisesRegex(ValueError, 'intended diagnostic'):
            b.negative(text, 1, row['diagnostic'])

    def test_negative_cannot_supply_coverage(self):
        row = self.records[10]['rows'][1]
        text = (b.ROOT / row['log']).read_text() + '\nCPU10_BACKLOG2_CELL bogus=1\n'
        with self.assertRaisesRegex(ValueError, 'intended diagnostic'):
            b.negative(text, 1, row['diagnostic'])

    def test_extra_timestamped_error_rejected(self):
        row = self.records[10]['rows'][1]
        text = (b.ROOT / row['log']).read_text() + '\n[123] %Error: unrelated secondary error\n'
        with self.assertRaisesRegex(ValueError, 'intended diagnostic'):
            b.negative(text, 1, row['diagnostic'])

    def test_missing_actual_unit_cell_rejected(self):
        record = self.records[8]
        text = (b.ROOT / record['rows'][0]['log']).read_text()
        text = '\n'.join(line for line in text.splitlines() if 'key=mask=31:start=4:signs=31:wait=8 ' not in line)
        with self.assertRaisesRegex(ValueError, 'production-unit retention cell'):
            b.retention(8, text)


if __name__ == '__main__':
    unittest.main(verbosity=2)

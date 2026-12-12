"""Ensure incomplete CPU16 results cannot silently pass the local report."""
import importlib.util
import json
from pathlib import Path
import unittest

import configuration

STAGE = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location(
    'stage_results', STAGE.parents[1] / 'tools/standalone-results.py')
results = importlib.util.module_from_spec(spec)
spec.loader.exec_module(results)


class ArchiveTests(unittest.TestCase):
    def setUp(self):
        self.record = json.loads((STAGE / 'verification/standalone-results.json').read_text())
        self.runs = self.record['runs']

    def rejected(self, reason):
        with self.assertRaisesRegex(ValueError, reason):
            results.verify(STAGE, 16, self.record)

    def test_current(self):
        results.verify(STAGE, 16, self.record)

    def test_missing_host(self):
        del self.runs['ooo-6-256-2/42']
        self.rejected('run inventory')

    def test_host_missing_fault(self):
        row = self.runs['ooo-4-256-2/1']['summary']
        row[0] = row[0].replace('traps=3', 'traps=2')
        self.rejected('ooo-4-256-2/1')

    def test_changed_host(self):
        self.record['source_hashes']['cores/cpu16/rtl/scalar/cpu16_service.sv'] = '0' * 64
        self.rejected('Source or file list changed')

    def test_bank_trace(self):
        row = self.runs['256-4-b1/fast/42']['summary']
        row[0] = row[0].replace('trims=72', 'trims=71')
        self.rejected('256-4-b1/fast/42')

    def test_hardware_disagreement(self):
        row = self.runs['hardware-256-2/fast/1']['summary']
        row[0] = row[0].split('digest=')[0] + 'digest=0000000000000000'
        self.rejected('architectural mismatch')

    def test_wrong_checker(self):
        self.record['mutations']['field'] = 'CPU16_RESTART_INDEX'
        self.rejected('Wrong negative field')

    def test_missing_uvm_hit(self):
        hits = self.runs['256-2/uvm/1']['bins']['ordinary']
        hits[next(iter(hits))] = 0
        self.rejected('native bins')

    def test_incomplete_shape(self):
        record = json.loads(configuration.ARCHIVE.read_text())
        record['cells']['vlen128/vsew0/vlmul5'] = 11
        with self.assertRaisesRegex(ValueError, 'AVL interaction matrix'):
            configuration.validate(record)


if __name__ == '__main__':
    unittest.main()

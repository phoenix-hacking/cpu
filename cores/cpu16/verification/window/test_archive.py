"""Sensitivity checks for the offline CPU16 window validator."""
import json
import re
import unittest

import run


class WindowEvidence(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(run.ARCHIVE.read_text())
        self.lines = self.data['runs']['l4/b1/s42']

    def reject(self, why):
        with self.assertRaisesRegex(ValueError, why):
            run.validate(self.data)

    def test_stale_source(self):
        self.data['source_hashes'].pop('cores/cpu16/rtl/cpu16_window.sv')
        self.reject('Stale')

    def test_missing_shape(self):
        self.data['runs'].pop('l2/b4/s1')
        self.reject('inventory')

    def test_missing_four_way_stall(self):
        self.lines[2] = re.sub(r'all=\d+', 'all=0', self.lines[2])
        self.reject('Missing bank conflict')

    def test_wrong_geometry(self):
        lines = self.data['runs']['l1/b1/s42']
        lines[1] = lines[1].replace('two=0', 'two=4')
        self.reject('Impossible lane')

    def test_duplicate_reason(self):
        self.lines[50] = self.lines[52]
        self.reject('duplicate squash')

    def test_store_corruption(self):
        self.lines[-1] = self.lines[-1][:-1]+'0'
        self.reject('Signature')

    def test_summary_inflation(self):
        self.data['cells']['chain/last/memory/addi'] += 1
        self.reject('Derived coverage')

    def test_missing_native_bin(self):
        self.data['native']['1']['hits'].popitem()
        self.reject('Native cross')

    def test_wrong_native_count(self):
        hits = self.data['native']['42']['hits']
        hits[next(iter(hits))] += 1
        self.reject('Native cross')

    def test_uvm_error(self):
        self.data['native']['1']['reports'][0] = 'UVM_ERROR : 1'
        self.reject('UVM totals')

    def test_wrong_negative(self):
        self.data['failures']['STICKY'] = self.data['failures']['SIGN']
        self.reject('Wrong first failure')

    def test_missing_rtl_control(self):
        del self.data['failures']['GRANDCHILD']
        self.reject('Control inventory')


if __name__ == '__main__':
    unittest.main()

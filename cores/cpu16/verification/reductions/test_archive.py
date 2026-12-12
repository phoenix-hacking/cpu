"""Negative archive checks run without a simulator or imported UVM tree."""
import json
import unittest

import run


class ArchiveTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(run.ARCHIVE.read_text())
        self.unit = self.data['runs']['folds-128/s42']
        self.host = self.data['runs']['program-stencil-4/s1']
        self.uvm = self.data['runs']['fold-uvm/s42']

    def reject(self, pattern):
        with self.assertRaisesRegex(ValueError, pattern):
            run.validate(self.data)

    def test_missing_mask(self):
        self.unit[-2] = self.unit[-2][:-1] + 'e'
        self.reject('Incomplete cross')

    def test_duplicate_group(self):
        self.unit[2] = self.unit[3]
        self.reject('Incomplete cross')

    def test_missing_invalid(self):
        self.unit[-1] = self.unit[-1].replace('nv=3557', 'nv=3556')
        self.reject('Reduction signature')

    def test_wrong_result(self):
        self.unit[-1] = self.unit[-1][:-1] + '0'
        self.reject('Reduction signature')

    def test_missing_store(self):
        self.host[0] = self.host[0].replace('stores=23', 'stores=22')
        self.reject('Stencil data')

    def test_lost_flag(self):
        self.host[1] = self.host[1].replace('flags=17', 'flags=1')
        self.reject('Stencil data')

    def test_missing_host(self):
        del self.data['runs']['program-stencil-6/s42']
        self.reject('Run inventory')

    def test_uvm_error(self):
        self.uvm[1] = 'UVM_ERROR : 1'
        self.reject('UVM diagnostics')

    def test_missing_native_bin(self):
        self.data['native']['fold-uvm/s42'].popitem()
        self.reject('Incomplete native')

    def test_repeated_native_bin(self):
        bins = self.data['native']['fold-uvm/s1']
        bins[next(iter(bins))] = 2
        self.reject('Incomplete native')

    def test_missing_mutation(self):
        del self.data['failures']['ordered-source']
        self.reject('Control inventory')

    def test_wrong_mutation(self):
        self.data['failures']['ordered-source'] = self.data['failures']['signal-nan']
        self.reject('Wrong first failure')

    def test_stale_source(self):
        del self.data['source_hashes']['cores/cpu16/rtl/cpu16_fp_lane.sv']
        self.reject('Stale reduction')

    def test_invented_cell(self):
        self.data['cells']['stencil/w4/s1/e32'] = 23
        self.reject('Incorrect reduction')


if __name__ == '__main__':
    unittest.main()

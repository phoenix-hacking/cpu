"""Reject partial boots and unbound or incomplete kernel receipts, offline."""
import json
import unittest

import run


class KernelReceipt(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(run.ARCHIVE.read_text())
        self.host = self.data['runs']['4']
        self.boot = self.host['boot']

    def reject(self, message):
        with self.assertRaisesRegex(ValueError, message):
            run.validate(self.data)

    def test_old_image(self):
        self.data['guest']['hashes']['arch/riscv/boot/Image'] = 'f'*64
        self.reject('Wrong first failure')

    def test_missing_host(self):
        self.data['runs'].pop('6')
        self.reject('Both host widths')

    def test_stale_probe(self):
        self.data['source_hashes'].pop('cores/cpu16/verification/kernel/cpu16_probe.c')
        self.reject('Stale kernel')

    def test_trace_drift(self):
        self.host['trace_sha256'] = '0'*64
        self.reject('Trace digest')

    def test_userspace(self):
        self.boot[-1] = self.boot[-1].replace('user=0', 'user=1')
        self.reject('user-mode escape')

    def test_entry_only(self):
        del self.boot[-4:]
        self.reject('milestone inventory')

    def test_wrong_symbol(self):
        self.data['guest']['symbols']['start_kernel'] = 'ffffffff80000004'
        self.reject('start_kernel')

    def test_missing_arithmetic(self):
        self.boot[-2] = self.boot[-2].replace('vadd_vi=6', 'vadd_vi=5')
        self.reject('vector execution')

    def test_wrong_vs(self):
        pos = next(i for i, s in enumerate(self.boot) if 'K9_TRAP' in s and 'vs=3' in s)
        self.boot[pos] = self.boot[pos].replace('vs=3', 'vs=2')
        self.reject('supervisor event')

    def test_missing_configuration(self):
        self.host['observed'][0] = self.host['observed'][1]
        self.reject('Incomplete interaction')

    def test_native_gap(self):
        self.host['native'].popitem()
        self.reject('Native coverage')

    def test_cell_inflation(self):
        self.data['defined'] = 37
        self.reject('Derived coverage')

    def test_mutant_not_detected(self):
        self.data['controls']['increment']['failure'] = 'timeout'
        self.reject('Wrong first failure')


if __name__ == '__main__':
    unittest.main()

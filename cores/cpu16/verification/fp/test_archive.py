"""Fail closed on incomplete, stale or inconsistent Wave 3 records."""
import json
import unittest

import run


class FPArchiveTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(run.ARCHIVE.read_text())
        self.row = self.data['runs']['256-2/42']

    def reject(self, reason):
        with self.assertRaisesRegex(ValueError, reason):
            run.validate(self.data)

    def test_current(self):
        run.validate(self.data)

    def test_missing_seed(self):
        del self.data['runs']['128-4-b1/1']
        self.reject('run inventory')

    def test_missing_class(self):
        self.row['groups']['e64/fn44/vf1'] = 'f' * 49 + 'e'
        self.reject('class cross')

    def test_missing_boundary(self):
        self.row['summary'] = self.row['summary'].replace('boundary=6', 'boundary=5')
        self.reject('counters')

    def test_unfused(self):
        self.row['summary'] = self.row['summary'].replace('fused=8', 'fused=0')
        self.reject('counters')

    def test_digest(self):
        self.row['summary'] = self.row['summary'].split('digest=')[0] + 'digest=' + '0'*16
        self.reject('trace disagreement')

    def test_stale_reference(self):
        del self.data['source_hashes']['cores/cpu16/rtl/scalar/cpu05_fp_pkg.sv']
        self.reject('Stale FP')

    def test_wrong_negative(self):
        self.data['mutations']['fp-mask'] = '%Fatal: CPU16_FP_CONTEXT'
        self.reject('first failure')


if __name__ == '__main__':
    unittest.main()

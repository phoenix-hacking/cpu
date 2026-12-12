"""Require the entire integer cross, illegal controls and matching readback."""
import json
import unittest

import run


class PermuteTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(run.ARCHIVE.read_text())

    def test_mask_hole(self):
        self.data['runs']['128']['groups']['e16/form2/alias1']['7'] = 'f'*35+'e'
        with self.assertRaisesRegex(ValueError, 'Incomplete permutation cross'):
            run.validate(self.data)

    def test_dropped_overlap(self):
        del self.data['runs']['256']['groups']['e64/form0/alias2']
        with self.assertRaisesRegex(ValueError, 'Incomplete permutation cross'):
            run.validate(self.data)

    def test_missing_illegal(self):
        row = self.data['runs']['256']
        row['summary'] = row['summary'].replace('illegal=4608', 'illegal=0')
        with self.assertRaisesRegex(ValueError, 'Incorrect permutation counters'):
            run.validate(self.data)

    def test_signature(self):
        row = self.data['runs']['128']
        row['summary'] = row['summary'][:-1] + ('0' if row['summary'][-1] != '0' else '1')
        with self.assertRaisesRegex(ValueError, 'trace disagreement'):
            run.validate(self.data)


if __name__ == '__main__':
    unittest.main()

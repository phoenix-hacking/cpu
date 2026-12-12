"""Check that losing a mask or overlap observation fails the report."""
import json
import unittest

import run


class MaskArchiveTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(run.ARCHIVE.read_text())
        self.run = self.data['runs']['128']

    def test_missing_overlap(self):
        del self.run['groups']['e32/form1/alias3']
        with self.assertRaisesRegex(ValueError, 'Incomplete mask cross'):
            run.validate(self.data)

    def test_missing_position(self):
        self.run['groups']['e8/form0/alias0']['0'] = 'f' * 35 + 'e'
        with self.assertRaisesRegex(ValueError, 'Incomplete mask cross'):
            run.validate(self.data)

    def test_trace_mismatch(self):
        self.run['summary'] = self.run['summary'].partition('digest=')[0] + 'digest=' + '0'*16
        with self.assertRaisesRegex(ValueError, 'Mask trace disagreement'):
            run.validate(self.data)

    def test_stale_lane(self):
        del self.data['source_hashes']['cores/cpu16/rtl/cpu16_lane.sv']
        with self.assertRaisesRegex(ValueError, 'Stale mask evidence'):
            run.validate(self.data)


if __name__ == '__main__':
    unittest.main()

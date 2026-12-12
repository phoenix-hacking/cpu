"""Reset coverage requires both late replies and exact drained ownership."""
import json
import unittest

import run


class ResetArchiveTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(run.ARCHIVE.read_text())

    def test_incomplete(self):
        del self.data['cells']['response/store/outstanding1/replacement']
        with self.assertRaisesRegex(ValueError, 'Incomplete reset cross'):
            run.validate(self.data)

    def test_dropped_duplicate(self):
        host = 'warm/width4/seed1'
        self.data['runs'][host] = self.data['runs'][host].replace('stale=2', 'stale=1')
        with self.assertRaisesRegex(ValueError, 'Warm drain counters'):
            run.validate(self.data)

    def test_incomplete_host(self):
        del self.data['runs']['warm/width6/seed42']
        with self.assertRaisesRegex(ValueError, 'Warm drain counters'):
            run.validate(self.data)

    def test_stale_host(self):
        del self.data['source_hashes']['cores/cpu16/rtl/scalar/cpu16_ooo.sv']
        with self.assertRaisesRegex(ValueError, 'Stale reset evidence'):
            run.validate(self.data)


if __name__ == '__main__':
    unittest.main()

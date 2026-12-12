"""Negative controls for the archived retirement and workload checks."""
from pathlib import Path
import runpy
import unittest
import zipfile

campaign = runpy.run_path(str(Path(__file__).with_name('run.py')))


class AblationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with zipfile.ZipFile(campaign['ARCHIVE']) as z:
            cls.raw = {name: z.read(name) for name in z.namelist()}

    def reject(self, key, edited, reason):
        files = dict(self.raw)
        self.assertNotEqual(files[key], edited)
        files[key] = edited
        with self.assertRaisesRegex(ValueError, reason):
            campaign['inspect'](files)

    def test_changed_retirement(self):
        key = 'w4/s1.trace'
        self.reject(key, self.raw[key].replace(b'0 2 0 4', b'0 2 0 5', 1),
                    'trace differs between ablations')

    def test_coupled_corruption_across_four_variants(self):
        key = 'w6/s42.trace'
        data = self.raw[key]
        for variant in range(4):
            prefix = f'0 {variant} 0 '.encode()
            data = data.replace(prefix + b'4', prefix + b'5', 1)
        self.reject(key, data, 'trace changed with width or seed')

    def test_missing_workload(self):
        key = 'w4/s42.log'
        lines = self.raw[key].splitlines(keepends=True)
        self.reject(key, b''.join(x for x in lines if b'workload=1 variant=2 ' not in x),
                    'Missing workload')

    def test_unrelated_fault(self):
        key = 'mutation.log'
        self.reject(key, self.raw[key].replace(b'CPU15_EVAL_VALUE_REPLAY', b'UNEXPECTED'),
                    'unexpected checker')


if __name__ == '__main__':
    unittest.main()

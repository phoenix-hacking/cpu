"""A success summary must never substitute for individual measurements."""
import json
import unittest

import run


def read(test):
    return json.loads(run.archive(test).read_text())


class ProgramTests(unittest.TestCase):
    def test_duplicate_restart(self):
        data = read('restart')
        lines = data['runs']['w4/s42']
        lines[1] = lines[0]
        with self.assertRaisesRegex(ValueError, 'restart mismatch'):
            run.validate('restart', data)

    def test_incomplete_prefix(self):
        data = read('restart')
        lines = data['runs']['w6/s42']
        lines[0] = lines[0].replace('transfers=8', 'transfers=7')
        with self.assertRaisesRegex(ValueError, 'restart mismatch'):
            run.validate('restart', data)

    def test_suppressed_bus_access(self):
        data = read('restart')
        lines = data['runs']['w4/s42']
        lines[-2] = lines[-2].replace('traps=0', 'traps=1')
        with self.assertRaisesRegex(ValueError, 'restart mismatch'):
            run.validate('restart', data)

    def test_missing_context_word(self):
        data = read('context')
        lines = data['runs']['w6/s42']
        lines[8] = lines[8].replace('words=128', 'words=127')
        with self.assertRaisesRegex(ValueError, 'Context mismatch'):
            run.validate('context', data)

    def test_cross_owner(self):
        data = read('context')
        lines = data['runs']['w4/s42']
        lines[0] = lines[0].replace('owner=0', 'owner=1')
        with self.assertRaisesRegex(ValueError, 'Context mismatch'):
            run.validate('context', data)

    def test_missing_kernel(self):
        data = read('workloads')
        del data['runs']['w4/s1'][2]
        with self.assertRaisesRegex(ValueError, 'Missing or duplicate'):
            run.validate('workloads', data)

    def test_wrong_kernel_totals(self):
        data = read('workloads')
        lines = data['runs']['w6/s1']
        lines[0] = lines[0].split('cycles=')[0]+'cycles=99999'
        with self.assertRaisesRegex(ValueError, 'Wrong totals'):
            run.validate('workloads', data)

    def test_geometry(self):
        data = read('workloads')
        del data['runs']['w6/s42']
        with self.assertRaisesRegex(ValueError, 'Run inventory'):
            run.validate('workloads', data)

    def test_stale_provider(self):
        data = read('workloads')
        del data['source_hashes']['cores/cpu16/tb/cpu16_program.svh']
        with self.assertRaisesRegex(ValueError, 'Stale'):
            run.validate('workloads', data)

    def test_only_summary(self):
        data = read('restart')
        data['cells'] = {}
        with self.assertRaisesRegex(ValueError, 'Incomplete restart coverage'):
            run.validate('restart', data)


if __name__ == '__main__':
    unittest.main()

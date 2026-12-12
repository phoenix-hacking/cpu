"""Reject missing activity, incorrect outcomes and invalid progress records."""
import json
import re
import unittest

import run


def read(suite):
    return json.loads(run.archive(suite).read_text())


class TrafficTests(unittest.TestCase):
    def setUp(self):
        self.data = read('traffic')

    def check_invalid(self, cause):
        with self.assertRaisesRegex(ValueError, cause):
            run.validate('traffic', self.data)

    def test_missing_field(self):
        lines = self.data['runs']['memory-cross/s42']
        lines[-2] = lines[-2][:-1]+'e'
        self.check_invalid('Missing memory cross')

    def test_duplicate(self):
        lines = self.data['runs']['memory-cross/s42']
        lines[1] = lines[0]
        self.check_invalid('Missing memory cross')

    def test_suppression(self):
        lines = self.data['runs']['memory-cross/s42']
        lines[-1] = lines[-1].replace('suppressed=3456', 'suppressed=3455')
        self.check_invalid('Memory totals')

    def test_no_replay(self):
        lines = self.data['runs']['peer-6/s42']
        lines[1] = lines[1].replace('snoop_replays=1', 'snoop_replays=0')
        self.check_invalid('Peer measurements')

    def test_no_drain(self):
        lines = self.data['runs']['peer-4/s42']
        lines[0] = lines[0].replace('drained=1', 'drained=0')
        self.check_invalid('Peer progress')

    def test_wrong_failure(self):
        key = 'peer-4/DROP_PROBE'
        self.data['controls'][key] = self.data['controls']['peer-4/CORRUPT_STORE']
        self.check_invalid('Wrong first checker')

    def test_hash(self):
        del self.data['source_hashes']['cores/cpu16/rtl/scalar/cpu15_lsq.sv']
        self.check_invalid('Stale')


class PressureTests(unittest.TestCase):
    def setUp(self):
        self.data = read('pressure')
        self.lines = self.data['runs']['pressure/s1']

    def check_invalid(self, cause):
        with self.assertRaisesRegex(ValueError, cause):
            run.validate('pressure', self.data)

    def test_missing_layout(self):
        del self.lines[39:78]
        self.check_invalid('Pressure inventory')

    def test_no_concurrency(self):
        self.lines[0] = re.sub(r'overlap=\d+', 'overlap=0', self.lines[0])
        self.check_invalid('No concurrent pressure')

    def test_above_service_bound(self):
        self.lines[1] = re.sub(r'worst=\d+', 'worst=5', self.lines[1])
        self.check_invalid('Service bound')

    def test_missing_walk(self):
        self.lines[3] = re.sub(r'grants=\d+', 'grants=1', self.lines[3])
        self.check_invalid('Walker accounting')

    def test_full_vector_arbitration(self):
        for i, line in enumerate(self.lines):
            if 'bin=6 ' in line:
                self.lines[i] = re.sub(r'hits=\d+', 'hits=0', line)
        self.check_invalid('Unhit arbitration cell 6')

    def test_missing_control(self):
        del self.data['controls']['pressure/BAD_RESULT']
        self.check_invalid('Negative control inventory')

    def test_invented_counts(self):
        self.data['cells']['s1/scalar/full/probe'] += 1
        self.check_invalid('Incorrect coverage record')


class BankTests(unittest.TestCase):
    def setUp(self):
        self.data = read('banks')
        self.lines = self.data['runs']['banks/s1']
        self.index = next(i for i, line in enumerate(self.lines) if 'lanes=4 banks=1' in line)

    def check_invalid(self, cause):
        with self.assertRaisesRegex(ValueError, cause):
            run.validate('banks', self.data)

    def corrupt(self, field, value):
        self.lines[self.index] = re.sub(rf'{field}=[0-9a-f]+', f'{field}={value}',
                                        self.lines[self.index])

    def test_duplicate_design(self):
        self.lines[0] = self.lines[1]
        self.check_invalid('Duplicate bank geometry')

    def test_no_retry(self):
        self.corrupt('splits', 0)
        self.check_invalid('Bank conflicts')

    def test_wrong_suffix(self):
        self.corrupt('blocked', 2)
        self.check_invalid('Bank conflicts')

    def test_no_merge(self):
        self.corrupt('merged', 0)
        self.check_invalid('Bank merging')

    def test_no_stalls(self):
        self.corrupt('holds', 0)
        self.check_invalid('Bank activity')

    def test_disagreement(self):
        self.corrupt('digest', '0000000000000000')
        self.check_invalid('Inconsistent results')

    def test_missing_trial(self):
        self.corrupt('cases', 1279)
        self.check_invalid('Bank geometry')


if __name__ == '__main__':
    unittest.main()

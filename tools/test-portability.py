"""Negative tests for the independent build and hardware checks."""
import runpy
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
flat = runpy.run_path(str(HERE / 'check-flat.py'))
hardware = runpy.run_path(str(HERE / 'rtl-hardware.py'))
suite = runpy.run_path(str(HERE / 'standalone-uvm.py'))


class Portability(unittest.TestCase):
    def test_local_paths(self):
        with tempfile.TemporaryDirectory() as temp:
            parent = Path(temp).resolve()
            stage = parent / 'cpu01'
            stage.mkdir()
            (stage / 'top.sv').touch()
            (parent / 'outside.sv').touch()
            (stage / 'alias.sv').symlink_to(parent / 'outside.sv')
            self.assertEqual(flat['local'](stage, 'top.sv'), stage / 'top.sv')
            for path in ('../outside.sv', 'alias.sv', 'missing.sv', str(parent / 'outside.sv')):
                with self.subTest(path=path), self.assertRaises(SystemExit):
                    flat['local'](stage, path)

    def test_fixed_lanes(self):
        code = """// while is text here
        for(int k=0;k<WIDTH;k++)begin
          for(int p=0;p<k;p++) prefix[k] |= stop[p];
        end"""
        self.assertEqual(hardware['check'](code), 2)
        with self.assertRaises(ValueError):
            hardware['check'](code + " for(int q=0;q<k;q++) q_out[q]=0;")

    def test_reject_simulation_and_data_dependent_loops(self):
        for code in ('initial begin end', 'repeat(retired) advance();', 'while(active) step();',
                     'for(int k=0;k<count_q;k++) step();', 'for(int k=0;k<n;k++) step();',
                     'for(int k=0;k<WIDTH;k--) step();', 'for(int k=7;k>=0;++k) step();',
                     'for(int k=0;k!=WIDTH;k++) step();', 'for(int k=0;k<WIDTH;k+=stride) step();', '#1 latch = d;', 'assert property(p);'):
            with self.subTest(code=code), self.assertRaises(ValueError):
                hardware['check'](code)

    def test_no_vacuous_coverage(self):
        for observations in ([], [(0, {}, {})], [(0, {'one': 1}, {})],
                             [(0, {str(i): int(i != 10) for i in range(121)}, {})]):
            with self.assertRaises(ValueError):
                suite['require_hits'](1, suite['count_bins'](1, False, observations))

    def test_all_scheduled_commands(self):
        for n in range(1, 15):
            with self.subTest(cpu=n):
                suite['contracts'](n, False)
        suite['contracts'](14, True)
        suite['width_contracts']()

    def test_missing_or_relabelled_stimulus(self):
        _, rows, _ = suite['contracts'](1, False)
        for plan in (rows[:-1], [*rows[:-1], rows[0]],
                     [*rows[:1], dict(rows[0], name='other'), *rows[2:]],
                     [dict(rows[0], name='../outside'), *rows[1:]]):
            with self.assertRaises(ValueError):
                suite['check_plan'](1, False, plan)

    def test_complete_bus_accounting(self):
        prefix = 'UVM_INFO [CPU02_BUS_ACCOUNTED] '
        fetch = prefix + 'instruction_monitor accepted=4 responded=3 canceled=1'
        data = prefix + 'data_monitor accepted=2 responded=2 canceled=0'
        suite['check_bus'](2, fetch + '\n' + data)
        for log in (fetch, data, fetch + '\n' + fetch,
                    fetch.replace('canceled=1', 'canceled=0') + '\n' + data):
            with self.assertRaises(ValueError):
                suite['check_bus'](2, log)

    def test_positive_inventory_and_negative_exclusion(self):
        bins = {str(i): 1 for i in range(121)}
        good = (0, bins, {})
        self.assertEqual(suite['count_bins'](1, False, [good])[0], bins)
        for extra in ((0, {'1': 1}, {}), (0, bins, {'expected_fatal': 'DIFF'})):
            with self.assertRaises(ValueError):
                suite['count_bins'](1, False, [good, extra])

    def test_width_union_matches_each_profile_and_bin(self):
        key = 'env::lane_cg.lane_length.<each_lane[5],compressed>'
        base = {p: {**{str(i): 1 for i in range(143)}, key: 0} for p in range(4)}
        width = {p: {**base[p], key: 2} for p in base}
        self.assertEqual(suite['fullcore_union'](base, width)[1][key], 2)
        for bad in (dict(width[1], **{key: 0}), {**width[1], 'extra': 1}):
            with self.assertRaises(ValueError):
                suite['fullcore_union'](base, {**width, 1: bad})
        base[1]['0'] = width[1]['0'] = 0
        with self.assertRaises(ValueError):
            suite['fullcore_union'](base, width)

    def test_profiles_must_close_independently(self):
        seen = [(k, {str(i): 1 for i in range(144)}, {}) for k in range(4)]
        self.assertEqual(len(suite['count_bins'](14, True, seen)), 4)
        with self.assertRaises(ValueError):
            suite['count_bins'](14, True, seen[:3])


if __name__ == '__main__':
    unittest.main()

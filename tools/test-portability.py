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
                     'for(int k=0;k<WIDTH;k+=stride) step();', '#1 latch = d;', 'assert property(p);'):
            with self.subTest(code=code), self.assertRaises(ValueError):
                hardware['check'](code)

    def test_no_vacuous_coverage(self):
        for observations in ([], [(0, {}, {})], [(0, {'one': 1}, {})],
                             [(0, {str(i): int(i != 10) for i in range(121)}, {})]):
            with self.assertRaises(ValueError):
                suite['aggregate'](1, False, observations)

    def test_profiles_must_close_independently(self):
        seen = [(k, {str(i): 1 for i in range(144)}, {}) for k in range(4)]
        self.assertEqual(len(suite['aggregate'](14, True, seen)), 4)
        with self.assertRaises(ValueError):
            suite['aggregate'](14, True, seen[:3])


if __name__ == '__main__':
    unittest.main()

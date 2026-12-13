"""Ensure that edited or incomplete evidence cannot pass the local report."""
import copy
import json
import unittest
from run import ARCHIVE, verify, reconstruct


class RecordTests(unittest.TestCase):
    def setUp(self):
        self.record = json.loads(ARCHIVE.read_text())
        self.raw = self.record["raw"]

    def test_stale(self):
        self.record["source_hashes"]["cores/cpu20/rtl/cpu20_core.sv"] = "0"*64
        with self.assertRaises(ValueError):
            verify(self.record)

    def test_native_gap(self):
        self.raw["native"].pop()
        with self.assertRaises(ValueError):
            reconstruct(self.raw, 2)

    def test_missing_run(self):
        self.raw["system"].pop()
        with self.assertRaises(ValueError):
            reconstruct(self.raw, 2)

    def test_mutant(self):
        self.raw["negative"]["reserve"] = self.raw["negative"]["signature"]
        with self.assertRaises(ValueError):
            reconstruct(self.raw, 2)

    def test_duplicate_seed(self):
        self.raw["fast"][2] = copy.deepcopy(self.raw["fast"][1])
        with self.assertRaises(ValueError):
            reconstruct(self.raw, 2)

    def test_missing_cross(self):
        self.raw["fast"][0] = [s for s in self.raw["fast"][0] if not s.startswith("A20_CELL progress_1 ")]
        with self.assertRaises(ValueError):
            reconstruct(self.raw, 2)

    def test_false_cell(self):
        self.record["cells"]["cold_0"] = 0
        with self.assertRaises(ValueError):
            verify(self.record)


if __name__ == "__main__":
    unittest.main()

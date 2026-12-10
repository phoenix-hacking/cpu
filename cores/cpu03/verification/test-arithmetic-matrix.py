#!/usr/bin/env python3
"""Reject incomplete or fabricated arithmetic interaction summaries."""
import importlib.util
from pathlib import Path
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("arithmetic_matrix", HERE / "report-arithmetic-matrix.py")
matrix = importlib.util.module_from_spec(spec)
spec.loader.exec_module(matrix)


def fixture() -> str:
    lines = []
    for op in range(8):
        selected = sorted(cell for cell in matrix.expected_cells() if f":op={op}:" in cell)
        for index, key in enumerate(selected):
            count = 183 - len(selected) if index == 0 else 1
            kind, *dimensions = key.split(":")
            lines.append(f"CPU03_ARITH_CELL kind={kind} {' '.join(dimensions)} hits={count}")
    return "\n".join(lines + ["CPU03_ARITH_MATRIX PASS cells=46",
                              "CPU03_UNIT_M PASS operations=1456 aborts=40 resets=8"])


class ArithmeticMatrixRejection(unittest.TestCase):
    def test_complete_counts_are_accepted(self):
        result = matrix.parse_cells(fixture())
        self.assertEqual(len(result), 46)
        self.assertEqual(sum(result.values()), 1456)

    def test_missing_cell_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells("\n".join(fixture().splitlines()[1:]))

    def test_duplicate_cell_is_rejected(self):
        text = fixture()
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(text + "\n" + text.splitlines()[0])

    def test_zero_cell_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture().replace("hits=1\n", "hits=0\n", 1))

    def test_impossible_cell_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture() + "\nCPU03_ARITH_CELL kind=mul op=3 lhs_sign=1 rhs_sign=1 high_nonzero=0 hits=1")

    def test_wrong_request_total_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture().replace("hits=1\n", "hits=2\n", 1))

    def test_duplicate_summary_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture() + "\nCPU03_ARITH_MATRIX PASS cells=46")

    def test_abort_baseline_must_remain(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture().replace("aborts=40", "aborts=0"))


if __name__ == "__main__":
    unittest.main()

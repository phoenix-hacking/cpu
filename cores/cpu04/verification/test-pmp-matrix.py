#!/usr/bin/env python3
"""The PMP report must reject missing and misclassified finite-cell evidence."""
import importlib.util
from pathlib import Path
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("pmp_matrix", HERE / "report-pmp-matrix.py")
matrix = importlib.util.module_from_spec(spec)
spec.loader.exec_module(matrix)


def fixture() -> str:
    lines = []
    for mode in range(3):
        for permission in (0, 1, 3, 4, 5, 7):
            for lock in range(2):
                for origin in range(2):
                    for access in range(3):
                        for width in (1, 2, 4, 16):
                            for boundary in range(6):
                                if width == 1 and boundary in (1, 4):
                                    continue
                                count = 2 if mode in (1, 2) and boundary == 5 else 3
                                lines.append(f"CPU04_PMP_EDGE mode={mode} permission={permission} lock={lock} privilege={origin} access={access} bytes={width} boundary={boundary} hits={count} allowed=0")
    return "\n".join(lines + ["CPU04_PMP_MATRIX PASS cells=4752 edge_checks=13680 guards=4",
                              "PASS CPU04_UNIT checks=14138"])


def priority_fixture() -> str:
    lines = []
    for first in range(16):
        for count in range(1, 17-first):
            for lock in range(2):
                for origin in range(2):
                    for access in range(3):
                        for permission in range(2):
                            lines.append(f"CPU04_PMP_PRIORITY first={first} match_count={count} lock={lock} privilege={origin} access={access} permission={permission} hits=1")
    for mode in range(3):
        for entry in range(16):
            for lock in range(2):
                lines.append(f"CPU04_PMP_LOCKWRITE mode={mode} entry={entry} lock={lock} predecessor_checked={int(entry != 0)} hits=1")
    return "\n".join(lines + ["CPU04_PMP_PRIORITY_MATRIX PASS cells=3264",
                              "CPU04_PMP_LOCKWRITE_MATRIX PASS cells=96", "PASS CPU04_UNIT checks=18249"])


class PMPMatrixRejection(unittest.TestCase):
    def test_complete_finite_inventory_is_accepted(self):
        cells, allowed = matrix.parse_cells(fixture())
        self.assertEqual(len(cells), 4752)
        self.assertEqual(sum(cells.values()), 13680)
        self.assertEqual(set(cells), set(allowed))

    def test_missing_cell_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells("\n".join(fixture().splitlines()[1:]))

    def test_duplicate_cell_is_rejected(self):
        text = fixture()
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(text + "\n" + text.splitlines()[0])

    def test_missing_geometry_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture().replace("hits=3", "hits=2", 1))

    def test_impossible_single_byte_straddle_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture() + "\nCPU04_PMP_EDGE mode=0 permission=0 lock=0 privilege=0 access=0 bytes=1 boundary=1 hits=3 allowed=0")

    def test_impossible_permission_encoding_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture().replace("permission=0", "permission=2", 1))

    def test_permission_count_exceeding_hits_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture().replace("allowed=0", "allowed=4", 1))

    def test_old_baseline_without_new_matrix_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells("PASS CPU04_UNIT checks=454\n")

    def test_lost_guard_check_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture().replace("guards=4", "guards=3"))

    def test_duplicate_summary_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_cells(fixture() + "\nCPU04_PMP_MATRIX PASS cells=4752 edge_checks=13680 guards=4")

    def test_complete_priority_and_lock_product_is_accepted(self):
        self.assertEqual(len(matrix.parse_priority_cells(priority_fixture())), 3360)

    def test_missing_priority_cell_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_priority_cells("\n".join(priority_fixture().splitlines()[1:]))

    def test_duplicate_priority_cell_is_rejected(self):
        text = priority_fixture()
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_priority_cells(text + "\n" + text.splitlines()[0])

    def test_excess_match_count_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_priority_cells(priority_fixture().replace("first=15 match_count=1", "first=15 match_count=2", 1))

    def test_missing_lockwrite_cell_is_rejected(self):
        text = "\n".join(line for line in priority_fixture().splitlines()
                         if not line.startswith("CPU04_PMP_LOCKWRITE mode=0 entry=1 lock=1 "))
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_priority_cells(text)

    def test_missing_predecessor_check_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_priority_cells(priority_fixture().replace("predecessor_checked=1", "predecessor_checked=0", 1))

    def test_wrong_priority_summary_is_rejected(self):
        with self.assertRaises(matrix.EvidenceError):
            matrix.parse_priority_cells(priority_fixture().replace("cells=3264", "cells=3263"))


if __name__ == "__main__":
    unittest.main()

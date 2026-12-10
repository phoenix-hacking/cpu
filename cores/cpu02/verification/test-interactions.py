#!/usr/bin/env python3
"""Adversarial checks for CPU2's measured-cell acceptance boundary."""
from __future__ import annotations
import importlib.util
import itertools
from pathlib import Path
import unittest

path = Path(__file__).with_name("report-interactions.py")
spec = importlib.util.spec_from_file_location("cpu02_interactions", path)
report = importlib.util.module_from_spec(spec)
spec.loader.exec_module(report)


def fixture() -> str:
    lines = [f"COVER CPU02_DEPENDENCY distance={d} source={s} operation={o} alias={a} "
             f"pressure={p} forwarding=0 execute=1 retirement=1"
             for d, s, o, a, p in itertools.product(range(1, 5), range(2), range(10), range(3), range(2))]
    for phase in range(10):
        lines.append(f"COVER CPU02_RESET phase={phase} epoch=before zero_mask=fffffffe "
                     "dirty_mask=fffffffe occupied=11111 redirect=1 ipending=1 dpending=1")
        lines.append(f"COVER CPU02_RESET phase={phase} epoch=after zero_mask=fffffffe "
                     "dirty_mask=fffffffe retired=64")
    return "\n".join(lines) + "\n"


class AcceptanceTests(unittest.TestCase):
    def setUp(self):
        self.text = fixture()

    def test_complete_product(self):
        result = report.extract(self.text)
        self.assertEqual((len(result["dependency"]), len(result["reset"])), (480, 20))

    def test_missing_cell(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.split("\n", 1)[1])

    def test_duplicate_cell(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text + self.text.splitlines()[0] + "\n")

    def test_bad_cell_dimensions(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("distance=1", "distance=5", 1))

    def test_missing_actual_execution(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("execute=1", "execute=0", 1))

    def test_missing_actual_retirement(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("retirement=1", "retirement=0", 1))

    def test_invalid_forwarding_source(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("forwarding=0", "forwarding=3", 1))

    def test_reset_register_omission(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("zero_mask=fffffffe", "zero_mask=7ffffffe", 1))

    def test_reset_did_not_dirty_all_registers(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("dirty_mask=fffffffe", "dirty_mask=7ffffffe", 1))

    def test_missing_reset_epoch(self):
        with self.assertRaises(report.EvidenceError):
            report.extract("\n".join(self.text.splitlines()[:-1]))

    def test_duplicate_reset_epoch(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text + self.text.splitlines()[-1] + "\n")

    def test_empty_reset_stage(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("occupied=11111", "occupied=00000"))

    def test_reset_redirect_not_observed(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("redirect=1", "redirect=0"))

    def test_reset_pending_owner_missing(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("ipending=1", "ipending=0"))

    def test_reset_restart_incomplete(self):
        with self.assertRaises(report.EvidenceError):
            report.extract(self.text.replace("retired=64", "retired=63", 1))


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Fail-closed tests for the matrix evidence gate; fixtures are not DUT evidence."""
import copy
from contextlib import ExitStack
from itertools import product
import unittest
from unittest.mock import patch

import cpu05_07_matrix_report as report
from evidence import EvidenceError


def fixture(cpu):
    spec = report.MATRICES[cpu]
    values = {spec["field"]: report.prod(spec["axes"].values())}
    if cpu == 5:
        values.update(amo=1368, transactions=4815)
    elif cpu == 6:
        values["lrsc_retry_successes"] = 60
    else:
        values["pairing_checks"] = 381452
    rows = [{"name": n, "result": "pass", "observations": dict(values)} for n in spec["runs"]]
    if cpu == 7:
        for n in report.INHERITED_RUNS:
            rows.append({"name": n, "result": "pass", "observations": {
                "tests": 23, "case_mask": 8388607, "rounding_mask": 31,
                "fault_mask": 63, "trap_events": 23, "final_register_checks": 1472,
                "fp_events": 801, "compressed_events": 44, "atomic_events": 88,
                "final_cache_bytes": 10272,
            }})
        rows.append({"name": report.INHERITED_NEGATIVE, "result": "expected_failure",
                     "observations": {"expected_fatal": "CPU07_INHERITED_FINAL_CACHE", "fatal_records": 1}})
    return rows


class MatrixGateTests(unittest.TestCase):
    def observed_text(self, cpu):
        if cpu == 5:
            return "\n".join(f"CPU05_AMO_CELL op={o} lane={l} old={a} operand={b} miss={m}"
                             for o,l,a,b,m in product(range(9),range(3),range(5),range(5),range(2)))
        if cpu == 6:
            return "\n".join(f"CPU06_LRSC_CELL owner={h} lane={l} interference={c} retry=1"
                             for h,l,c in product(range(2),range(3),range(10)))
        return "\n".join(f"CPU07_PAIR_CELLS older={o} younger={y} checked={'f'*64}"
                         for o,y in product(range(32),range(32)))

    def test_actual_cell_identity_and_uniqueness_are_required(self):
        for cpu, count in ((5,1350),(6,60),(7,262144)):
            text = self.observed_text(cpu)
            self.assertEqual(report.parse_cells(cpu,text)["observed_cells"],count)
            lines = text.splitlines()
            for corrupt in ("\n".join(lines[1:]),text+"\n"+lines[0],text.replace("=0","=99",1)):
                with self.assertRaises(EvidenceError):
                    report.parse_cells(cpu,corrupt)

    def test_one_missing_packed_pairing_cell_is_rejected(self):
        text = self.observed_text(7).replace("f"*64,"f"*63+"e",1)
        with self.assertRaises(EvidenceError):
            report.parse_cells(7,text)

    def test_unobserved_and_malformed_matrices_are_rejected(self):
        for cpu in (5,6,7):
            with self.assertRaises(EvidenceError):
                report.parse_cells(cpu,"")
            with self.assertRaises(EvidenceError):
                report.parse_cells(cpu,self.observed_text(cpu)+"\n"+self.observed_text(cpu).splitlines()[0]+" extra")

    def test_declared_bounded_shapes(self):
        for cpu, cells in ((5, 1350), (6, 60), (7, 262144)):
            self.assertEqual(report.verify_observations(cpu, fixture(cpu))["defined_cells"], cells)

    def test_missing_or_duplicate_timing_run_rejected(self):
        rows = fixture(6)
        for corrupt in (rows[:-1], rows + [copy.deepcopy(rows[0])]):
            with self.assertRaises(EvidenceError):
                report.verify_observations(6, corrupt)

    def test_missing_underfilled_and_overfilled_cells_rejected(self):
        for cpu in (5, 6, 7):
            field = report.MATRICES[cpu]["field"]
            for change in (None, -1, 1):
                rows = fixture(cpu)
                if change is None:
                    del rows[0]["observations"][field]
                else:
                    rows[0]["observations"][field] += change
                with self.assertRaises(EvidenceError):
                    report.verify_observations(cpu, rows)

    def test_passing_cell_count_does_not_substitute_for_executed_work(self):
        for cpu, key in ((5, "amo"), (5, "transactions"), (6, "lrsc_retry_successes"), (7, "pairing_checks")):
            rows = fixture(cpu)
            rows[0]["observations"][key] = 0
            with self.assertRaises(EvidenceError):
                report.verify_observations(cpu, rows)

    def test_truncated_inherited_profiles_and_final_checks_rejected(self):
        for key in ("case_mask", "rounding_mask", "fault_mask", "trap_events", "final_register_checks",
                    "fp_events", "compressed_events", "atomic_events", "final_cache_bytes"):
            rows = fixture(7)
            rows[1]["observations"][key] = 0
            with self.assertRaises(EvidenceError):
                report.verify_observations(7, rows)

    def test_negative_requires_exact_fatal_and_never_positive_credit(self):
        for field, value in (("expected_fatal", "CPU07_INHERITED_MUTATION_MISSED"), ("fatal_records", 2)):
            rows = fixture(7)
            rows[-1]["observations"][field] = value
            with self.assertRaises(EvidenceError):
                report.verify_observations(7, rows)
        rows = fixture(7)
        rows[-1]["result"] = "pass"
        with self.assertRaises(EvidenceError):
            report.verify_observations(7, rows)

    def extraction_fixture(self, stack):
        manifest = {"cpu": 5, "tiers": {"l2": {"binary": "cpu05_l2_unit_tb"}},
                    "runs": [{"name": "l2", "tier": "l2", "args": []}]}
        binary = report.ROOT / "build/cpu05/l2/cpu05_l2_unit_tb"
        command = [str(binary)]
        provenance = {"command": command, "result": "pass", "binary_sha256": "b" * 64,
                      "build_fingerprint": "c" * 64}
        stack.enter_context(patch.object(report.advanced, "read_manifest", return_value=manifest))
        stack.enter_context(patch.object(report.advanced, "binary_path", return_value=binary))
        stack.enter_context(patch.object(report.advanced, "run_command", return_value=(command, None)))
        stack.enter_context(patch.object(report.advanced, "validate_log", return_value=fixture(5)[0]["observations"]))
        stack.enter_context(patch.object(report, "check_build", return_value={"inputs": {"source_hashes": {}}}))
        stack.enter_context(patch.object(report, "digest", return_value="d" * 64))
        stack.enter_context(patch.object(report.Path, "read_text", return_value="synthetic gate fixture"))
        validator = stack.enter_context(patch.object(report, "validate_run", return_value=provenance))
        return provenance, validator

    def test_exact_command_and_result_gate(self):
        for key, value in (("command", ["a-different-binary"]), ("result", "expected_failure")):
            with ExitStack() as stack:
                provenance, validator = self.extraction_fixture(stack)
                provenance[key] = value
                with self.assertRaises(EvidenceError):
                    report.extract(5)
                self.assertEqual(validator.call_count, 1)

    def test_stale_source_provenance_cannot_be_bypassed(self):
        with ExitStack() as stack:
            _, validator = self.extraction_fixture(stack)
            validator.side_effect = EvidenceError("source snapshot changed")
            with self.assertRaisesRegex(EvidenceError, "source snapshot changed"):
                report.extract(5)


if __name__ == "__main__":
    unittest.main()

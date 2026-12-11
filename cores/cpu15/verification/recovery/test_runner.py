#!/usr/bin/env python3
"""Focused controls for the new native-log envelope; these earn no RTL credit."""
import importlib.util
from pathlib import Path
import sys
import unittest

spec = importlib.util.spec_from_file_location("cpu15_recovery_tested_runner", Path(__file__).with_name("run.py"))
runner = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = runner
spec.loader.exec_module(runner)

CONFIG = {"begin": "CPU15_RECOVERY_BEGIN", "pass": "CPU15_RECOVERY_PASS", "begin_fields": {"width": 6},
          "metrics": ["seed", "checks", "cases", "coverage_hit", "coverage_defined"],
          "exact": {"cases": 5, "coverage_defined": 8}, "minimum": {"checks": 10},
          "checker_sources": ["fixture.sv"]}
RUN = {"name": "fixture", "build": "fixture", "seed": 42}
BEGIN = "CPU15_RECOVERY_BEGIN seed=42 width=6\n"
PASS = "CPU15_RECOVERY_PASS seed=42 checks=12 cases=5 coverage_hit=8 coverage_defined=8\n"
FATAL = "[93] %Fatal: fixture.sv:17: Assertion failed in fixture.check: CPU15_RECOVERY_EXPECTED detail\n"
STOP = "%Error: fixture.sv:17: Verilog $stop\nAborting...\n"

class NativeEnvelopeTests(unittest.TestCase):
    def reject(self, text, negative=False):
        row = {**RUN, "fatal_id": "CPU15_RECOVERY_EXPECTED"} if negative else RUN
        with self.assertRaises(ValueError):
            runner.outcome(text, row, CONFIG)

    def test_valid_positive(self):
        self.assertEqual(runner.outcome(BEGIN + PASS, RUN, CONFIG)["checks"], 12)

    def test_valid_native_negative(self):
        result = runner.outcome(BEGIN + FATAL + STOP, {**RUN, "fatal_id": "CPU15_RECOVERY_EXPECTED"}, CONFIG)
        self.assertEqual(result["checker_line"], 17)

    def test_noop_production_mutation(self):
        source = "cores/cpu15/rtl/runahead_integrated/cpu15_runahead_guard.sv"
        expression = "assign new_response=response_slot<0&&accepted&&rsp_i.id==next_tag_q[15:0];"
        manifest = {"builds": {"healthy": {"sources": [source]}, "mutant": {
            "base": "healthy", "mutation": {"source": source, "old": expression, "new": expression}}}}
        with self.assertRaisesRegex(ValueError, "Mutation is a no-op"):
            runner.build_sources(manifest, "mutant")

    def test_duplicate_begin(self): self.reject(BEGIN + BEGIN + PASS)
    def test_wrong_begin_seed(self): self.reject(BEGIN.replace("42", "1") + PASS)
    def test_wrong_completion_seed(self): self.reject(BEGIN + PASS.replace("42", "1"))
    def test_wrong_width(self): self.reject(BEGIN.replace("width=6", "width=4") + PASS)
    def test_missing_pass(self): self.reject(BEGIN)
    def test_duplicate_pass(self): self.reject(BEGIN + PASS + PASS)
    def test_missing_metric(self): self.reject(BEGIN + PASS.replace(" checks=12", ""))
    def test_duplicate_metric(self): self.reject(BEGIN + PASS.rstrip() + " checks=12\n")
    def test_extra_metric(self): self.reject(BEGIN + PASS.rstrip() + " made_up=99\n")
    def test_vacuous_checks(self): self.reject(BEGIN + PASS.replace("checks=12", "checks=0"))
    def test_wrong_case_count(self): self.reject(BEGIN + PASS.replace("cases=5", "cases=4"))
    def test_unhit_observation(self): self.reject(BEGIN + PASS.replace("coverage_hit=8", "coverage_hit=7"))
    def test_completion_before_begin(self): self.reject(PASS + BEGIN)
    def test_unexpected_warning(self): self.reject(BEGIN + "%Warning: something\n" + PASS)
    def test_positive_with_native_failure(self): self.reject(BEGIN + FATAL + STOP + PASS)
    def test_negative_with_pass(self): self.reject(BEGIN + FATAL + STOP + PASS, True)
    def test_wrong_negative(self): self.reject(BEGIN + FATAL.replace("EXPECTED", "UNRELATED") + STOP, True)
    def test_bare_checker_string(self): self.reject(BEGIN + "CPU15_RECOVERY_EXPECTED\n", True)
    def test_wrong_checker_source(self): self.reject(BEGIN + FATAL.replace("fixture.sv", "production.sv") + STOP, True)
    def test_multiple_native_failures(self): self.reject(BEGIN + FATAL + FATAL + STOP, True)
    def test_secondary_unrelated_failure(self):
        self.reject(BEGIN + FATAL + STOP + "%Error: unrelated.sv:90: failure\n", True)
    def test_wrong_stop_location(self): self.reject(BEGIN + FATAL + STOP.replace(":17:", ":18:"), True)
    def test_runtime_fault(self): self.reject(BEGIN + FATAL + STOP + "Segmentation fault\n", True)
    def test_negative_before_begin(self): self.reject(FATAL + BEGIN + STOP, True)

if __name__ == "__main__":
    unittest.main(verbosity=2)

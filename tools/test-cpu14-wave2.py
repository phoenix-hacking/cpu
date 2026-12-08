#!/usr/bin/env python3
"""Exercise CPU14 wave-two acceptance gates using disposable metadata fixtures.

No compiler, simulator, CPU, or architectural model executes here. The actual
driver's parsers, input hashes, build-cache validator, and report validator read
temporary files. Fixture receipts are deliberately synthetic and never enter
the repository's hardware evidence directory.
"""
from __future__ import annotations

from contextlib import ExitStack, redirect_stdout
import copy
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


DRIVER_PATH = Path(__file__).with_name("cpu14-wave2.py")
SPEC = importlib.util.spec_from_file_location("cpu14_wave2_under_test", DRIVER_PATH)
wave = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(wave)

REJECTIONS = (wave.Failure, OSError, ValueError, KeyError)


def positive(seed=17):
    return f"CPU14_FIXTURE_PASS seed={seed} width=6 events=8 checks=2\n"


def negative(checker="CPU14_FIXTURE_CORRUPTION"):
    # Pinned Verilator 5.054 reports the checker on %Fatal and the stop on
    # %Error. An unrelated mention of the expected ID is not a fatal outcome.
    return (f"[10] %Fatal: fixture.sv:2: Assertion failed in TOP.fixture: {checker}\n"
            "%Error: fixture.sv:2: Verilog $stop\nAborting...\n")


class CompletionProtocol(unittest.TestCase):
    def setUp(self):
        self.tier = {"marker": "CPU14_FIXTURE_PASS",
                     "exact": {"width": 6, "events": 8}, "minimum": {"checks": 2}}
        self.run = {"name": "fixture-seed-17", "tier": "fixture", "seed": 17}
        self.reject = dict(self.run, fatal_id="CPU14_FIXTURE_CORRUPTION")

    def test_valid_positive_fields_are_returned(self):
        self.assertEqual(wave.observations(positive(), self.run, self.tier),
                         {"seed": 17, "width": 6, "events": 8, "checks": 2})

    def test_missing_and_duplicate_positive_markers_are_rejected(self):
        for text in ("", "unrelated output\n", "CPU14_FIXTURE_PASS\n",
                     positive() + positive(), positive() + "CPU14_FIXTURE_PASS\n"):
            with self.subTest(text=text), self.assertRaises(REJECTIONS):
                wave.observations(text, self.run, self.tier)

    def test_malformed_fields_are_rejected(self):
        for tail in ("broken", "=9", "events=8", "other=", "other=8=2",
                     "other=not-a-number"):
            text = positive().strip() + " " + tail + "\n"
            with self.subTest(tail=tail), self.assertRaises(REJECTIONS):
                wave.observations(text, self.run, self.tier)

    def test_wrong_counts_missing_fields_and_wrong_seed_are_rejected(self):
        for text in (positive(42), positive().replace("events=8", "events=7"),
                     positive().replace("width=6", "width=4"),
                     positive().replace("checks=2", "checks=0"),
                     positive().replace("events=8 ", ""),
                     positive().replace("checks=2", "")):
            with self.subTest(text=text), self.assertRaises(REJECTIONS):
                wave.observations(text, self.run, self.tier)

    def test_fatal_output_cannot_accompany_positive_completion(self):
        for diagnostic in (negative(), negative().splitlines()[0] + "\n"):
            with self.subTest(diagnostic=diagnostic), self.assertRaises(REJECTIONS):
                wave.observations(positive() + diagnostic, self.run, self.tier)

    def test_one_exact_checker_rejection_is_accepted(self):
        self.assertEqual(wave.observations(negative(), self.reject, self.tier), {})

    def test_positive_markers_cannot_accompany_checker_rejection(self):
        for marker in (positive(), "CPU14_FIXTURE_PASS\n",
                       "CPU14_OTHER_PASS seed=17\n"):
            with self.subTest(marker=marker), self.assertRaises(REJECTIONS):
                wave.observations(negative() + marker, self.reject, self.tier)

    def test_wrong_missing_or_multiple_fatals_are_rejected(self):
        texts = ["", negative("CPU14_OTHER_FAILURE"), negative() + negative(),
                 negative() + "[11] %Fatal: other.sv:3: CPU14_OTHER_FAILURE\n",
                 "CPU14_FIXTURE_CORRUPTION diagnostic only\n" + negative("CPU14_OTHER_FAILURE"),
                 "CPU14_FIXTURE_CORRUPTION diagnostic only\n%Error: unrelated failure\n"]
        for text in texts:
            with self.subTest(text=text), self.assertRaises(REJECTIONS):
                wave.observations(text, self.reject, self.tier)


class MetadataFixture(unittest.TestCase):
    """Real validation helpers, fake files; no mocked acceptance decisions."""

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="cpu14-wave2-metadata-test-")
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name).resolve()
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        paths = {"ROOT": self.root, "BUILD": self.root / "build/cpu14-wave2",
                 "MANIFEST": self.root / "cores/cpu14/verification/wave2-sources.json",
                 "EVIDENCE": self.root / "cores/cpu14/verification/evidence/wave2.json",
                 "DRIVER": self.root / "tools/cpu14-wave2.py"}
        for name, value in paths.items():
            self.stack.enter_context(patch.object(wave, name, value))
        # An accidental process boundary must fail instead of running hardware.
        self.stack.enter_context(patch.object(wave.subprocess, "Popen",
                                 side_effect=AssertionError("metadata fixture cannot launch a process")))
        self.stack.enter_context(patch.object(wave.subprocess, "check_output",
                                 side_effect=AssertionError("metadata fixture cannot query tools")))
        self.stack.enter_context(redirect_stdout(io.StringIO()))
        self.put(wave.DRIVER, "# Synthetic source identity; no executable hardware evidence.\n")
        self.put(self.root / "design.sv", "// disposable design input\n")
        self.put(self.root / "checker.sv", "// disposable checker input\n")
        self.put(self.root / "contract.md", "Metadata fixture only.\n")
        self.data = {
            "schema_version": 1, "cpu": 14, "wave": 2,
            "evidence_inputs": ["contract.md"], "wave_milestones": ["fixture-only"],
            "tiers": {"fixture": {"group": "backend", "top": "fixture_tb",
                "parameters": {"WIDTH": 6, "ENTRIES": 16},
                "sources": ["design.sv", "checker.sv"],
                "marker": "CPU14_FIXTURE_PASS", "exact": {"width": 6, "events": 8},
                "minimum": {"checks": 2}}},
            "lint": [
                {"name": "core6", "top": "fixture_core", "parameters": {"WIDTH": 6},
                 "sources": ["design.sv", "checker.sv"]},
                {"name": "core4", "top": "fixture_core", "parameters": {"WIDTH": 4},
                 "sources": ["design.sv", "checker.sv"]}],
            "runs": [
                {"name": "fixture-seed-17", "tier": "fixture", "seed": 17},
                {"name": "fixture-seed-42", "tier": "fixture", "seed": 42},
                {"name": "fixture-negative", "tier": "fixture", "seed": 17,
                 "arguments": ["+MUTATE_FIXTURE=1"], "fatal_id": "CPU14_FIXTURE_CORRUPTION"}]}
        wave.write_json(wave.MANIFEST, self.data)
        self.tool = {"path": str(self.root / "tools/verilator"),
                     "version": "Verilator 5.054 metadata-fixture",
                     "sha256": "1" * 64, "verilator_bin_sha256": "2" * 64,
                     "cxx": str(self.root / "tools/cxx"), "cxx_sha256": "3" * 64,
                     "cxx_version": "metadata-fixture-cxx"}
        self.binary, self.receipt = wave.build_paths("fixture")
        self.put(self.binary, "This is not a simulator. Never execute this fixture.\n")
        tier = self.data["tiers"]["fixture"]
        generated = str(self.root / "cpu14-wave2-fixture-generated")
        generation = [self.tool["path"], *wave.PROFILE["generation"],
            *[f"-G{k}={v}" for k, v in tier["parameters"].items()], *tier["sources"],
            "--top-module", tier["top"], "--Mdir", generated, "-o", "fixture"]
        link = ["make", "-C", generated, "-f", "Vfixture_tb.mk", "-j", "1", *wave.PROFILE["link"]]
        steps = [self.execution(generation, wave.BUILD / "builds/fixture-generate.log", "fixture generation\n"),
                 self.execution(link, wave.BUILD / "builds/fixture-link.log", "fixture native link\n")]
        inputs = wave.build_inputs(tier, self.tool)
        self.built = {"status": "pass", "tier": "fixture", "inputs": inputs,
            "fingerprint": wave.fingerprint(inputs), "binary": wave.relative(self.binary),
            "binary_sha256": wave.sha(self.binary), "steps": steps}
        wave.write_json(self.receipt, self.built)
        hashes = wave.source_hashes(self.data)
        lint_runs = []
        for spec in self.data["lint"]:
            command = [self.tool["path"], "--lint-only", "--assert", "-Wall",
                *[f"-G{k}={v}" for k, v in spec["parameters"].items()],
                "--top-module", spec["top"], *spec["sources"]]
            lint_runs.append(self.execution(command, wave.BUILD / "lint" / (spec["name"] + ".log"),
                                            "fixture strict lint\n"))
        self.lint = wave.BUILD / "lint.json"
        wave.write_json(self.lint, {"status": "pass", "tool": self.tool,
                                   "source_hashes": hashes, "runs": lint_runs})
        self.sidecars = {}
        for spec in self.data["runs"]:
            command = [str(self.binary), "+SEED=" + str(spec["seed"]), *spec.get("arguments", [])]
            log = wave.BUILD / "results" / (spec["name"] + ".log")
            text = negative() if spec.get("fatal_id") else positive(spec["seed"])
            row = self.execution(command, log, text, code=-6 if spec.get("fatal_id") else 0)
            row.update(name=spec["name"], tier=spec["tier"], seed=spec["seed"], source_hashes=hashes,
                build_fingerprint=self.built["fingerprint"], binary_sha256=self.built["binary_sha256"],
                status="expected_failure" if spec.get("fatal_id") else "pass",
                observations={} if spec.get("fatal_id") else
                    {"seed": spec["seed"], "width": 6, "events": 8, "checks": 2})
            self.sidecars[spec["name"]] = log.with_suffix(".run.json")
            wave.write_json(log.with_suffix(".run.json"), row)

    @staticmethod
    def put(path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def execution(self, command, log, text, code=0):
        self.put(log, text)
        return {"command": command, "started_at": "2026-01-01T00:00:00+00:00",
                "finished_at": "2026-01-01T00:00:01+00:00", "elapsed_seconds": 1.0,
                "exit_code": code, "timed_out": False, "log": wave.relative(log),
                "log_sha256": wave.sha(log)}

    @staticmethod
    def change(path, function):
        data = json.loads(path.read_text())
        function(data)
        wave.write_json(path, data)

    def check_report(self):
        return wave.report(self.data, self.tool, False)

    def check_build(self):
        return wave.checked_build(self.data, "fixture", self.tool)

    def assert_rejected(self, function):
        with self.assertRaises(REJECTIONS):
            function()

    def test_complete_disposable_fixture_is_accepted_without_graduation(self):
        self.assertEqual(wave.read_manifest(), self.data)
        self.assertEqual(self.check_build()[0], self.binary)
        result = self.check_report()
        self.assertEqual((result["positive_runs"], result["checker_negatives"]), (2, 1))
        self.assertEqual(result["verification_closure"], "not_claimed")
        self.assertEqual(result["stage_graduation"], "open")
        self.assertEqual(result["implementation_waves"], 3)
        self.assertFalse(wave.EVIDENCE.exists())

    def test_changed_build_fingerprint_is_rejected(self):
        self.change(self.receipt, lambda row: row.update(fingerprint="0" * 64))
        self.assert_rejected(self.check_build)

    def test_changed_binary_is_rejected(self):
        self.put(self.binary, "different nonexecutable fixture\n")
        self.assert_rejected(self.check_build)

    def test_changed_compiler_log_is_rejected(self):
        self.put(wave.local(self.built["steps"][0]["log"]), "changed generation output\n")
        self.assert_rejected(self.check_build)

    def test_changed_source_or_order_is_rejected(self):
        self.data["tiers"]["fixture"]["sources"].reverse()
        self.assert_rejected(self.check_build)
        self.data["tiers"]["fixture"]["sources"].reverse()
        self.put(self.root / "design.sv", "// changed source\n")
        self.assert_rejected(self.check_build)

    def test_changed_tool_identity_is_rejected(self):
        self.tool["verilator_bin_sha256"] = "9" * 64
        self.assert_rejected(self.check_build)

    def test_build_requires_exactly_two_ordered_compiler_steps(self):
        for steps in ([], self.built["steps"][:1], self.built["steps"] * 2,
                      list(reversed(self.built["steps"]))):
            with self.subTest(steps=len(steps)):
                changed = copy.deepcopy(self.built)
                changed["steps"] = steps
                wave.write_json(self.receipt, changed)
                self.assert_rejected(self.check_build)

    def test_changed_generation_or_link_command_is_rejected(self):
        for index, extra in ((0, "--no-assert"), (1, "CXX=unexpected-compiler")):
            with self.subTest(step=index):
                changed = copy.deepcopy(self.built)
                changed["steps"][index]["command"].append(extra)
                wave.write_json(self.receipt, changed)
                self.assert_rejected(self.check_build)

    def test_mismatched_temporary_build_directory_is_rejected(self):
        changed = copy.deepcopy(self.built)
        command = changed["steps"][1]["command"]
        command[command.index("-C") + 1] = str(self.root / "another-generated-directory")
        wave.write_json(self.receipt, changed)
        self.assert_rejected(self.check_build)

    def test_invalid_native_job_count_is_rejected(self):
        for jobs in ("0", "-1", "many"):
            with self.subTest(jobs=jobs):
                changed = copy.deepcopy(self.built)
                command = changed["steps"][1]["command"]
                command[command.index("-j") + 1] = jobs
                wave.write_json(self.receipt, changed)
                self.assert_rejected(self.check_build)

    def test_changed_build_log_identity_is_rejected(self):
        self.put(wave.BUILD / "builds/unrelated.log", "fixture generation\n")
        self.change(self.receipt, lambda row: row["steps"][0].update(log="build/cpu14/builds/unrelated.log"))
        self.assert_rejected(self.check_build)

    def test_changed_run_log_bytes_are_rejected(self):
        path = wave.BUILD / "results/fixture-seed-17.log"
        self.put(path, positive() + "added diagnostic\n")
        self.assert_rejected(self.check_report)

    def test_rehashed_wrong_counts_still_fail_the_real_parser(self):
        log = wave.BUILD / "results/fixture-seed-17.log"
        self.put(log, positive().replace("events=8", "events=7"))
        self.change(self.sidecars["fixture-seed-17"], lambda row: row.update(log_sha256=wave.sha(log)))
        self.assert_rejected(self.check_report)

    def test_changed_evidence_source_identity_is_rejected(self):
        for path in (wave.DRIVER, wave.MANIFEST, self.root / "contract.md"):
            original = path.read_text()
            with self.subTest(path=path.name):
                self.put(path, original + "\n")
                self.assert_rejected(self.check_report)
            self.put(path, original)

    def test_changed_run_command_build_fingerprint_or_binary_hash_is_rejected(self):
        path = self.sidecars["fixture-seed-17"]
        original = json.loads(path.read_text())
        for key, value in (("command", [str(self.binary), "+SEED=42"]),
                           ("build_fingerprint", "0" * 64), ("binary_sha256", "0" * 64)):
            with self.subTest(key=key):
                changed = copy.deepcopy(original)
                changed[key] = value
                wave.write_json(path, changed)
                self.assert_rejected(self.check_report)

    def test_changed_run_tier_seed_or_log_path_is_rejected(self):
        path = self.sidecars["fixture-seed-17"]
        original = json.loads(path.read_text())
        for key, value in (("tier", "wrong-tier"), ("seed", 42), ("log", "wrong.log")):
            with self.subTest(key=key):
                changed = copy.deepcopy(original)
                changed[key] = value
                wave.write_json(path, changed)
                self.assert_rejected(self.check_report)

    def test_recorded_observations_are_revalidated(self):
        self.change(self.sidecars["fixture-seed-17"], lambda row: row["observations"].update(events=9))
        self.assert_rejected(self.check_report)

    def test_negative_success_exit_or_timeout_is_rejected(self):
        path = self.sidecars["fixture-negative"]
        original = json.loads(path.read_text())
        for key, value in (("exit_code", 0), ("timed_out", True), ("status", "pass")):
            with self.subTest(key=key):
                changed = copy.deepcopy(original)
                changed[key] = value
                wave.write_json(path, changed)
                self.assert_rejected(self.check_report)

    def test_changed_lint_command_is_rejected(self):
        self.change(self.lint, lambda row: row["runs"][0]["command"].append("-Wno-WIDTH"))
        self.assert_rejected(self.check_report)

    def test_duplicated_lint_row_cannot_cover_a_missing_profile(self):
        self.change(self.lint, lambda row: row["runs"].__setitem__(1, copy.deepcopy(row["runs"][0])))
        self.assert_rejected(self.check_report)

    def test_changed_lint_log_is_rejected(self):
        self.put(wave.BUILD / "lint/core6.log", "changed lint diagnostic\n")
        self.assert_rejected(self.check_report)

    def test_missing_or_extra_run_sidecar_is_rejected(self):
        extra = wave.BUILD / "results/undeclared.run.json"
        wave.write_json(extra, {})
        self.assert_rejected(self.check_report)
        extra.unlink()
        self.sidecars["fixture-seed-42"].unlink()
        self.assert_rejected(self.check_report)

    def test_source_paths_cannot_escape_the_fixture_root(self):
        for path in (str(self.root / "design.sv"), "../outside.sv"):
            with self.subTest(path=path), self.assertRaises(REJECTIONS):
                wave.local(path)


if __name__ == "__main__":
    unittest.main(verbosity=2)

#!/usr/bin/env python3
"""Corrupt copies of actual qualified artifacts; these controls earn no RTL credit."""
from __future__ import annotations
import gzip
import importlib.util
import json
from pathlib import Path
import re
import sys
import tempfile
import unittest
import zipfile

spec = importlib.util.spec_from_file_location("cpu15_recovery_archive_runner", Path(__file__).with_name("run.py"))
runner = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = runner
spec.loader.exec_module(runner)


class ActualArchiveControls(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.manifest = runner.manifest()
        runner.validate(cls.manifest)
        cls.certificate = runner.read(runner.CERTIFICATE)
        negative = next(row for row in cls.manifest["runs"] if row.get("fatal_id"))
        cls.negative_run, cls.negative_build, cls.negative_checker = negative["name"], negative["build"], negative["fatal_id"]
        with zipfile.ZipFile(runner.ARCHIVE) as archive:
            cls.members = {name: archive.read(name) for name in archive.namelist()}

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="cpu15-recovery-control-")
        self.root = Path(self.directory.name)
        for name, data in self.members.items():
            target = runner.safe(name, self.root)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)

    def tearDown(self):
        self.directory.cleanup()

    def path(self, relative):
        return runner.safe(relative, self.root)

    def receipt(self, name):
        path = self.path("build/cpu15-recovery/receipts/" + name + ".json")
        return path, runner.read(path)

    def rewrite_log(self, name, transform):
        path, receipt = self.receipt(name)
        log = self.path(receipt["execution"]["log"])
        log.write_text(transform(log.read_text()))
        receipt["execution"]["log_sha256"] = runner.sha(log)
        runner.save(path, receipt)

    def rewrite_coverage(self, name, transform):
        path, receipt = self.receipt(name)
        target = self.path(receipt["coverage"]["path"])
        raw = transform(gzip.decompress(target.read_bytes()), receipt)
        target.write_bytes(gzip.compress(raw, compresslevel=9, mtime=0))
        config = runner.configuration(self.manifest, receipt["run"]["build"])
        # Construct a self-consistent *claim* even when an illegal bin was hit.
        # The collector must derive and reject the actual database independently.
        skeleton, values = runner.prior.cov.factor(raw)
        index = runner.prior.cov.functional_index(skeleton, set(config["coverage_sources"]), Path(receipt["workspace"]))
        receipt["coverage"] = {
            "raw_sha256": runner.digest(raw), "raw_bytes": len(raw), "counters": len(values),
            "skeleton_sha256": runner.digest(skeleton), "skeleton_bytes": len(skeleton),
            "zero_counters": sum(value == 0 for value in values),
            "functional": {kind: {key: values[i] for key, i in rows.items()} for kind, rows in index.items()},
            "path": receipt["coverage"]["path"], "sha256": runner.sha(target)}
        runner.save(path, receipt)

    def reject(self, reason):
        with self.assertRaisesRegex(ValueError, reason):
            runner.collect(self.manifest, self.root)

    def test_missing_native_execution(self):
        self.receipt("reset-matrix-seed-1")[0].unlink()
        self.reject("Missing or extra receipts")

    def test_extra_native_execution(self):
        self.path("build/cpu15-recovery/receipts/undeclared.json").write_text("{}")
        self.reject("Missing or extra receipts")

    def test_rehashed_log_from_wrong_seed(self):
        self.rewrite_log("reset-matrix-seed-1", lambda text: text.replace("CPU15_RECOVERY_BEGIN seed=1 ", "CPU15_RECOVERY_BEGIN seed=2 "))
        self.reject("Wrong or duplicate execution identity")

    def test_rehashed_positive_with_zero_checks(self):
        self.rewrite_log("reset-matrix-seed-1", lambda text: re.sub(r"checks=[0-9]+", "checks=0", text))
        self.reject("Vacuous execution")

    def test_rehashed_negative_with_wrong_checker(self):
        self.rewrite_log(self.negative_run, lambda text: text.replace(self.negative_checker, "CPU15_RECOVERY_UNRELATED"))
        self.reject("Missing or ambiguous exact independent checker")

    def test_rehashed_negative_with_positive_marker(self):
        self.rewrite_log(self.negative_run, lambda text: text + "CPU15_RECOVERY_PASS seed=1\n")
        self.reject("Negative execution printed a positive completion")

    def test_negative_cannot_earn_functional_coverage(self):
        path, receipt = self.receipt(self.negative_run)
        receipt["coverage"] = self.receipt("reset-matrix-seed-1")[1]["coverage"]
        runner.save(path, receipt)
        self.reject("Negative execution earned functional coverage")

    def test_negative_requires_nonzero_exit(self):
        path, receipt = self.receipt(self.negative_run)
        receipt["execution"]["exit_code"] = 0
        runner.save(path, receipt)
        self.reject("Changed native invocation/result")

    def test_changed_build_parameter(self):
        path = self.path("build/cpu15-recovery/builds/reset-matrix.json")
        receipt = runner.read(path)
        receipt["identity"]["configuration"]["parameters"]["WIDTH"] = 4
        runner.save(path, receipt)
        self.reject("Changed build configuration")

    def test_consistently_rewritten_build_without_assertions(self):
        path = self.path("build/cpu15-recovery/builds/reset-matrix.json")
        receipt = runner.read(path)
        receipt["identity"]["generate"].remove("--assert")
        receipt["generate"]["command"].remove("--assert")
        runner.save(path, receipt)
        self.reject("Changed build configuration")

    def test_changed_real_mutation_bytes(self):
        path = self.path("build/cpu15-recovery/builds/" + self.negative_build + ".json")
        receipt = runner.read(path)
        mutation = receipt["identity"]["mutation"]
        target = self.path(mutation["variant"])
        target.write_bytes(runner.safe(mutation["source"]).read_bytes())
        receipt["identity"]["sources"][mutation["variant"]] = runner.sha(target)
        receipt["identity"]["mutation"]["variant_sha256"] = runner.sha(target)
        runner.save(path, receipt)
        self.reject("Altered real RTL mutant")

    def test_missing_strict_lint_configuration(self):
        path = self.path("build/cpu15-recovery/lint.json")
        receipt = runner.read(path)
        receipt["rows"].pop()
        runner.save(path, receipt)
        self.reject("Stale or incomplete lint")

    def test_rehashed_zero_ordinary_bin_across_both_seeds(self):
        def remove_hit(raw, receipt):
            skeleton, values = runner.prior.cov.factor(raw)
            config = runner.configuration(self.manifest, receipt["run"]["build"])
            index = runner.prior.cov.functional_index(skeleton, set(config["coverage_sources"]), Path(receipt["workspace"]))
            values[next(iter(index["ordinary"].values()))] = 0
            return runner.prior.cov.reconstruct(skeleton, values)
        for seed in (1, 42):
            self.rewrite_coverage("reset-matrix-seed-" + str(seed), remove_hit)
        self.reject("Unclosed or illegal native functional coverage")

    def test_rehashed_illegal_bin_hit(self):
        def hit_illegal(raw, receipt):
            skeleton, values = runner.prior.cov.factor(raw)
            config = runner.configuration(self.manifest, receipt["run"]["build"])
            index = runner.prior.cov.functional_index(skeleton, set(config["coverage_sources"]), Path(receipt["workspace"]))
            values[next(iter(index["illegal"].values()))] = 1
            return runner.prior.cov.reconstruct(skeleton, values)
        self.rewrite_coverage("reset-matrix-seed-1", hit_illegal)
        self.reject("positive native database hit illegal bin")

    def test_rehashed_coverage_from_another_program(self):
        with zipfile.ZipFile(runner.previous.ARCHIVE) as archive:
            raw = archive.read("build/cpu15-wave3/coverage/core-6-seed-1.dat.gz")
        path, receipt = self.receipt("reset-matrix-seed-1")
        target = self.path(receipt["coverage"]["path"])
        target.write_bytes(raw)
        receipt["coverage"]["sha256"] = runner.sha(target)
        runner.save(path, receipt)
        self.reject("no native functional bins")

    def test_rehashed_same_binary_changed_counter_inventory(self):
        # Keep all functional identities intact but alter another native-key
        # field in just one seed. The same compiled binary cannot do that.
        self.rewrite_coverage("reset-matrix-seed-1", lambda raw, _receipt: raw.replace(b"\x01page\x02v_covergroup/", b"\x01page\x02changed_covergroup/", 1))
        self.reject("Same binary changed its counter inventory")

    def test_rehashed_both_seeds_wrong_functional_identity(self):
        def rename_functional_bin(raw, receipt):
            identity = sorted(receipt["coverage"]["functional"]["ordinary"])[0].split("::", 1)[1].encode()
            old = b"\x01h\x02" + identity
            self.assertIn(old, raw)
            return raw.replace(old, b"\x01h\x02undeclared." + identity, 1)
        for seed in (1, 42):
            self.rewrite_coverage("reset-matrix-seed-" + str(seed), rename_functional_bin)
        self.reject("Changed native functional-bin identities")

    def test_changed_preserved_archive_binding(self):
        claim = json.loads(json.dumps(self.certificate))
        claim["previous_qualification"]["outputs"][runner.rel(runner.previous.ARCHIVE)]["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "Previous qualification companions changed"):
            runner.check_previous_companions(claim)

    def test_changed_preserved_source_binding(self):
        claim = json.loads(json.dumps(self.certificate))
        key = next(iter(claim["previous_qualification"]["source_hashes"]))
        claim["previous_qualification"]["source_hashes"][key] = "0" * 64
        with self.assertRaisesRegex(ValueError, "Previous qualification companions changed"):
            runner.check_previous_companions(claim)

    def test_source_cohort_does_not_mix_revisions(self):
        path, receipt = self.receipt("reset-matrix-seed-1")
        key = "cores/cpu15/rtl/runahead_integrated/cpu15_runahead_core.sv"
        receipt["source_hashes"][key] = "0" * 64
        runner.save(path, receipt)
        self.reject("Changed run identity/source")


    def test_rehashed_missing_recovery_profile(self):
        self.rewrite_log("reset-matrix-seed-1", lambda text: re.sub(
            r"^CPU15_RECOVERY_CASE profile=0 .*\n", "", text, flags=re.MULTILINE))
        self.reject("Missing or extra recovery case record")

    def test_rehashed_wrong_recovery_state(self):
        self.rewrite_log("reset-matrix-seed-1", lambda text: text.replace(
            "CPU15_RECOVERY_CASE profile=0 target_state=1", "CPU15_RECOVERY_CASE profile=0 target_state=2"))
        self.reject("Changed recovery profile or state observation")

    def test_rehashed_case_totals_disagree(self):
        self.rewrite_log("reset-matrix-seed-1", lambda text: re.sub(
            r"(CPU15_RECOVERY_CASE profile=0 .*?checks=)([0-9]+)",
            lambda match: match.group(1) + str(int(match.group(2)) + 1), text))
        self.reject("Recovery case totals disagree")


if __name__ == "__main__":
    unittest.main(verbosity=2)

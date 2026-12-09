#!/usr/bin/env python3
"""Adversarial tests for the CPU15 component-wave evidence boundary.

The small transport fixtures below are deliberately synthetic.  They do not run
RTL, compile a simulator, prove a property, or earn hardware coverage.  They
exercise the real receipt, command, raw-counter, archive and scope validators;
the source/baseline premises are supplied separately for these unit fixtures.
The production campaign supplies the actual hardware evidence.
"""
from __future__ import annotations

from contextlib import ExitStack, redirect_stdout
import copy
import gzip
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import struct
import tarfile
import tempfile
import unittest
from unittest import mock
import warnings
import zipfile


HERE = Path(__file__).resolve().parent
REAL_ROOT = HERE.parents[2]
spec = importlib.util.spec_from_file_location("cpu15_wave1_boundary_tested", HERE / "run-wave1.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
REAL_SAFE_PATH = runner.safe_path
FORMAL_FIXTURE_BYTES = b"CPU15 TEST TRANSPORT FIXTURE: no formal proof\n"
FORMAL_FIXTURE_CERT = {"status": "pass", "kind": "transport-fixture-only"}
FORMAL_VALIDATOR = '''from pathlib import Path
import json
def validate(certificate_path, archive_path, source_root):
    if json.loads(Path(certificate_path).read_text()) != {"status": "pass", "kind": "transport-fixture-only"}:
        raise ValueError("Rejected synthetic formal contribution")
    if Path(archive_path).read_bytes() != b"CPU15 TEST TRANSPORT FIXTURE: no formal proof\\n":
        raise ValueError("Rejected synthetic formal archive")
    return {"status": "fixture-only"}
'''


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encoded_json(data):
    return (json.dumps(data, indent=2, sort_keys=True) + "\n").encode()


def elf_fixture(label):
    # A header-shaped byte fixture, never executed or represented as a build.
    ident = b"\x7fELF\x02\x01\x01" + bytes(9)
    return ident + struct.pack("<HHIQQQIHHHHHH", 2, 62, 1, 0, 0, 0, 0,
                               64, 0, 0, 0, 0, 0) + label.encode()


def severity_summary(fatal=False):
    return "UVM_WARNING : 2\nUVM_ERROR : 0\nUVM_FATAL : %d\n" % int(fatal)


def framework_notices(workspace="/synthetic-fixture"):
    # These literal pinned-library notices are independent of the parser's
    # whitelist. They are framework configuration notices, not DUT warnings.
    return (
        "UVM_WARNING " + str(workspace) + "/.tools/uvm/src/base/uvm_test_runner.svh(207) "
        "@ 0: reporter [NO_DPI_USED] We are thinking of removing support for UVM_NO_DPI.  "
        "Please try this test without it and evaluate the impact\n"
        "UVM_WARNING " + str(workspace) + "/.tools/uvm/src/base/uvm_traversal.svh(314) "
        "@ 0: reporter [NO_VISIT_CHECK] Because UVM_REGEX_NO_DPI is defined, "
        "no uvm component name constraints will be checked\n"
    )


class CampaignFixture(unittest.TestCase):
    """Complete, small receipt graph for testing actual collect()/validate()."""

    @classmethod
    def setUpClass(cls):
        cls.m0 = json.loads((HERE / "wave1-sources.json").read_text())
        cls.toolchain = json.loads((HERE / "wave1-toolchain.json").read_text())
        cls.uvm_archive = (REAL_ROOT / "third_party/accellera/uvm-2020.3.2.tar.gz").read_bytes()
        cls.uvm_sources = {}
        with tarfile.open(REAL_ROOT / "third_party/accellera/uvm-2020.3.2.tar.gz", "r:gz") as archive:
            for member in archive.getmembers():
                parts = Path(member.name).parts[1:]
                if member.isfile() and parts and parts[0] == "src":
                    cls.uvm_sources[".tools/uvm/" + "/".join(parts)] = digest(archive.extractfile(member).read())

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="cpu15-boundary-fixture-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.base = self.root / "cores/cpu15/verification"
        self.build = self.root / "build/cpu15-wave1"
        self.formal = self.base / "formal-wave1"
        self.m = copy.deepcopy(self.m0)
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        self.stack.enter_context(mock.patch.multiple(
            runner, ROOT=self.root, BASE=self.base, BUILD=self.build,
            MANIFEST=self.base / "wave1-sources.json", FORMAL=self.formal,
            EVIDENCE=self.base / "evidence/wave1.json",
            ARCHIVE=self.base / "evidence/wave1-run.zip"))
        self.stack.enter_context(mock.patch.object(
            runner, "safe_path", side_effect=lambda name, root=None:
            REAL_SAFE_PATH(name, self.root if root is None else root)))
        self.source_paths = list(self.m["rtl"] + self.m["verification_sources"])
        self.source_paths += ["cores/cpu15/verification/wave1-sources.json",
                              "cores/cpu15/verification/wave1-toolchain.json",
                              "cores/cpu15/verification/formal-wave1/run.py"]
        for path in self.m["rtl"]:
            self.put(path, (REAL_ROOT / path).read_bytes())
        for path in self.m["verification_sources"]:
            self.put(path, b"// Synthetic transport fixture, not simulated RTL.\n")
        self.put("cores/cpu15/verification/wave1-sources.json", encoded_json(self.m))
        self.put("cores/cpu15/verification/wave1-toolchain.json", encoded_json(self.toolchain))
        self.put("cores/cpu15/verification/formal-wave1/run.py", FORMAL_VALIDATOR.encode())
        self.put("third_party/accellera/uvm-2020.3.2.tar.gz", self.uvm_archive)
        self.stack.enter_context(mock.patch.object(runner, "input_hashes", side_effect=self.source_hashes))
        self.stack.enter_context(mock.patch.object(runner, "baseline_check", return_value=1))
        self.tool = {
            "compiler": str(self.root / ".tools/python/verilator/bin/verilator"),
            "compiler_sha256": self.toolchain["files"][".tools/python/verilator/bin/verilator"],
            "native_compiler_sha256": self.toolchain["files"][".tools/python/verilator/bin/verilator_bin"],
            "version": self.toolchain["version"],
            "solver_version": self.toolchain["solver_version"],
            "solver_sha256": self.toolchain["files"][".tools/python/bin/z3"],
            "pinned_files": copy.deepcopy(self.toolchain["files"]),
            "uvm_archive_sha256": runner.UVM_SHA,
            "uvm_sources": copy.deepcopy(self.uvm_sources),
            "host_compiler": "g++ (synthetic transport fixture; no compilation) 1",
            "host_compiler_path": str(self.root / "fixture-tools/g++"),
            "host_compiler_sha256": "d" * 64,
        }
        self.make_lint()
        self.make_builds()
        self.make_runs()

    def put(self, name, data):
        p = self.root / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)
        return p

    def save(self, name, data):
        return self.put(name, encoded_json(data))

    def get(self, name):
        return json.loads((self.root / name).read_text())

    def source_hashes(self, _m=None):
        return {p: digest((self.root / p).read_bytes()) for p in sorted(self.source_paths)}

    def build_name(self, profile):
        return "build/cpu15-wave1/builds/" + profile + ".json"

    def run_name(self, name):
        return "build/cpu15-wave1/receipts/" + name + ".json"

    def make_lint(self):
        rows = []
        for module in ("predictor", "tracker"):
            for profile, cfg in self.m["profiles"].items():
                params = ({"ENTRIES": cfg["CPU15_PRED_ENTRIES"], "THRESHOLD": cfg["CPU15_THRESHOLD"]}
                          if module == "predictor" else
                          {"ENTRIES": cfg["CPU15_TRACK_ENTRIES"], "AGE_W": cfg["CPU15_AGE_W"]})
                command = [self.tool["compiler"], "--lint-only", "--assert", "-Wall",
                           *["-G" + k + "=" + str(v) for k, v in params.items()],
                           "--top-module", "cpu15_value_" + module,
                           "cores/cpu15/rtl/cpu15_value_" + module + ".sv"]
                log = "build/cpu15-wave1/lint/" + module + "-" + profile + ".log"
                data = ("Synthetic lint transport fixture: " + module + " " + profile + "\n").encode()
                self.put(log, data)
                rows.append({"command": command, "returncode": 0, "seconds": 0.01,
                             "log": log, "log_sha256": digest(data)})
        self.save("build/cpu15-wave1/lint.json",
                  {"workspace": str(self.root), "tool": self.tool, "rows": rows,
                   "source_hashes": self.source_hashes()})

    def make_builds(self):
        for name in [*self.m["profiles"], *self.m["mutations"]]:
            sources, mutation = runner.build_sources(self.m, name)
            generate, link = runner.commands(self.m, name, self.tool, str(self.root), 1)
            binary = "build/cpu15-wave1/obj/" + name + "/cpu15_wave1"
            self.put(binary, elf_fixture("fixture:" + name))
            row = {"name": name, "workspace": str(self.root), "jobs": 1,
                   "binary": binary, "binary_sha256": digest((self.root / binary).read_bytes()),
                   "identity": {"sources": {p: digest((self.root / p).read_bytes()) for p in sources},
                                "tool": self.tool, "configuration": runner.config(self.m, name),
                                "mutation": mutation, "generate": generate, "link": link}}
            for kind, command in (("generate", generate), ("link", link)):
                log = "build/cpu15-wave1/build-logs/" + name + "-" + kind + ".log"
                data = ("Synthetic build transport fixture: " + name + " " + kind + "\n").encode()
                self.put(log, data)
                row[kind] = {"command": command, "returncode": 0, "seconds": 0.01,
                             "log": log, "log_sha256": digest(data)}
            self.save(self.build_name(name), row)

    def begin(self, profile, seed):
        c = runner.config(self.m, profile)
        return ("CPU15_W1_BEGIN seed=%d predictor_entries=%d threshold=%d tracker_entries=%d age_width=%d\n" %
                (seed, c["CPU15_PRED_ENTRIES"], c["CPU15_THRESHOLD"],
                 c["CPU15_TRACK_ENTRIES"], c["CPU15_AGE_W"]))

    def pass_line(self, profile):
        n = 172 + runner.config(self.m, profile)["CPU15_PRED_ENTRIES"]
        return ("CPU15_W1_PASS cycles=600 checks=6001 transactions=145 allocations=60 commits=25 "
                "predictor_updates=60 replays=9 stale_values=8 stale_orders=2 linked_updates=4 "
                "coverage_hit=%d coverage_defined=%d\n" % (n, n))

    def raw_coverage(self, profile):
        source = self.m["coverage_sources"][0]
        rows = [b"# SystemC::Coverage-3\n"]
        for index in range(runner.config(self.m, profile)["ordinary_bins"]):
            rows.append(("C '\x01f\x02" + source + "\x01t\x02covergroup\x01h\x02fixture.bin_" +
                         str(index) + "\x01Bt\x02ordinary' 1\n").encode())
        for index in range(14):
            rows.append(("C '\x01f\x02" + source +
                         "\x01t\x02covergroup\x01h\x02fixture.illegal_" + str(index) +
                         "\x01Bt\x02illegal' 0\n").encode())
        rows.append(("C '\x01f\x02" + source +
                     "\x01t\x02covergroup\x01h\x02fixture.ignored\x01Bt\x02ignore' 0\n").encode())
        rows.append(b"C '\x01f\x02fixture.cc\x01t\x02branch\x01h\x02zero.counter' 0\n")
        return b"".join(rows)

    def make_runs(self):
        for name, profile, seed, fatal in runner.expected_runs(self.m):
            built = self.get(self.build_name(profile))
            log = "build/cpu15-wave1/logs/" + name + ".log"
            text = framework_notices(self.root) + self.begin(profile, seed)
            text += ("UVM_FATAL @ 10: uvm_test_top [%s] Synthetic intentional checker control\n" % fatal
                     if fatal else self.pass_line(profile))
            text += severity_summary(bool(fatal))
            self.put(log, text.encode())
            command = [str(self.root / built["binary"]), "+UVM_TESTNAME=" + self.m["test"],
                       "+SEED=" + str(seed)]
            info = None
            if not fatal:
                command.append("+verilator+coverage+file+" + str(self.build / "coverage" / (name + ".dat")))
                raw = self.raw_coverage(profile)
                path = "build/cpu15-wave1/coverage/" + name + ".dat.gz"
                self.put(path, gzip.compress(raw, mtime=0))
                info = runner.coverage(raw, self.m, str(self.root))
                info.update({"path": path, "sha256": digest((self.root / path).read_bytes())})
            record = {"name": name, "profile": profile, "seed": seed, "fatal_id": fatal,
                      "workspace": str(self.root), "source_hashes": self.source_hashes(),
                      "build_receipt_sha256": digest((self.root / self.build_name(profile)).read_bytes()),
                      "binary_sha256": built["binary_sha256"],
                      "execution": {"command": command, "returncode": 1 if fatal else 0,
                                    "seconds": 0.01, "log": log, "log_sha256": digest(text.encode())},
                      "observations": runner.outcome(text, fatal), "coverage": info}
            self.save(self.run_name(name), record)

    def collect(self):
        return runner.collect(self.m, self.root)

    def reject_collect(self):
        with self.assertRaises((ValueError, OSError, KeyError, TypeError)):
            self.collect()

    def rewrite_build_refs(self, profile):
        build_sha = digest((self.root / self.build_name(profile)).read_bytes())
        for name, p, _seed, _fatal in runner.expected_runs(self.m):
            if p == profile:
                row = self.get(self.run_name(name))
                row["build_receipt_sha256"] = build_sha
                self.save(self.run_name(name), row)

    def rewrite_tool_cohort(self, key, value):
        lint = self.get("build/cpu15-wave1/lint.json")
        lint["tool"][key] = value
        self.save("build/cpu15-wave1/lint.json", lint)
        for profile in [*self.m["profiles"], *self.m["mutations"]]:
            row = self.get(self.build_name(profile))
            row["identity"]["tool"][key] = value
            self.save(self.build_name(profile), row)
            self.rewrite_build_refs(profile)

    def rewrite_coverage(self, name, raw):
        row = self.get(self.run_name(name))
        path = row["coverage"]["path"]
        self.put(path, gzip.compress(raw, mtime=0))
        info = runner.coverage(raw, self.m, row["workspace"])
        info.update({"path": path, "sha256": digest((self.root / path).read_bytes())})
        row["coverage"] = info
        self.save(self.run_name(name), row)

    def seal(self):
        record = self.collect()
        cert_name = "cores/cpu15/verification/formal-wave1/evidence.json"
        zip_name = "cores/cpu15/verification/formal-wave1/evidence-run.zip"
        self.save(cert_name, FORMAL_FIXTURE_CERT)
        self.put(zip_name, FORMAL_FIXTURE_BYTES)
        record["formal"] = {"certificate_sha256": digest((self.root / cert_name).read_bytes()),
                            "archive_sha256": digest(FORMAL_FIXTURE_BYTES),
                            "summary": copy.deepcopy(FORMAL_FIXTURE_CERT)}
        paths = set(record["artifacts"]) | {cert_name, zip_name}
        record["artifacts"] = runner.file_records(paths, self.root)
        payload = {name: (self.root / name).read_bytes() for name in paths}
        self.reseal(record, payload)
        return record, payload

    def reseal(self, record, payload, duplicate=None, modes=None):
        runner.ARCHIVE.parent.mkdir(parents=True, exist_ok=True)
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            with zipfile.ZipFile(runner.ARCHIVE, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                for name, data in sorted(payload.items()):
                    if modes and name in modes:
                        entry = zipfile.ZipInfo(name)
                        entry.create_system = 3
                        entry.external_attr = modes[name] << 16
                        archive.writestr(entry, data)
                    else:
                        archive.writestr(name, data)
                if duplicate:
                    archive.writestr(duplicate, payload[duplicate])
        record["archive"] = {"path": runner.rel(runner.ARCHIVE),
                             "sha256": digest(runner.ARCHIVE.read_bytes()),
                             "bytes": runner.ARCHIVE.stat().st_size}
        runner.save(runner.EVIDENCE, record)

    def reject_archive(self):
        with self.assertRaises((ValueError, OSError, KeyError, TypeError)):
            runner.validate(self.m)

    def test_complete_transport_graph_is_accepted(self):
        row = self.collect()
        self.assertEqual(row["counts"]["positive"], 6)
        self.assertEqual(row["counts"]["negative"], 3)
        self.assertEqual(row["stage_graduation"], "open")
        self.seal()
        # Keep the production acceptance marker out of this synthetic test log.
        with redirect_stdout(io.StringIO()):
            runner.validate(self.m)

    def test_missing_execution_is_rejected(self):
        (self.root / self.run_name("standard-seed-42")).unlink()
        self.reject_collect()

    def test_execution_identity_substitution_is_rejected(self):
        row = self.get(self.run_name("standard-seed-42"))
        row["seed"] = 1
        self.save(self.run_name("standard-seed-42"), row)
        self.reject_collect()

    def test_current_source_change_is_rejected(self):
        path = self.root / self.m["rtl"][0]
        path.write_bytes(path.read_bytes() + b"\n// changed source\n")
        self.reject_collect()

    def test_removed_execution_assertions_are_rejected(self):
        row = self.get(self.build_name("standard"))
        row["identity"]["generate"].remove("--assert")
        row["generate"]["command"].remove("--assert")
        self.save(self.build_name("standard"), row)
        self.rewrite_build_refs("standard")
        self.reject_collect()

    def test_changed_compile_log_is_rejected(self):
        row = self.get(self.build_name("standard"))
        self.put(row["link"]["log"], b"different compiler output\n")
        self.reject_collect()

    def test_mutation_must_be_exact_source_edit(self):
        row = self.get(self.build_name("missing-order-validation"))
        path = row["identity"]["mutation"]["variant"]
        self.put(path, (self.root / path).read_bytes() + b"\n// unrelated mutation\n")
        self.reject_collect()

    def test_changed_native_binary_is_rejected(self):
        row = self.get(self.build_name("standard"))
        self.put(row["binary"], elf_fixture("different executable bytes"))
        self.reject_collect()

    def test_substituted_run_binary_hash_is_rejected(self):
        row = self.get(self.run_name("standard-seed-1"))
        row["binary_sha256"] = "d" * 64
        self.save(self.run_name("standard-seed-1"), row)
        self.reject_collect()

    def test_noncanonical_binary_path_is_rejected(self):
        row = self.get(self.build_name("standard"))
        old_binary = row["binary"]
        row["binary"] += "-substituted"
        self.put(row["binary"], (self.root / old_binary).read_bytes())
        self.save(self.build_name("standard"), row)
        self.rewrite_build_refs("standard")
        for seed in (1, 42):
            name = "standard-seed-" + str(seed)
            run = self.get(self.run_name(name))
            run["execution"]["command"][0] = str(self.root / row["binary"])
            self.save(self.run_name(name), run)
        self.reject_collect()

    def test_self_consistent_wrong_solver_version_is_rejected(self):
        self.rewrite_tool_cohort("solver_version", "Z3 version 0.0.0 - 64 bit")
        self.reject_collect()

    def test_self_consistent_missing_uvm_sources_are_rejected(self):
        self.rewrite_tool_cohort("uvm_sources", {})
        self.reject_collect()

    def test_changed_strict_lint_command_is_rejected(self):
        row = self.get("build/cpu15-wave1/lint.json")
        row["rows"][0]["command"].remove("--assert")
        self.save("build/cpu15-wave1/lint.json", row)
        self.reject_collect()

    def test_duplicate_lint_profile_is_rejected(self):
        row = self.get("build/cpu15-wave1/lint.json")
        row["rows"][1] = copy.deepcopy(row["rows"][0])
        self.save("build/cpu15-wave1/lint.json", row)
        self.reject_collect()

    def test_changed_simulator_seed_command_is_rejected(self):
        row = self.get(self.run_name("standard-seed-42"))
        row["execution"]["command"][2] = "+SEED=1"
        self.save(self.run_name("standard-seed-42"), row)
        self.reject_collect()

    def test_coherent_log_seed_substitution_is_rejected(self):
        name = "standard-seed-42"
        row = self.get(self.run_name(name))
        text = framework_notices(self.root) + self.begin("standard", 1) + self.pass_line("standard") + severity_summary()
        self.put(row["execution"]["log"], text.encode())
        row["execution"]["log_sha256"] = digest(text.encode())
        row["observations"] = runner.outcome(text)
        self.save(self.run_name(name), row)
        self.reject_collect()

    def test_missing_native_database_is_rejected(self):
        row = self.get(self.run_name("standard-seed-1"))
        (self.root / row["coverage"]["path"]).unlink()
        self.reject_collect()

    def test_ordinary_coverage_loss_is_rejected(self):
        raw = self.raw_coverage("standard")
        skeleton, values = runner.cov.factor(raw)
        values[0] = 0
        changed = runner.cov.reconstruct(skeleton, values)
        for seed in (1, 42):
            self.rewrite_coverage("standard-seed-" + str(seed), changed)
        self.reject_collect()

    def test_zero_nonfunctional_counter_loss_is_rejected(self):
        raw = self.raw_coverage("standard")
        changed = b"".join(raw.splitlines(keepends=True)[:-1])
        self.rewrite_coverage("standard-seed-1", changed)
        self.reject_collect()

    def test_counter_value_change_without_receipt_change_is_rejected(self):
        row = self.get(self.run_name("standard-seed-1"))
        path = row["coverage"]["path"]
        raw = gzip.decompress((self.root / path).read_bytes())
        skeleton, values = runner.cov.factor(raw)
        values[0] += 1
        self.put(path, gzip.compress(runner.cov.reconstruct(skeleton, values), mtime=0))
        self.reject_collect()

    def test_negative_execution_cannot_contribute_coverage(self):
        row = self.get(self.run_name("squashed-training"))
        row["coverage"] = self.get(self.run_name("standard-seed-1"))["coverage"]
        self.save(self.run_name("squashed-training"), row)
        self.reject_collect()

    def test_extra_consistently_recorded_archive_member_is_rejected(self):
        record, payload = self.seal()
        name = "build/cpu15-wave1/extra-unqualified.txt"
        payload[name] = b"not part of the declared campaign\n"
        record["artifacts"][name] = {"bytes": len(payload[name]), "sha256": digest(payload[name])}
        self.reseal(record, payload)
        self.reject_archive()

    def test_extra_execution_in_archive_is_rejected(self):
        record, payload = self.seal()
        name = "build/cpu15-wave1/receipts/unrequested-seed-999.json"
        payload[name] = payload[self.run_name("standard-seed-1")]
        record["artifacts"][name] = {"bytes": len(payload[name]), "sha256": digest(payload[name])}
        self.reseal(record, payload)
        self.reject_archive()

    def test_missing_execution_even_with_resealed_inventory_is_rejected(self):
        record, payload = self.seal()
        name = self.run_name("standard-seed-42")
        del payload[name]
        del record["artifacts"][name]
        self.reseal(record, payload)
        self.reject_archive()

    def test_duplicate_zip_member_is_rejected(self):
        record, payload = self.seal()
        self.reseal(record, payload, duplicate=self.run_name("standard-seed-1"))
        self.reject_archive()

    def test_symlink_zip_member_is_rejected(self):
        record, payload = self.seal()
        self.reseal(record, payload, modes={self.run_name("standard-seed-1"): 0o120777})
        self.reject_archive()

    def test_escaping_zip_member_is_rejected(self):
        record, payload = self.seal()
        payload["../escape.json"] = b"{}\n"
        record["artifacts"]["../escape.json"] = {"bytes": 3, "sha256": digest(b"{}\n")}
        self.reseal(record, payload)
        self.reject_archive()

    def test_full_stage_graduation_overclaim_is_rejected(self):
        record, payload = self.seal()
        record["stage_graduation"] = "checked"
        self.reseal(record, payload)
        self.reject_archive()

    def test_general_verification_closure_overclaim_is_rejected(self):
        record, payload = self.seal()
        record["verification_closure"] = "complete"
        self.reseal(record, payload)
        self.reject_archive()

    def test_resealed_bad_formal_certificate_is_revalidated(self):
        record, payload = self.seal()
        name = "cores/cpu15/verification/formal-wave1/evidence.json"
        bad = {"status": "fail", "kind": "transport-fixture-only"}
        payload[name] = encoded_json(bad)
        record["artifacts"][name] = {"bytes": len(payload[name]), "sha256": digest(payload[name])}
        record["formal"]["certificate_sha256"] = digest(payload[name])
        record["formal"]["summary"] = bad
        self.reseal(record, payload)
        self.reject_archive()

    def test_resealed_bad_formal_archive_is_revalidated(self):
        record, payload = self.seal()
        name = "cores/cpu15/verification/formal-wave1/evidence-run.zip"
        payload[name] = b"changed formal input/output corpus\n"
        record["artifacts"][name] = {"bytes": len(payload[name]), "sha256": digest(payload[name])}
        record["formal"]["archive_sha256"] = digest(payload[name])
        self.reseal(record, payload)
        self.reject_archive()

    def test_loose_formal_certificate_must_match_valid_outer_archive(self):
        self.seal()
        name = "cores/cpu15/verification/formal-wave1/evidence.json"
        self.save(name, {"status": "fail", "kind": "different-loose-contribution"})
        self.reject_archive()

    def test_loose_formal_archive_must_match_valid_outer_archive(self):
        self.seal()
        self.put("cores/cpu15/verification/formal-wave1/evidence-run.zip",
                 b"different loose formal artifact; valid outer archive remains unchanged\n")
        self.reject_archive()


class OutcomeBoundary(unittest.TestCase):
    cfg = {"CPU15_PRED_ENTRIES": 4, "CPU15_THRESHOLD": 2,
           "CPU15_TRACK_ENTRIES": 4, "CPU15_AGE_W": 4, "ordinary_bins": 89}
    begin = "CPU15_W1_BEGIN seed=42 predictor_entries=4 threshold=2 tracker_entries=4 age_width=4\n"
    passed = ("CPU15_W1_PASS cycles=600 checks=6001 transactions=145 allocations=60 commits=25 "
              "predictor_updates=60 replays=9 stale_values=8 stale_orders=2 linked_updates=4 "
              "coverage_hit=176 coverage_defined=176\n")

    def positive(self):
        return framework_notices() + self.begin + self.passed + severity_summary()

    def negative(self, identifier="EXPECTED", location=""):
        return (framework_notices() + self.begin + "UVM_FATAL " + location + "@ 10: uvm_test_top [" + identifier +
                "] controlled failure\n" + severity_summary(True))

    def reject(self, text, fatal=None):
        with self.assertRaises((ValueError, TypeError)):
            runner.outcome(text, fatal)

    def test_positive_marker_is_accepted(self):
        self.assertEqual(runner.outcome(self.positive(), seed=42, configuration=self.cfg)["checks"], 6001)

    def test_unique_actual_uvm_fatal_with_source_location_is_accepted(self):
        text = self.negative(location="component.sv(42) ")
        self.assertEqual(runner.outcome(text, "EXPECTED")["fatal_id"], "EXPECTED")

    def test_uvm_error_with_source_location_rejects_positive(self):
        self.reject(self.positive() + "UVM_ERROR component.sv(42) @ 10: env [BROKEN] failure\n")

    def test_duplicate_positive_marker_is_rejected(self):
        self.reject(self.positive() + self.passed)

    def test_duplicate_metric_name_is_rejected(self):
        self.reject(self.positive().replace(" checks=6001", " checks=6001 checks=999"))

    def test_missing_metric_is_rejected(self):
        self.reject(self.positive().replace(" transactions=145", ""))

    def test_duplicate_begin_marker_is_rejected(self):
        self.reject(self.positive() + self.begin)

    def test_expected_seed_must_match_observed_begin(self):
        with self.assertRaises(ValueError):
            runner.outcome(self.positive(), seed=1, configuration=self.cfg)

    def test_expected_configuration_must_match_observed_begin(self):
        bad = dict(self.cfg, CPU15_THRESHOLD=1)
        with self.assertRaises(ValueError):
            runner.outcome(self.positive(), seed=42, configuration=bad)

    def test_negative_cannot_have_positive_completion(self):
        self.reject(self.negative() + self.passed, "EXPECTED")

    def test_wrong_negative_checker_is_rejected(self):
        self.reject(self.negative("OTHER"), "EXPECTED")

    def test_duplicate_negative_checker_is_rejected(self):
        self.reject(self.negative() + "UVM_FATAL @ 11: env [EXPECTED] another failure\n", "EXPECTED")

    def test_expected_fatal_does_not_hide_timeout(self):
        self.reject(self.negative() + "CPU15_EXECUTION_TIMEOUT\n", "EXPECTED")

    def test_expected_fatal_does_not_hide_unrelated_assertion(self):
        self.reject(self.negative() + "Assertion failed in unrelated_state\n", "EXPECTED")

    def test_expected_fatal_does_not_hide_second_uvm_error(self):
        self.reject(self.negative() + "UVM_ERROR other.sv(9) @ 11: env [UNRELATED] broken\n", "EXPECTED")

    def test_unknown_metric_is_rejected(self):
        self.reject(self.positive().replace(" checks=6001", " checks=6001 fabricated=1"))

    def test_trailing_metric_text_is_rejected(self):
        self.reject(self.positive().replace("coverage_defined=176\n", "coverage_defined=176 ignored-text\n"))

    def test_vacuous_checker_count_is_rejected(self):
        self.reject(self.positive().replace("checks=6001", "checks=1"))

    def test_inconsistent_transaction_total_is_rejected(self):
        self.reject(self.positive().replace("transactions=145", "transactions=146"))

    def test_unclosed_scoreboard_coverage_is_rejected(self):
        self.reject(self.positive().replace("coverage_hit=176", "coverage_hit=175"))

    def test_missing_severity_summary_is_rejected(self):
        self.reject(self.positive().replace("UVM_ERROR : 0\n", ""))

    def test_duplicate_severity_summary_is_rejected(self):
        self.reject(self.positive() + "UVM_ERROR : 0\n")

    def test_warning_summary_is_rejected(self):
        self.reject(self.positive().replace("UVM_WARNING : 2", "UVM_WARNING : 0"))

    def test_unexpected_hardware_warning_is_rejected(self):
        text = self.positive().replace("UVM_WARNING : 2", "UVM_WARNING : 3")
        self.reject(text + "UVM_WARNING tracker.sv(42) @ 100: uvm_test_top [HARDWARE_WARNING] unexpected\n")

    def test_replaced_framework_warning_identity_is_rejected(self):
        self.reject(self.positive().replace("[NO_DPI_USED]", "[UNEXPECTED]"))

    def test_replaced_framework_warning_message_is_rejected(self):
        self.reject(self.positive().replace("Please try this test", "Ignore a hardware failure; try this test"))

    def test_missing_framework_warning_is_rejected(self):
        first_notice = framework_notices().splitlines(keepends=True)[0]
        self.reject(self.positive().replace(first_notice, ""))

    def test_duplicate_framework_warning_is_rejected(self):
        first_notice = framework_notices().splitlines(keepends=True)[0]
        self.reject(self.positive() + first_notice)

    def test_framework_warning_at_nonzero_time_is_rejected(self):
        self.reject(self.positive().replace("@ 0: reporter [NO_DPI_USED]", "@ 10: reporter [NO_DPI_USED]"))

    def test_framework_warning_from_checker_is_rejected(self):
        self.reject(self.positive().replace("@ 0: reporter [NO_DPI_USED]", "@ 0: scoreboard [NO_DPI_USED]"))

    def test_framework_warning_from_another_source_is_rejected(self):
        self.reject(self.positive().replace("base/uvm_test_runner.svh(207)", "base/other.svh(207)"))

    def test_framework_warning_order_is_preserved(self):
        notices = framework_notices().splitlines(keepends=True)
        self.reject(self.positive().replace("".join(notices), "".join(reversed(notices))))

    def test_wrong_fatal_summary_is_rejected(self):
        self.reject(self.negative().replace("UVM_FATAL : 1", "UVM_FATAL : 0"), "EXPECTED")


class BaselineBoundary(unittest.TestCase):
    """Use the real CPU14 anchors without modifying any protected input."""

    def test_empty_cpu14_certificate_anchor_map_is_rejected(self):
        record = json.loads((HERE / "cpu14-baseline.json").read_text())
        record["files"] = {}
        with tempfile.TemporaryDirectory(prefix="cpu15-baseline-fixture-") as directory:
            base = Path(directory)
            (base / "cpu14-baseline.json").write_bytes(encoded_json(record))
            with mock.patch.object(runner, "BASE", base), self.assertRaisesRegex(ValueError, "anchors"):
                runner.baseline_check()

    def test_substituted_cpu14_anchor_digest_is_rejected(self):
        record = json.loads((HERE / "cpu14-baseline.json").read_text())
        name = next(iter(record["files"]))
        record["files"][name] = "a" * 64
        with tempfile.TemporaryDirectory(prefix="cpu15-baseline-fixture-") as directory:
            base = Path(directory)
            (base / "cpu14-baseline.json").write_bytes(encoded_json(record))
            with mock.patch.object(runner, "BASE", base), self.assertRaisesRegex(ValueError, "anchors"):
                runner.baseline_check()


if __name__ == "__main__":
    unittest.main(verbosity=2)

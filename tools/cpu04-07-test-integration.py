#!/usr/bin/env python3
"""Regression controls for the CPU4, CPU6 and CPU7 archived UVM validators.

Run with ordinary Python from any directory. These checks never simulate or
rewrite evidence: altered files exist only as in-memory Path read overrides.
Each original archive must pass before its rejection controls are meaningful.
"""
import contextlib
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import re
import sys
import unittest
from unittest.mock import patch


TOOLS = Path(__file__).resolve().parent
sys.path.insert(0, str(TOOLS))
READ_BYTES = Path.read_bytes
READ_TEXT = Path.read_text


def load(cpu, filename):
    spec = importlib.util.spec_from_file_location(f"integration_cpu{cpu:02}", TOOLS / filename)
    checker = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(checker)
    return checker


CHECKERS = {
    4: load(4, "cpu04-backlog-integration.py"),
    6: load(6, "cpu06-backlog-uvm.py"),
    7: load(7, "cpu07-backlog-uvm.py"),
}


def encoded(value):
    return (json.dumps(value, indent=2, sort_keys=True) + "\n").encode()


def validate(checker, overrides=None):
    replacement = {path.resolve(): value for path, value in (overrides or {}).items()}

    def read_bytes(path):
        return replacement[path.resolve()] if path.resolve() in replacement else READ_BYTES(path)

    def read_text(path, *args, **kwargs):
        if path.resolve() in replacement:
            return replacement[path.resolve()].decode("utf-8")
        return READ_TEXT(path, *args, **kwargs)

    with patch.object(Path, "read_bytes", read_bytes), patch.object(Path, "read_text", read_text), \
            contextlib.redirect_stdout(io.StringIO()):
        return checker.check()


class ArchiveControls(unittest.TestCase):
    def reject(self, checker, overrides):
        with self.assertRaises(ValueError):
            validate(checker, overrides)


def acceptance(cpu):
    def test(self):
        self.assertEqual(validate(CHECKERS[cpu])["status"], "pass")
    return test


def conflicting_binary(cpu):
    def test(self):
        checker = CHECKERS[cpu]
        path = checker.OUTPUT / "results.json"
        report = json.loads(READ_TEXT(path))
        report["binary_sha256"] = "0" * 64
        self.reject(checker, {path: encoded(report)})
    return test


def changed_top(cpu):
    def test(self):
        checker = CHECKERS[cpu]
        path = checker.STAGE / "tops.mk"
        text, count = re.subn(r"(?m)^(UVM_TOP\s*:=\s*)\w+",
                              r"\g<1>cpu_review_unselected_top", READ_TEXT(path))
        self.assertEqual(count, 1, "fixture must replace the sole UVM top selection")
        self.reject(checker, {path: text.encode()})
    return test


def changed_summary_identity(cpu, field, value):
    def test(self):
        checker = CHECKERS[cpu]
        report_path, summary_path = [checker.OUTPUT / name for name in ("results.json", "summary.json")]
        report, summary = [json.loads(READ_TEXT(path)) for path in (report_path, summary_path)]
        self.assertNotEqual(summary[field], value)
        summary[field] = value
        summary_bytes = encoded(summary)
        # Refresh the outer digest so only the semantic identity check can
        # reject this otherwise correctly bound, unchanged campaign.
        report["summary_sha256"] = hashlib.sha256(summary_bytes).hexdigest()
        self.reject(checker, {summary_path: summary_bytes, report_path: encoded(report)})
    return test


def timestamped_unit_failure(severity):
    def test(self):
        checker = CHECKERS[4]
        report_path, log_path = [checker.OUTPUT / name for name in ("results.json", "unit.log")]
        report = json.loads(READ_TEXT(report_path))
        log = READ_BYTES(log_path) + f"\n[999999] %{severity}: cpu04_unit_tb.sv:999: unrelated failure\n".encode()
        # Preserve all observed cells and the recorded exit status. Updating
        # this digest tests failure parsing rather than simple file hashing.
        report["unit_log_sha256"] = hashlib.sha256(log).hexdigest()
        self.reject(checker, {log_path: log, report_path: encoded(report)})
    return test


for cpu in CHECKERS:
    setattr(ArchiveControls, f"test_cpu{cpu:02}_accepts_unmodified_archive", acceptance(cpu))
    setattr(ArchiveControls, f"test_cpu{cpu:02}_rejects_conflicting_binary_identity", conflicting_binary(cpu))
    setattr(ArchiveControls, f"test_cpu{cpu:02}_rejects_changed_top_selection", changed_top(cpu))
    for field, value in (("cpu", 999), ("top", "cpu_review_unselected_top"), ("full_core", True)):
        setattr(ArchiveControls, f"test_cpu{cpu:02}_rejects_changed_summary_{field}",
                changed_summary_identity(cpu, field, value))

for severity in ("Fatal", "Error"):
    setattr(ArchiveControls, f"test_cpu04_rejects_timestamped_unit_{severity.lower()}",
            timestamped_unit_failure(severity))


if __name__ == "__main__":
    unittest.main(verbosity=2)

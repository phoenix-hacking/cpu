#!/usr/bin/env python3
"""Compiler archive sensitivity checks using the recorded native UVM build."""
from copy import deepcopy
import importlib.util
import json
from pathlib import Path
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('inherited_build_archive', ROOT / 'tools/cpu14-inherited-build-archive.py')
archive = importlib.util.module_from_spec(spec)
spec.loader.exec_module(archive)


class CompilerArchiveTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        evidence = ROOT / 'cores/cpu14/verification/inherited/evidence'
        cls.receipt = json.loads((evidence / 'builds/uvm.build.json').read_text())
        cls.config = json.loads((evidence.parent / 'sources.json').read_text())['tiers']['uvm']
        cls.logs = {kind: (evidence / 'build-logs' / ('uvm-' + suffix + '.log')).read_bytes()
                    for kind, suffix in (('generation', 'generate'), ('link', 'link'))}
        cls.runner = archive.loader(ROOT)
        cls.uvm = archive.pinned_uvm(ROOT)

    def check(self, receipt=None, logs=None):
        with patch('subprocess.run', side_effect=AssertionError('archive validator executed a tool')):
            return archive.validate_build(self.config, self.receipt if receipt is None else receipt,
                                          'uvm', 'build/cpu14-inherited', self.runner, ROOT,
                                          self.logs if logs is None else logs, self.uvm)

    def test_recorded_native_build_without_tools(self):
        self.assertEqual(self.check(), ['uvm-generate.log', 'uvm-link.log'])

    def test_relocated_original_checkout(self):
        receipt, logs = deepcopy(self.receipt), deepcopy(self.logs)
        command = receipt['generation_command']
        old = command[command.index('-o') + 1].split('/build/cpu14-inherited/')[0]
        replacement = '/recorded/elsewhere/cpu'
        for kind in ('generation', 'link'):
            receipt[kind + '_command'] = [value.replace(old + '/', replacement + '/')
                                         for value in receipt[kind + '_command']]
            logs[kind] = logs[kind].replace((old + '/').encode(), (replacement + '/').encode())
            receipt[kind + '_log_sha256'] = archive.sha(logs[kind])
        self.check(receipt, logs)

    def test_assertion_or_lint_exemption_change_rejected(self):
        for mutation in ('remove_assert', 'add_exemption', 'change_link'):
            with self.subTest(mutation=mutation):
                receipt = deepcopy(self.receipt)
                if mutation == 'remove_assert':
                    receipt['generation_command'].remove('--assert')
                elif mutation == 'add_exemption':
                    receipt['generation_command'].append('-Wno-WIDTH')
                else:
                    receipt['link_command'][-1] += ' -DNDEBUG'
                with self.assertRaises(ValueError):
                    self.check(receipt)

    def test_raw_log_and_declared_failure_rejected(self):
        logs = deepcopy(self.logs)
        logs['generation'] += b'changed bytes\n'
        with self.assertRaises(ValueError):
            self.check(logs=logs)
        receipt = deepcopy(self.receipt)
        logs['generation'] += b'%Error: deliberately failed compilation\n'
        receipt['generation_log_sha256'] = archive.sha(logs['generation'])
        with self.assertRaises(ValueError):
            self.check(receipt, logs)

    def test_self_consistent_wrong_dependency_rejected(self):
        for key in ('source_hashes', 'uvm_sources'):
            with self.subTest(key=key):
                receipt = deepcopy(self.receipt)
                first = next(iter(receipt['inputs'][key]))
                receipt['inputs'][key][first] = '0' * 64
                receipt['build_fingerprint'] = archive.fingerprint(receipt['inputs'])
                with self.assertRaises(ValueError):
                    self.check(receipt)


if __name__ == '__main__':
    unittest.main()

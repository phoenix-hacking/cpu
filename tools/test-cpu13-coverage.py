#!/usr/bin/env python3
"""Check portable CPU13 coverage reporting without compiling or simulating RTL.

Small synthetic coverage records exercise path relocation and strict inventory
acceptance. The real-tool smoke test runs the pinned coverage annotator against
temporary source files. No fixture is used as processor qualification evidence.
"""
from __future__ import annotations

import copy
import hashlib
import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest

import cpu13 as original
from cpu13_evidence import EvidenceError


spec = importlib.util.spec_from_file_location(
    'cpu13_coverage_under_test', Path(__file__).with_name('cpu13-coverage.py'))
coverage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(coverage)
ROOT = Path(__file__).resolve().parents[1]
HEADER = '# SystemC::Coverage-3\n'


def point(source: str, count: str = '0', kind: str = 'line', **extra: str) -> str:
    fields = {'f': source, 'l': '2', 'n': '1', 't': kind,
              'page': 'v_' + kind, 'o': 'fixture', 'h': 'TOP.fixture', **extra}
    key = ''.join('\x01' + name + '\x02' + value for name, value in fields.items())
    return "C '" + key + "' " + count + '\n'


class AnnotationPaths(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='cpu13-coverage-tests-')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.relative = 'cores/fixture.sv'
        self.source_file = self.root / self.relative
        self.source_file.parent.mkdir(parents=True)
        self.source_file.write_text(
            'module fixture(input logic value, output logic result);\n'
            '  assign result = value;\n'
            'endmodule\n')
        self.catalog = {self.relative: hashlib.sha256(self.source_file.read_bytes()).hexdigest()}
        self.source = self.root / 'raw.dat'
        self.target = self.root / 'annotation.dat'
        self.foreign = '/old/checkout/' + self.relative

    def map(self, body: str, catalog: dict | None = None):
        self.source.write_text(HEADER + body)
        return coverage.map_annotation(self.source, self.target,
                                       self.catalog if catalog is None else catalog,
                                       root=self.root)

    def test_relocation_preserves_every_counter_and_metadata_field(self):
        kinds = ['line', 'branch', 'expr', 'toggle', 'covergroup', 'covergroup', 'covergroup']
        rows = [point(self.foreign, str(i * 7), kind, B=str(i),
                      **({'Bt': ('ordinary', 'ignore', 'illegal')[i - 4]} if i >= 4 else {}))
                for i, kind in enumerate(kinds)]
        # Illegal-bin metadata and a zero count must survive unchanged too.
        rows[-1] = point(self.foreign, '0', 'covergroup', B='6', Bt='illegal')
        before = HEADER + ''.join(rows)
        summary = self.map(''.join(rows))
        self.assertEqual(self.source.read_text(), before)
        after = self.target.read_text()
        mapped_source = '\x01f\x02' + str(self.source_file)
        relative_source = '\x01f\x02' + self.relative
        # Accept an absolute or repository-relative annotation spelling; only
        # the f metadata field may change, and the change must be reversible.
        changed = mapped_source if mapped_source in after else relative_source
        self.assertEqual(after.replace(changed, '\x01f\x02' + self.foreign), before)
        self.assertEqual(summary['points'], len(rows))
        self.assertIn('counter_types', summary)
        self.assertIn('source_mappings', summary)

    def test_relative_source_is_resolved_without_foreign_prefix(self):
        self.map(point(self.relative, '3'))
        self.assertIn("' 3\n", self.target.read_text())
        self.assertEqual(self.source.read_text(), HEADER + point(self.relative, '3'))

    def test_unknown_source_and_basename_only_match_are_rejected(self):
        for source in ('missing.sv', '/old/checkout/other/fixture.sv', '/old/checkout/fixture.sv'):
            with self.subTest(source=source), self.assertRaises(EvidenceError):
                self.map(point(source))

    def test_ambiguous_suffix_match_is_rejected(self):
        local = self.root / 'fixture.sv'
        local.write_bytes(self.source_file.read_bytes())
        catalog = {**self.catalog, 'fixture.sv': self.catalog[self.relative]}
        with self.assertRaises(EvidenceError):
            self.map(point(self.foreign), catalog)

    def test_parent_and_dot_components_are_rejected(self):
        for source in ('cores/../cores/fixture.sv', './cores/fixture.sv',
                       '/old/./checkout/cores/fixture.sv',
                       '/old/checkout/other/../cores/fixture.sv'):
            with self.subTest(source=source), self.assertRaises(EvidenceError):
                self.map(point(source))

    def test_multiple_foreign_checkout_roots_are_rejected(self):
        with self.assertRaises(EvidenceError):
            self.map(point(self.foreign, B='0') +
                     point('/different/checkout/' + self.relative, B='1'))

    def test_relocation_cannot_collapse_distinct_source_identities(self):
        with self.assertRaises(EvidenceError):
            self.map(point(self.foreign) + point(self.relative))

    def test_changed_local_source_is_rejected(self):
        self.source_file.write_text('module changed; endmodule\n')
        with self.assertRaises(EvidenceError):
            self.map(point(self.foreign))

    def test_missing_local_source_is_rejected(self):
        self.source_file.unlink()
        with self.assertRaises(EvidenceError):
            self.map(point(self.foreign))

    def test_duplicate_metadata_is_rejected(self):
        malformed = point(self.foreign).replace('\x01l\x022', '\x01f\x02' + self.relative + '\x01l\x022')
        with self.assertRaises(EvidenceError):
            self.map(malformed)

    def test_missing_source_metadata_is_rejected(self):
        malformed = point(self.foreign).replace('\x01f\x02' + self.foreign, '')
        with self.assertRaises(EvidenceError):
            self.map(malformed)

    def test_invalid_counter_values_are_rejected(self):
        for count in ('-1', '1.5', 'NaN', '', '1 2'):
            with self.subTest(count=count), self.assertRaises(EvidenceError):
                self.map(point(self.foreign, count))

    def test_duplicate_counter_key_is_rejected(self):
        with self.assertRaises(EvidenceError):
            self.map(point(self.foreign, '0') + point(self.foreign, '1'))

    def test_empty_database_is_rejected(self):
        with self.assertRaises(EvidenceError):
            self.map('')

    def test_real_pinned_annotator_accepts_relocated_source(self):
        annotator = ROOT / '.tools/python/verilator/bin/verilator_coverage'
        if not annotator.is_file():
            self.skipTest('run make bootstrap for the real annotator integration check')
        self.map(point(self.foreign, '3'))
        output = self.root / 'annotated'
        result = subprocess.run([str(annotator), '--annotate', str(output), str(self.target)],
                                cwd=self.root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout)
        annotated = [p for p in output.rglob('*') if p.is_file()]
        self.assertTrue(annotated, result.stdout)
        self.assertTrue(any('assign result = value;' in p.read_text() for p in annotated))


class PositiveInventory(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.manifest = original.read_manifest(13)
        cls.runs = [r for r in cls.manifest['runs'] if r['tier'] == 'uvm'
                    and not (r.get('fatal_id') or r.get('standalone_fatal'))]
        binary = original.binary_path(13, 'uvm', cls.manifest['tiers']['uvm'])
        cls.expected = []
        for run in cls.runs:
            command, database = original.run_command(cls.manifest, run, binary)
            cls.expected.append({'coverage': original.relative(database), 'command': command,
                                 'result': 'pass', 'tier': 'uvm', 'cpu': 13,
                                 'log': f"build/cpu13/results/{run['name']}.log"})

    def setUp(self):
        self.records = copy.deepcopy(self.expected)

    def check(self):
        return coverage.validate_inventory(self.manifest, self.records)

    def test_exact_positive_manifest_inventory_is_accepted(self):
        selected = self.check()
        self.assertEqual(len(selected), len(self.runs))
        self.assertEqual({r['coverage'] for r in selected}, {r['coverage'] for r in self.expected})

    def test_missing_positive_database_is_rejected(self):
        self.records.pop()
        with self.assertRaises(EvidenceError):
            self.check()

    def test_extra_positive_database_is_rejected(self):
        extra = copy.deepcopy(self.records[0])
        extra['coverage'] = 'build/cpu13/coverage/invented.dat.gz'
        self.records.append(extra)
        with self.assertRaises(EvidenceError):
            self.check()

    def test_duplicate_positive_database_is_rejected(self):
        self.records.append(copy.deepcopy(self.records[0]))
        with self.assertRaises(EvidenceError):
            self.check()

    def test_expected_failure_is_rejected(self):
        self.records[0]['result'] = 'expected_failure'
        with self.assertRaises(EvidenceError):
            self.check()

    def test_wrong_exact_command_is_rejected(self):
        self.records[0]['command'].append('+SEED=999')
        with self.assertRaises(EvidenceError):
            self.check()

    def test_swapped_command_is_rejected(self):
        self.records[0]['command'], self.records[1]['command'] = (
            self.records[1]['command'], self.records[0]['command'])
        with self.assertRaises(EvidenceError):
            self.check()

    def test_wrong_tier_is_rejected(self):
        self.records[0]['tier'] = 'fast'
        with self.assertRaises(EvidenceError):
            self.check()


if __name__ == '__main__':
    unittest.main(verbosity=2)

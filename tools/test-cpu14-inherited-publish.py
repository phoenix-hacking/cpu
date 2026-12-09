#!/usr/bin/env python3
"""Disposable publication fixtures; these tests earn no hardware evidence."""
import importlib.util
import json
from pathlib import Path
import shutil
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('cpu14_publish_tested', ROOT / 'tools/cpu14-inherited-publish.py')
publisher = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = publisher
spec.loader.exec_module(publisher)


def dump(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data))


class Fixture:
    """Tiny fake runners reproduce copy-if-absent without using real receipts."""
    def __init__(self, root, failure=None):
        self.root, self.failure, self.events = root, failure, []
        self.canonical = self.runner('canonical', ['original', 'adapter-control'], ['fast', 'uvm'])
        self.width_runner = self.runner('width', ['width-positive', 'width-control'], ['uvm'])
        self.width = SimpleNamespace(
            ir=self.width_runner, load=self.width_runner.manifest,
            validate_archive=self.width_runner.validate_archive,
            compute_union=self.union,
            validate_union=lambda a, b: self.event('validate-union'))
        self.compiler = SimpleNamespace(
            pinned_uvm=lambda root: {'fixture-only': 'no-hardware-credit'},
            validate_build=self.compiler_build, prepare=self.prepare,
            validate=self.compiler_archive)
        self.policy = SimpleNamespace(
            inherited_contracts=lambda data, origin, width: self.event('contracts'),
            inherited_artifacts=self.inventory)
        self.modules = SimpleNamespace(canonical=self.canonical, width=self.width,
                                       compiler=self.compiler, policy=self.policy)

    def event(self, name):
        self.events.append(name)
        if name == self.failure:
            raise ValueError('injected fixture failure: ' + name)

    def runner(self, name, names, groups):
        base = self.root / publisher.DIRECTORIES[name]
        base.parent.mkdir(parents=True, exist_ok=True)
        build = self.root / ('build/cpu14-inherited' + ('-width' if name == 'width' else ''))
        data = {'runs': [{'name': names[0]}], 'adapter_controls': [{'name': names[1]}],
                'tiers': {group: {'build_group': group} for group in groups}}
        receipts = {}
        for group in groups:
            receipt = {}
            for kind, suffix in (('generation', 'generate'), ('link', 'link')):
                path = build / 'build-logs' / (group + '-' + suffix + '.log')
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b'current-compiler-output')
                receipt[kind + '_log'] = path.relative_to(self.root).as_posix()
            receipts[group] = receipt
        summary = {'runs': data['runs'] + data['adapter_controls'], 'builds': receipts,
                   'summary': {'executions': 2, 'fixture_only': True}}

        def report(manifest, original, runs, archive):
            self.event('report-' + name)
            if archive or runs != data['runs'] + data['adapter_controls']:
                raise ValueError('fixture report omitted an original/control or archived early')
            return summary

        def archive(manifest, result):
            self.event('archive-' + name)
            # Reproduce the frozen writer's counter-copy behavior exactly.
            target = base / 'coverage/counters/original.counters.z'
            target.parent.mkdir(parents=True, exist_ok=True)
            if not target.exists():
                target.write_bytes(b'fresh-complete-counter-vector')
            dump(base / 'summary.json', result)

        def validate_archive():
            self.event('validate-' + name)
            if (base / 'coverage/counters/original.counters.z').read_bytes() != b'fresh-complete-counter-vector':
                raise ValueError('stale fixture counters survived')
            return summary

        return SimpleNamespace(BASE=base.parent, BUILD=build, manifest=lambda: (data, {'fixture': True}),
                               normalized_config=lambda manifest, tier: manifest['tiers'][tier],
                               report=report, archive_report=archive,
                               validate_archive=validate_archive, dump=dump)

    def compiler_build(self, config, receipt, group, directory, runner, root, logs, uvm):
        name = 'width' if directory.endswith('-width') else 'canonical'
        self.event('compiler-' + name + '-' + group)
        if logs != {'generation': b'current-compiler-output', 'link': b'current-compiler-output'}:
            raise ValueError('stale/missing actual compiler bytes')

    def prepare(self, root):
        self.event('compiler-prepare')

    def compiler_archive(self, root):
        self.event('compiler-validate')
        return [{'campaign': 'canonical', 'builds': 2}, {'campaign': 'width', 'builds': 1}]

    def union(self, canonical, width):
        self.event('union')
        return {'profiles': {'fixture': {'ordinary': {'defined': 144, 'hit': 144}}}}

    def inventory(self, summary, directory, canonical):
        self.event('inventory-' + ('canonical' if canonical else 'width'))
        if (directory / 'coverage/templates/orphan.dat.gz').exists():
            raise ValueError('orphaned old template survived')


class Publication(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='cpu14-publication-fixture-')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.paths = {name: self.root / relative for name, relative in publisher.DIRECTORIES.items()}
        for name, path in self.paths.items():
            (path / 'coverage/counters').mkdir(parents=True)
            (path / 'coverage/templates').mkdir()
            (path / 'coverage/counters/original.counters.z').write_bytes(b'old-' + name.encode())
            (path / 'coverage/templates/orphan.dat.gz').write_bytes(b'old-template')
            (path / 'summary.json').write_bytes(b'previous-accepted-' + name.encode())

    def snapshot(self):
        return {name: {p.relative_to(path).as_posix(): p.read_bytes()
                       for p in path.rglob('*') if p.is_file()}
                if path.exists() else None for name, path in self.paths.items()}

    def run_fixture(self, fixture):
        with patch.object(publisher, 'load', return_value=fixture.modules):
            return publisher.publish(self.root)

    def test_stale_counters_and_orphan_templates_are_replaced(self):
        fixture = Fixture(self.root)
        result = self.run_fixture(fixture)
        self.assertTrue(result['canonical']['fixture_only'])
        for path in self.paths.values():
            self.assertEqual((path / 'coverage/counters/original.counters.z').read_bytes(),
                             b'fresh-complete-counter-vector')
            self.assertFalse((path / 'coverage/templates/orphan.dat.gz').exists())
        self.assertLess(fixture.events.index('compiler-width-uvm'), fixture.events.index('archive-canonical'))
        self.assertIn('validate-union', fixture.events)
        self.assertEqual(list((self.root / 'build').glob('cpu14-inherited-publication-*')), [])

    def test_every_prevalidation_or_publication_failure_preserves_both_archives(self):
        failures = ['contracts', 'report-canonical', 'report-width', 'compiler-canonical-fast',
                    'compiler-canonical-uvm', 'compiler-width-uvm', 'archive-canonical',
                    'archive-width', 'compiler-prepare', 'validate-canonical', 'validate-width',
                    'union', 'validate-union', 'compiler-validate',
                    'inventory-canonical', 'inventory-width']
        before = self.snapshot()
        for failure in failures:
            with self.subTest(failure=failure):
                fixture = Fixture(self.root, failure)
                with self.assertRaisesRegex(ValueError, 'injected fixture failure'):
                    self.run_fixture(fixture)
                self.assertEqual(before, self.snapshot())
                self.assertEqual(list((self.root / 'build').glob('cpu14-inherited-publication-*')), [])

    def test_bad_live_compiler_log_fails_before_archive_mutation(self):
        fixture = Fixture(self.root)
        log = fixture.width_runner.BUILD / 'build-logs/uvm-link.log'
        log.write_bytes(b'failed-or-stale-compiler-output')
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, 'actual compiler bytes'):
            self.run_fixture(fixture)
        self.assertEqual(before, self.snapshot())
        self.assertFalse(any(name.startswith('archive-') for name in fixture.events))

    def test_interruption_restores_both_previous_archives(self):
        before = self.snapshot()
        def interrupted():
            for path in self.paths.values():
                path.mkdir()
                (path / 'partial').write_bytes(b'incomplete')
            raise KeyboardInterrupt()
        with self.assertRaises(KeyboardInterrupt):
            publisher.replace_archives(self.root, interrupted)
        self.assertEqual(before, self.snapshot())

    def test_rollback_preserves_original_absence(self):
        shutil.rmtree(self.paths['width'])
        before = self.snapshot()
        fixture = Fixture(self.root, 'validate-width')
        with self.assertRaises(ValueError):
            self.run_fixture(fixture)
        self.assertEqual(before, self.snapshot())

    def test_symlink_evidence_directory_is_rejected(self):
        outside = self.root / 'unrelated'
        outside.mkdir()
        (outside / 'preserve').write_bytes(b'untouched')
        shutil.rmtree(self.paths['width'])
        self.paths['width'].symlink_to(outside, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, 'symlink'):
            publisher.publish(self.root)
        self.assertEqual((outside / 'preserve').read_bytes(), b'untouched')

    def test_nested_symlink_is_rejected_before_prevalidation(self):
        outside = self.root / 'unrelated-file'
        outside.write_bytes(b'untouched')
        (self.paths['canonical'] / 'linked').symlink_to(outside)
        with self.assertRaisesRegex(ValueError, 'symlink'):
            publisher.publish(self.root)
        self.assertEqual(outside.read_bytes(), b'untouched')

    def test_symlink_backup_parent_is_rejected(self):
        outside = self.root / 'unrelated'
        outside.mkdir()
        (self.root / 'build').symlink_to(outside, target_is_directory=True)
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, 'symlink'):
            publisher.publish(self.root)
        self.assertEqual(before, self.snapshot())

    def test_escaping_path_is_rejected(self):
        for relative in ('../outside', '/tmp/outside'):
            with self.subTest(relative=relative):
                with self.assertRaisesRegex(ValueError, 'escaping'):
                    publisher.safe_path(self.root, relative)


if __name__ == '__main__':
    unittest.main(verbosity=2)

#!/usr/bin/env python3
"""Adversarial checks of the native archive boundary using real DTLB evidence.

All mutations occur in a disposable relocated checkout. They never update the
recorded hardware campaign or execute a simulated processor.
"""
import copy
import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest
import warnings
import zipfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('cpu14_archive_tested', ROOT / 'tools/cpu14-archive.py')
archive = importlib.util.module_from_spec(spec)
spec.loader.exec_module(archive)
REPORT = 'cores/cpu14/verification/evidence/dtlb/report.json'
DRIVER = 'tools/cpu14-dtlb.py'


class ArchiveBoundary(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='cpu14-archive-test-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.report = json.loads((ROOT / REPORT).read_text())
        for name in self.report['source_hashes']:
            destination = self.root / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, destination)
        with zipfile.ZipFile(ROOT / self.report['execution_archive']['path']) as bundle:
            self.files = {name: bundle.read(name) for name in bundle.namelist()}
        self.save()

    def save(self):
        path = self.root / self.report['execution_archive']['path']
        path.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(path, 'w', compression=zipfile.ZIP_DEFLATED) as bundle:
            for name, data in self.files.items():
                bundle.writestr(name, data)
        self.report['execution_archive']['sha256'] = archive.digest(path.read_bytes())
        self.report['execution_archive']['files'] = {name: archive.digest(data) for name, data in self.files.items()}
        (self.root / REPORT).write_text(json.dumps(self.report))

    def validate(self):
        return archive.validate(DRIVER, self.root)

    def rejected(self):
        with self.assertRaises((ValueError, RuntimeError, KeyError, OSError, zipfile.BadZipFile)):
            self.validate()

    def change_row(self, negative, edit, text=None):
        row = next(r for r in self.report['runs'] if (r['status'] == 'expected_failure') == negative)
        if text is not None:
            name = 'results/' + row['name'] + '.log'
            self.files[name] = text.encode()
            row['log_sha256'] = archive.digest(self.files[name])
        edit(row)
        self.files['results/' + row['name'] + '.run.json'] = json.dumps(row).encode()
        self.save()

    def test_relocated_archive_passes_without_tools_or_binaries(self):
        self.assertFalse((self.root / 'build').exists())
        self.assertFalse((self.root / '.tools').exists())
        result = self.validate()
        self.assertEqual((result['positive_runs'], result['checker_negatives']), (8, 8))

    def test_source_drift_rejected(self):
        path = self.root / 'cores/cpu14/rtl/cpu14_dtlb.sv'
        path.write_text(path.read_text() + '\n// changed source\n')
        self.rejected()

    def test_missing_member_even_with_resealed_zip_rejected(self):
        del self.files[next(name for name in self.files if name.endswith('.log'))]
        self.save()
        self.rejected()

    def test_unreferenced_member_even_with_resealed_zip_rejected(self):
        self.files['unused.log'] = b'not execution evidence\n'
        self.save()
        self.rejected()

    def test_duplicate_zip_member_rejected(self):
        path = self.root / self.report['execution_archive']['path']
        name = next(iter(self.files))
        with warnings.catch_warnings():
            warnings.simplefilter('ignore')
            with zipfile.ZipFile(path, 'a') as bundle:
                bundle.writestr(name, self.files[name])
        self.report['execution_archive']['sha256'] = archive.digest(path.read_bytes())
        (self.root / REPORT).write_text(json.dumps(self.report))
        self.rejected()

    def test_raw_log_tampering_rejected(self):
        name = next(n for n in self.files if n.endswith('.log'))
        self.files[name] += b'changed\n'
        self.save()
        self.rejected()

    def test_missing_run_in_report_rejected(self):
        self.report['runs'].pop()
        self.report['checker_negatives'] -= 1
        self.save()
        self.rejected()

    def test_changed_seed_command_rejected(self):
        self.change_row(False, lambda row: row['command'].append('+SEED=999'))
        self.rejected()

    def test_positive_timeout_rejected(self):
        self.change_row(False, lambda row: row.update(timed_out=True))
        self.rejected()

    def test_successful_negative_exit_rejected(self):
        self.change_row(True, lambda row: row.update(exit_code=0))
        self.rejected()

    def test_wrong_fatal_even_with_resealed_log_rejected(self):
        row = next(r for r in self.report['runs'] if r['status'] == 'expected_failure')
        text = self.files['results/' + row['name'] + '.log'].decode()
        manifest = json.loads((self.root / 'cores/cpu14/verification/dtlb-sources.json').read_text())
        fatal = next(r['fatal_id'] for r in manifest['runs'] if r['name'] == row['name'])
        self.change_row(True, lambda row: None, text.replace(fatal, 'CPU14_UNEXPECTED_CHECKER'))
        self.rejected()

    def test_build_without_assertions_rejected(self):
        name = next(n for n in self.files if n.startswith('builds/') and n.endswith('.json'))
        build = json.loads(self.files[name])
        build['steps'][0]['command'].remove('--assert')
        self.files[name] = json.dumps(build).encode()
        self.save()
        self.rejected()

    def test_wrong_recorded_binary_identity_rejected(self):
        self.change_row(False, lambda row: row.update(binary_sha256='0' * 64))
        self.rejected()

    def test_omitted_functional_inventory_rejected(self):
        del self.report['functional_coverage']
        self.save()
        self.rejected()

    def test_unearned_functional_bin_rejected(self):
        self.report['functional_coverage']['ordinary'] = {
            'defined': 1, 'hit': 1, 'unhit': [], 'counts': {'invented': 1}}
        self.save()
        self.rejected()


if __name__ == '__main__':
    unittest.main(verbosity=2)

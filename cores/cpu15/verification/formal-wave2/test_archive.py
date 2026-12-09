"""Adversarial receipt tests using actual formal execution artifacts.

These tests earn archive-validation credit only, never RTL proof credit.
Every semantic tamper is repacked with fresh outer hashes, so rejection cannot
be attributed solely to the ZIP checksum.
"""
from __future__ import annotations

import copy
import importlib.util
import io
import json
from pathlib import Path
import re
import tempfile
import unittest
import zipfile

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('runahead_formal_runner', HERE / 'run.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class ArchiveBoundary(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cert = json.loads((HERE / 'evidence.json').read_text())
        with zipfile.ZipFile(HERE / 'evidence-run.zip') as archive:
            cls.members = {name: archive.read(name) for name in archive.namelist()}

    def setUp(self):
        self.cert = copy.deepcopy(type(self).cert)
        self.members = dict(type(self).members)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.out = Path(self.temp.name)

    def receipt(self, case):
        return f'{runner.BUILD}/{case}/result.json'

    def change_receipt(self, case, change):
        name = self.receipt(case)
        value = json.loads(self.members[name])
        change(value)
        self.members[name] = (json.dumps(value, sort_keys=True, indent=2) + '\n').encode()

    def repack(self):
        # Keep all declared metadata internally consistent after the tamper.
        for name in list(self.members):
            if name.endswith('/result.json'):
                value = json.loads(self.members[name])
                for item in value['artifacts']:
                    if item['path'] in self.members:
                        raw = self.members[item['path']]
                        item.update(sha256=runner.digest(raw), bytes=len(raw))
                for item in value['steps'].values():
                    if item['log'] in self.members:
                        item['log_sha256'] = runner.digest(self.members[item['log']])
                self.members[name] = (json.dumps(value, sort_keys=True, indent=2) + '\n').encode()
        archive_path = self.out / 'relocated.zip'
        with zipfile.ZipFile(archive_path, 'w', zipfile.ZIP_DEFLATED) as archive:
            for name, raw in sorted(self.members.items()):
                archive.writestr(name, raw)
        self.cert['archive'] = {
            'sha256': runner.file_hash(archive_path), 'bytes': archive_path.stat().st_size,
            'members': {name: {'sha256': runner.digest(raw), 'bytes': len(raw)}
                        for name, raw in sorted(self.members.items())}}
        certificate_path = self.out / 'relocated.json'
        runner.write_json(certificate_path, self.cert)
        return certificate_path, archive_path

    def rejected(self, source_root=None):
        certificate, archive = self.repack()
        with self.assertRaises((runner.EvidenceError, KeyError, ValueError)):
            runner.validate(certificate_path=certificate, archive_path=archive,
                            source_root=source_root)

    def test_relocated_actual_archive(self):
        certificate, archive = self.repack()
        self.assertEqual(runner.validate(certificate, archive), self.cert['summary'])

    def test_missing_case(self):
        self.cert['cases'].pop()
        self.rejected()

    def test_extra_unqualified_member(self):
        self.members[runner.BUILD + '/unchecked-proof.log'] = b'Status: PASSED\n'
        self.rejected()

    def test_graduation_overclaim(self):
        self.cert['stage_graduation'] = 'complete'
        self.rejected()

    def test_shortened_bound_command(self):
        def change(record):
            cmd = record['steps']['safety']['command']
            cmd[cmd.index('-t') + 1] = '1'
        self.change_receipt('controller', change)
        self.rejected()

    def test_missing_safety_step(self):
        name = runner.BUILD + '/controller/safety.log'
        self.members[name] = re.sub(rb'^.*Checking assertions in step 5\.\.\n', b'', self.members[name], flags=re.M)
        self.rejected()

    def test_wrong_named_model_assertion(self):
        name = runner.BUILD + '/controller/model.smt2'
        self.members[name] = self.members[name].replace(b'formal_checkpoint_gate', b'formal_checkpoint_gone')
        self.rejected()

    def test_missing_solver_query(self):
        name = runner.BUILD + '/credits/safety-query.smt2'
        self.members[name] = self.members[name].replace(b'(check-sat)', b'(get-info :name)')
        self.rejected()

    def test_missing_cover_witness(self):
        name = next(name for name in self.members if '/controller/cover-' in name and name.endswith('.vcd'))
        del self.members[name]
        self.rejected()

    def test_cover_without_matching_goal(self):
        name = next(name for name in self.members if '/controller/cover-' in name and name.endswith('.vcd'))
        raw = self.members[name].decode()
        code = re.search(r'\$var wire 8 (\S+) goals \$end', raw)[1]
        raw = re.sub(r'^b[01]+ ' + re.escape(code) + r'$', 'b00000000 ' + code, raw, flags=re.M)
        self.members[name] = raw.encode()
        self.rejected()

    def test_exact_mutation_bytes(self):
        name = runner.BUILD + '/checkpoint-ack-negative/mutant.sv'
        self.members[name] += b'\n// unqualified second edit\n'
        self.rejected()

    def test_wrong_negative_assertion(self):
        name = runner.BUILD + '/checkpoint-ack-negative/negative.log'
        self.members[name] = self.members[name].replace(b'formal_checkpoint_gate', b'formal_restore_snapshot')
        self.rejected()

    def test_duplicate_negative_failure(self):
        name = runner.BUILD + '/checkpoint-ack-negative/negative.log'
        self.members[name] += b'##   0:00:01  Assert failed in cpu15_formal_runahead_controller: formal_checkpoint_gate\n'
        self.rejected()

    def test_wrong_negative_history(self):
        name = runner.BUILD + '/checkpoint-ack-negative/failure.vcd'
        raw = self.members[name].decode()
        code = re.search(r'\$var wire 1 (\S+) acknowledged \$end', raw)[1]
        raw = re.sub(r'^b[01]+ ' + re.escape(code) + r'$', 'b1 ' + code, raw, flags=re.M)
        self.members[name] = raw.encode()
        self.rejected()

    def test_changed_pinned_engine(self):
        path = next(name for name in self.cert['tools']['files'] if name.endswith('.wasm'))
        self.cert['tools']['files'][path] = '0' * 64
        for case in self.cert['cases']:
            self.change_receipt(case, lambda record: record.update(tools=self.cert['tools']))
        self.rejected()

    def test_archived_source_changed(self):
        name = 'cores/cpu15/rtl/runahead/cpu15_runahead_controller.sv'
        self.members[name] += b'\n// changed archived production source\n'
        self.rejected()

    def test_current_source_changed(self):
        checkout = self.out / 'checkout'
        for name in runner.SOURCES:
            target = checkout / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes((runner.ROOT / name).read_bytes())
        target = checkout / 'cores/cpu15/rtl/runahead/cpu15_runahead_credits.sv'
        target.write_bytes(target.read_bytes() + b'\n// changed current source\n')
        self.rejected(source_root=checkout)


if __name__ == '__main__':
    unittest.main(verbosity=2)

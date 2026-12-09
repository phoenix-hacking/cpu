#!/usr/bin/env python3
"""Exercise the actual CPU14 CI handoff without GitHub or proof execution."""

from contextlib import redirect_stdout
import copy
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import tempfile
import textwrap
import unittest
from unittest.mock import patch


WORKFLOW = Path(__file__).resolve().parents[1] / '.github/workflows/cpu14.yml'
TEXT = WORKFLOW.read_text()
FILES = [
    'README.md', 'curriculum/cpus.json', 'verification/suite-index.json',
    'cores/cpu14/README.md', 'cores/cpu14/verification.md',
    'cores/cpu14/validation.md', 'cores/cpu14/teaching-trace.md',
    'cores/cpu14/verification/requirements.json',
    'cores/cpu14/verification/formal/evidence.json',
    'cores/cpu14/verification/formal/evidence-run.zip',
    'cores/cpu14/verification/formal-issue/evidence.json',
    'cores/cpu14/verification/formal-issue/evidence-run.zip',
]
DIRECTORIES = [
    'cores/cpu14/verification/evidence/',
    'cores/cpu14/verification/inherited/evidence/',
    'cores/cpu14/verification/inherited/width/evidence/',
]
SHA = 'a' * 40


def job(name):
    match = re.search(r'^  ' + re.escape(name) + r':\n(.*?)(?=^  [\w-]+:|\Z)', TEXT, re.M | re.S)
    if not match:
        raise AssertionError('Missing workflow job ' + name)
    return match.group(0)


def inline(name, marker):
    blocks = re.findall(r"^([ ]+)python3 - <<'PY'\n(.*?)^\1PY\s*$", job(name), re.M | re.S)
    matches = [textwrap.dedent(body) for _, body in blocks if marker in body]
    if len(matches) != 1:
        raise AssertionError('Expected one inline workflow block: ' + marker)
    return matches[0]


EXPORT_CODE = inline('qualify', '# CPU14_HANDOFF_EXPORT')
PUBLISH_CODE = inline('publish-qualified', '# CPU14_HANDOFF_PUBLISH')


def load(code):
    namespace = {'__name__': 'cpu14_handoff_fixture'}
    exec(compile(code, str(WORKFLOW), 'exec'), namespace)
    return namespace


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


class HandoffTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='cpu14-handoff-')
        self.addCleanup(self.temporary.cleanup)
        self.base = Path(self.temporary.name)
        self.root = self.base / 'checkout'
        self.root.mkdir()
        self.incoming = self.base / 'cpu14-qualified-handoff'
        self.environment = patch.dict(os.environ, {
            'GITHUB_SHA': SHA,
            'GITHUB_REPOSITORY': 'fixture-systems/cpu',
            'GITHUB_RUN_ID': '48228480336',
            'GITHUB_RUN_ATTEMPT': '2',
            'GITHUB_REF': 'refs/heads/cpu14-rebuild',
            'GITHUB_OUTPUT': str(self.base / 'outputs'),
            'RUNNER_TEMP': str(self.base),
            'QUALIFICATION_GATE_OUTCOME': 'success',
        })
        self.environment.start()
        self.addCleanup(self.environment.stop)
        self.export = load(EXPORT_CODE)
        self.publish = load(PUBLISH_CODE)
        self.remote = SHA
        self.head = SHA
        self.status = ''
        self.changes = {}
        self.commands = []
        for module in (self.export, self.publish):
            module['git'] = self.git
            module['git_paths'] = lambda *args: self.changes.get(args, [])
        self.names = set(FILES)
        self.names.update(directory + 'summary.json' for directory in DIRECTORIES)
        self.names.add(DIRECTORIES[1] + 'coverage/counters/full.raw.z')
        self.names.add(DIRECTORIES[2] + 'build-logs/width.link.log')
        for name in self.names:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(('qualified:' + name + '\n').encode())
        self.source = self.root / 'rtl/source.sv'
        self.source.parent.mkdir(parents=True)
        self.source.write_text('unchanged production source\n')

    def git(self, *args):
        self.commands.append(('git', *args))
        if args == ('rev-parse', 'HEAD'):
            return self.head
        if args == ('status', '--porcelain=v1', '--untracked-files=all'):
            return self.status
        if args == ('ls-remote', '--exit-code', 'origin', 'refs/heads/cpu14-rebuild'):
            return self.remote + '\trefs/heads/cpu14-rebuild'
        raise AssertionError('Unexpected git command: ' + repr(args))

    def export_record(self):
        destination = self.base / 'manifest-source'
        with redirect_stdout(io.StringIO()):
            record = self.export['export_handoff'](self.root, destination)
        return record, destination / 'manifest.json'

    def prepared(self):
        record, manifest = self.export_record()
        payload = self.incoming / 'payload'
        payload.mkdir(parents=True)
        shutil.copyfile(manifest, self.incoming / 'manifest.json')
        for name in record['files']:
            target = payload / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(self.root / name, target)
        return record, sha(manifest)

    def rewrite_manifest(self, record):
        manifest = self.incoming / 'manifest.json'
        manifest.write_text(json.dumps(record, sort_keys=True, indent=2) + '\n')
        return sha(manifest)

    def stale(self):
        path = self.root / DIRECTORIES[1] / 'stale-counter.z'
        path.write_bytes(b'old evidence must survive rejected input')
        return path

    def reject_unchanged(self, digest, attempt='2'):
        stale = self.stale()
        before = {p.relative_to(self.root).as_posix(): p.read_bytes()
                  for p in self.root.rglob('*') if p.is_file()}
        with self.assertRaises((ValueError, FileNotFoundError, TypeError)):
            self.publish['restore_handoff'](self.root, self.incoming, digest, attempt)
        after = {p.relative_to(self.root).as_posix(): p.read_bytes()
                 for p in self.root.rglob('*') if p.is_file()}
        self.assertEqual(before, after)
        self.assertTrue(stale.exists())

    def test_complete_inventory_and_digest(self):
        record, manifest = self.export_record()
        self.assertEqual(set(record['files']), self.names)
        for name, metadata in record['files'].items():
            path = self.root / name
            self.assertEqual(metadata, {'sha256': sha(path), 'bytes': path.stat().st_size})
        self.assertEqual(record['checkout_sha'], SHA)
        self.assertEqual(record['workflow_run_id'], '48228480336')
        self.assertEqual(record['qualification_attempt'], '2')
        self.assertEqual((self.base / 'outputs').read_text(), 'sha256=' + sha(manifest) + '\nattempt=2\n')

    def test_export_requires_successful_gates(self):
        os.environ['QUALIFICATION_GATE_OUTCOME'] = 'failure'
        with self.assertRaisesRegex(ValueError, 'gates did not pass'):
            self.export_record()

    def test_export_requires_exact_checkout(self):
        self.head = 'b' * 40
        with self.assertRaisesRegex(ValueError, 'exact qualified source'):
            self.export_record()

    def test_export_rejects_source_mutation(self):
        for args in (('diff', '--name-only', '-z'),
                     ('diff', '--cached', '--name-only', '-z'),
                     ('ls-files', '--others', '--exclude-standard', '-z')):
            with self.subTest(args=args):
                self.changes = {args: ['rtl/source.sv']}
                with self.assertRaisesRegex(ValueError, 'outside generated'):
                    self.export_record()

    def test_export_requires_every_fixed_file(self):
        (self.root / 'cores/cpu14/teaching-trace.md').unlink()
        with self.assertRaisesRegex(ValueError, 'Missing required'):
            self.export_record()

    def test_export_rejects_symlink(self):
        link = self.root / DIRECTORIES[1] / 'linked-source'
        link.symlink_to(self.source)
        with self.assertRaisesRegex(ValueError, 'Unsupported'):
            self.export_record()

    def test_restore_exact_bytes_removes_stale_evidence_only(self):
        record, digest = self.prepared()
        stale = self.stale()
        for name in self.names:
            (self.root / name).write_bytes(b'previous checkpoint')
        self.publish['restore_handoff'](self.root, self.incoming, digest, '2')
        self.assertFalse(stale.exists())
        self.assertEqual(self.source.read_text(), 'unchanged production source\n')
        for name, metadata in record['files'].items():
            self.assertEqual(sha(self.root / name), metadata['sha256'])

    def test_publish_retry_uses_qualifying_attempt(self):
        _, digest = self.prepared()
        os.environ['GITHUB_RUN_ATTEMPT'] = '3'
        self.publish['restore_handoff'](self.root, self.incoming, digest, '2')

    def test_changed_payload_rejected_before_cleanup(self):
        _, digest = self.prepared()
        (self.incoming / 'payload/README.md').write_bytes(b'corrupt')
        self.reject_unchanged(digest)

    def test_missing_payload_rejected_before_cleanup(self):
        _, digest = self.prepared()
        (self.incoming / 'payload/README.md').unlink()
        self.reject_unchanged(digest)

    def test_extra_payload_rejected_before_cleanup(self):
        _, digest = self.prepared()
        (self.incoming / 'payload/unclaimed.txt').write_bytes(b'extra')
        self.reject_unchanged(digest)

    def test_modified_manifest_rejected_by_job_output(self):
        record, digest = self.prepared()
        record['qualification_attempt'] = '3'
        self.rewrite_manifest(record)
        self.reject_unchanged(digest)

    def test_wrong_identity_rejected_even_with_valid_digest(self):
        record, _ = self.prepared()
        for key, value in [('checkout_sha', 'b' * 40), ('repository', 'other/cpu'),
                           ('workflow_run_id', '48228480337'), ('qualification_attempt', '3')]:
            with self.subTest(key=key):
                altered = copy.deepcopy(record)
                altered[key] = value
                self.reject_unchanged(self.rewrite_manifest(altered))

    def test_source_path_injection_rejected(self):
        record, _ = self.prepared()
        name = 'rtl/source.sv'
        path = self.incoming / 'payload' / name
        path.parent.mkdir(parents=True)
        path.write_bytes(b'changed source')
        record['files'][name] = {'sha256': sha(path), 'bytes': path.stat().st_size}
        self.reject_unchanged(self.rewrite_manifest(record))

    def test_path_traversal_and_symlinks_rejected(self):
        for name in ('../escape', '/absolute', 'a/../escape', 'a\\escape', './README.md'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.publish['safe_path'](self.root, name)
        _, digest = self.prepared()
        path = self.incoming / 'payload/README.md'
        path.unlink()
        path.symlink_to(self.root / 'README.md')
        self.reject_unchanged(digest)

    def test_destination_symlink_rejected_before_cleanup(self):
        _, digest = self.prepared()
        path = self.root / 'README.md'
        path.unlink()
        path.symlink_to(self.source)
        self.reject_unchanged(digest)

    def test_incomplete_fixed_inventory_rejected(self):
        record, _ = self.prepared()
        del record['files']['cores/cpu14/validation.md']
        (self.incoming / 'payload/cores/cpu14/validation.md').unlink()
        self.reject_unchanged(self.rewrite_manifest(record))

    def test_oversized_file_rejected_without_hashing(self):
        record, _ = self.prepared()
        path = self.incoming / 'payload/cores/cpu14/verification/formal-issue/evidence-run.zip'
        with path.open('wb') as stream:
            stream.truncate(100 * 1024 * 1024)
        record['files'][path.relative_to(self.incoming / 'payload').as_posix()]['bytes'] = path.stat().st_size
        self.reject_unchanged(self.rewrite_manifest(record))

    def test_remote_lease_rejects_newer_source(self):
        self.remote = 'b' * 40
        with self.assertRaisesRegex(ValueError, 'branch advanced'):
            self.publish['current_head']()

    def test_main_checks_branch_and_clean_checkout(self):
        os.environ['GITHUB_REF'] = 'refs/heads/main'
        with self.assertRaisesRegex(ValueError, 'restricted'):
            self.publish['main']()
        os.environ['GITHUB_REF'] = 'refs/heads/cpu14-rebuild'
        self.status = ' M rtl/source.sv'
        with self.assertRaisesRegex(ValueError, 'not clean'):
            self.publish['main']()

    def test_main_preserves_head_leases_and_nonforce_push(self):
        _, digest = self.prepared()
        os.environ['HANDOFF_SHA256'] = digest
        os.environ['HANDOFF_ATTEMPT'] = '2'
        self.changes[('diff', '--cached', '--name-only', '-z')] = ['README.md']
        self.publish['restore_handoff'] = lambda *args: self.commands.append(('restore',))
        def run(args, check):
            self.assertTrue(check)
            self.commands.append(tuple(args))
        with patch.object(self.publish['subprocess'], 'run', side_effect=run), redirect_stdout(io.StringIO()):
            self.publish['main']()
        leases = [i for i, args in enumerate(self.commands) if args[:2] == ('git', 'ls-remote')]
        self.assertEqual(len(leases), 3)
        commit = next(i for i, args in enumerate(self.commands) if args[:2] == ('git', 'commit'))
        push = next(i for i, args in enumerate(self.commands) if args[:2] == ('git', 'push'))
        self.assertLess(leases[1], commit)
        self.assertLess(commit, leases[2])
        self.assertLess(leases[2], push)
        self.assertEqual(self.commands[push], ('git', 'push', 'origin', 'HEAD:refs/heads/cpu14-rebuild'))


class WorkflowContractTests(unittest.TestCase):
    def test_fixed_allowlists_match(self):
        for code in (EXPORT_CODE, PUBLISH_CODE):
            module = load(code)
            self.assertEqual(module['FILES'], FILES)
            self.assertEqual(module['DIRECTORIES'], DIRECTORIES)

    def test_all_substantive_gates_remain_before_handoff(self):
        qualify = job('qualify')
        commands = [
            'python3 tools/test-cpu14-archive.py',
            'python3 tools/test-cpu14-inherited-build-archive.py',
            'python3 tools/test-finish-cpu14.py',
            'python3 tools/test-cpu14-ci-handoff.py',
            'python3 tools/finish-cpu14.py --write --bind',
            'make graduation CPU=14',
            'make curriculum-check',
        ]
        positions = []
        for command in commands:
            self.assertEqual(qualify.count(command), 1)
            positions.append(qualify.index(command))
        self.assertEqual(positions, sorted(positions))
        self.assertLess(positions[-1], qualify.index('# CPU14_HANDOFF_EXPORT'))
        publisher = job('publish-qualified')
        for command in ('finish-cpu14.py', 'make graduation', 'make curriculum-check'):
            self.assertNotIn(command, publisher)

    def test_exact_artifact_ids_and_manifest_digest_are_job_bound(self):
        publisher = job('publish-qualified')
        for expression in ('qualified_artifact_id', 'handoff_manifest_id', 'handoff_sha256', 'handoff_attempt'):
            self.assertIn('${{ needs.qualify.outputs.' + expression + ' }}', publisher)
        self.assertEqual(publisher.count('merge-multiple: true'), 2)
        self.assertIn("if: needs.qualify.result == 'success' && github.ref == 'refs/heads/cpu14-rebuild'", publisher)
        self.assertIn('ref: ${{ github.sha }}', publisher)
        self.assertIn('permissions:\n      contents: write', publisher)
        self.assertNotIn('actions: write', publisher)
        qualify = job('qualify')
        self.assertIn('name: cpu14-qualified-manifest-${{ github.sha }}-${{ github.run_attempt }}', qualify)
        self.assertIn('name: cpu14-qualified-${{ github.sha }}', qualify)
        self.assertIn('include-hidden-files: true', qualify)
        for name in FILES + DIRECTORIES:
            self.assertIn('          ' + name + '\n', qualify)


if __name__ == '__main__':
    unittest.main(verbosity=2)

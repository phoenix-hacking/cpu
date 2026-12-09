#!/usr/bin/env python3
"""Test the actual optional parent-case CI code without running or crediting proofs.

The source comparison, paginated wait and isolated staging implementations are
extracted directly from the workflow. All API responses and clocks are fixtures;
no network request, solver invocation, source mutation or Git ref update occurs.
"""
from __future__ import annotations

import contextlib
import copy
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap
import types
import unittest
from unittest import mock
import zipfile

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / '.github/workflows/cpu14.yml'
TEXT = WORKFLOW.read_text()
PARENT_SHA = 'a' * 40
TREE_SHA = 'b' * 40
REPOSITORY_ID = 1485181141
CASE = 'issue-central-reuse'


def script(marker):
    lines = TEXT.splitlines()
    matches = [index for index, line in enumerate(lines) if marker in line]
    if len(matches) != 1:
        raise AssertionError('Missing or duplicate actual workflow marker: ' + marker)
    position = matches[0]
    start = next(index for index in range(position, -1, -1)
                 if lines[index].strip() == "python3 - <<'PY'")
    end = next(index for index in range(position + 1, len(lines)) if lines[index].strip() == 'PY')
    return textwrap.dedent('\n'.join(lines[start + 1:end]) + '\n')


def namespace(marker):
    values = {'__name__': 'cpu14_parent_case_fixture'}
    exec(compile(script(marker), str(WORKFLOW) + ':' + marker, 'exec'), values)
    return values


SOURCE = namespace('# CPU14_PARENT_CASE_SOURCE_CHECK')
WAIT = namespace('# CPU14_PARENT_CASE_ARTIFACT_WAIT')
SEED = script('# Parent artifacts remain isolated; only this case directory is staged.')


def identity_env(output):
    return {
        'GITHUB_REPOSITORY': 'phoenix-hacking/cpu',
        'GITHUB_REPOSITORY_ID': str(REPOSITORY_ID),
        'GITHUB_RUN_ID': '9009',
        'GITHUB_REF': 'refs/heads/cpu14-rebuild',
        'GITHUB_API_URL': 'https://api.github.com',
        'GITHUB_OUTPUT': str(output),
        'GH_TOKEN': 'fixture-token',
        'CPU14_PARENT_RUN_ID': '9008',
        'CPU14_PARENT_SHA': PARENT_SHA,
    }


def parent_record():
    repository = {'id': REPOSITORY_ID, 'full_name': 'phoenix-hacking/cpu'}
    return {'id': 9008, 'head_sha': PARENT_SHA, 'head_branch': 'cpu14-rebuild',
            'event': 'push', 'path': '.github/workflows/cpu14.yml', 'status': 'in_progress',
            'repository': repository.copy(), 'head_repository': repository.copy()}


def case_job(status='in_progress'):
    return {'id': 200, 'run_id': 9008, 'head_sha': PARENT_SHA,
            'name': 'Actual issue-formal ' + CASE, 'status': status}


def case_artifact():
    return {'id': 300, 'name': 'cpu14-issue-case-' + PARENT_SHA + '-' + CASE,
            'expired': False, 'size_in_bytes': 123,
            'workflow_run': {'id': 9008, 'head_sha': PARENT_SHA, 'head_branch': 'cpu14-rebuild',
                             'repository_id': REPOSITORY_ID, 'head_repository_id': REPOSITORY_ID}}


class Fixture(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='cpu14-parent-case-tests-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.output = self.root / 'output'
        self.output.write_text('')
        self.environment = identity_env(self.output)
        self.env_patch = mock.patch.dict(os.environ, self.environment)
        self.env_patch.start()
        self.addCleanup(self.env_patch.stop)

    def outputs(self):
        return dict(line.split('=', 1) for line in self.output.read_text().splitlines())


class SourceCohortTests(Fixture):
    def setUp(self):
        super().setUp()
        self.sources = {}
        self.entries = []
        for number in range(24):
            name = 'cores/cpu14/fixture/input' + str(number) + '.sv'
            data = ('module fixture_' + str(number) + '; endmodule\n').encode()
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            self.sources[name] = hashlib.sha256(data).hexdigest()
            blob = hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()
            self.entries.append({'path': name, 'type': 'blob', 'mode': '100644', 'sha': blob})
        self.parent = parent_record()
        self.commit = {'sha': PARENT_SHA, 'tree': {'sha': TREE_SHA}}
        self.tree = {'sha': TREE_SHA, 'truncated': False, 'tree': self.entries}
        self.requests = []
        self.failure = None

    def request(self, path, query=None, timeout=15):
        self.requests.append((path, query, timeout))
        if self.failure is not None:
            raise self.failure
        values = {'actions/runs/9008': self.parent,
                  'git/commits/' + PARENT_SHA: self.commit,
                  'git/trees/' + TREE_SHA: self.tree}
        self.assertIn(path, values)
        if path.startswith('git/trees/'):
            self.assertEqual(query, {'recursive': 1})
        return copy.deepcopy(values[path])

    def run_main(self):
        self.output.write_text('')
        with mock.patch.dict(SOURCE, {'request_json': self.request}), contextlib.redirect_stdout(io.StringIO()):
            SOURCE['source_main'](self.root, self.sources)
        return self.outputs()

    def assert_miss(self):
        self.assertEqual(self.run_main(), {'run_id': '', 'sha': ''})

    def test_exact_twenty_four_git_blobs_match(self):
        before = {name: (self.root / name).read_bytes() for name in self.sources}
        self.assertEqual(self.run_main(), {'run_id': '9008', 'sha': PARENT_SHA})
        self.assertEqual(len(self.requests), 3)
        self.assertEqual(before, {name: (self.root / name).read_bytes() for name in self.sources})

    def test_no_selected_parent_performs_no_lookup(self):
        with mock.patch.dict(os.environ, {'CPU14_PARENT_RUN_ID': '', 'CPU14_PARENT_SHA': ''}):
            self.assert_miss()
        self.assertEqual(self.requests, [])

    def test_malformed_or_self_parent_does_not_wait(self):
        for changed in ({'CPU14_PARENT_RUN_ID': '9009'}, {'CPU14_PARENT_RUN_ID': '0'},
                        {'CPU14_PARENT_SHA': '0' * 40}, {'CPU14_PARENT_SHA': 'bad'},
                        {'GITHUB_REF': 'refs/tags/fixture'}):
            with self.subTest(changed=changed), mock.patch.dict(os.environ, changed):
                self.assert_miss()
        self.assertEqual(self.requests, [])

    def test_wrong_parent_run_source_branch_event_or_workflow_rejected(self):
        original = copy.deepcopy(self.parent)
        for key, value in [('id', 9007), ('head_sha', 'c' * 40), ('head_branch', 'other'),
                           ('event', 'pull_request'), ('path', '.github/workflows/other.yml')]:
            with self.subTest(key=key):
                self.parent = original | {key: value}
                self.assert_miss()

    def test_other_repository_or_fork_rejected(self):
        for key in ('repository', 'head_repository'):
            with self.subTest(key=key):
                self.parent = parent_record()
                self.parent[key] = {'id': REPOSITORY_ID + 1, 'full_name': 'other/cpu'}
                self.assert_miss()

    def test_truncated_parent_tree_is_not_a_match(self):
        self.tree['truncated'] = True
        self.assert_miss()

    def test_parent_commit_and_tree_identity_must_match(self):
        self.commit['sha'] = 'c' * 40
        self.assert_miss()
        self.commit['sha'] = PARENT_SHA
        self.tree['sha'] = 'c' * 40
        self.assert_miss()

    def test_missing_or_duplicate_parent_source_rejected(self):
        removed = self.entries.pop()
        self.assert_miss()
        self.entries.append(removed)
        self.entries.append(self.entries[0].copy())
        self.assert_miss()

    def test_nonregular_parent_source_rejected(self):
        for mode, kind in [('120000', 'blob'), ('040000', 'tree'), ('160000', 'commit')]:
            with self.subTest(mode=mode):
                self.entries[0]['mode'], self.entries[0]['type'] = mode, kind
                self.assert_miss()

    def test_one_changed_parent_blob_disables_wait(self):
        self.entries[-1]['sha'] = 'd' * 40
        self.assert_miss()

    def test_current_source_changed_after_inventory_disables_wait(self):
        (self.root / next(iter(self.sources))).write_text('changed\n')
        self.assert_miss()

    def test_current_source_symlink_rejected(self):
        path = self.root / next(iter(self.sources))
        outside = self.root / 'outside.sv'
        outside.write_bytes(path.read_bytes())
        path.unlink()
        path.symlink_to(outside)
        self.assert_miss()

    def test_exact_source_inventory_is_mandatory(self):
        self.sources.pop(next(iter(self.sources)))
        self.assert_miss()
        self.assertEqual(self.requests, [])

    def test_lookup_failure_returns_empty_outputs(self):
        for failure in (TimeoutError('fixture'), OSError('fixture'), ValueError('fixture JSON')):
            with self.subTest(failure=type(failure).__name__):
                self.failure = failure
                self.assert_miss()


class Clock:
    def __init__(self):
        self.value = 0
        self.sleeps = []

    def monotonic(self):
        return self.value

    def sleep(self, seconds):
        if not 0 < seconds <= 50:
            raise AssertionError('Unbounded polling pause')
        self.sleeps.append(seconds)
        self.value += seconds


class ArtifactWaitTests(Fixture):
    def setUp(self):
        super().setUp()
        self.clock = Clock()
        self.parent = parent_record()
        self.parent_sequence = None
        self.parent_requests = 0
        self.artifacts = [[]]
        self.jobs = [[case_job()]]
        self.index = {'artifacts': -1, 'jobs': -1}
        self.requests = []
        self.failure = None
        self.document_change = None

    def request(self, path, query=None, timeout=15):
        self.assertGreater(timeout, 0)
        self.assertLessEqual(timeout, 15)
        self.requests.append((path, copy.deepcopy(query), timeout))
        if self.failure is not None:
            raise self.failure
        if path == 'actions/runs/9008':
            index = self.parent_requests
            self.parent_requests += 1
            if self.parent_sequence is not None:
                return copy.deepcopy(self.parent_sequence[min(index, len(self.parent_sequence) - 1)])
            return copy.deepcopy(self.parent)
        key = path.rsplit('/', 1)[-1]
        self.assertIn(key, ('artifacts', 'jobs'))
        self.assertEqual(query['per_page'], 100)
        if key == 'jobs':
            self.assertEqual(query['filter'], 'latest')
        page = query['page']
        if page == 1:
            self.index[key] += 1
        batches = self.artifacts if key == 'artifacts' else self.jobs
        rows = batches[min(self.index[key], len(batches) - 1)]
        result = {'total_count': len(rows), key: copy.deepcopy(rows[(page - 1) * 100:page * 100])}
        if self.document_change:
            result = self.document_change(key, page, result)
        return result

    def run_main(self):
        self.output.write_text('')
        with mock.patch.dict(WAIT, {'request_json': self.request}), \
                mock.patch.object(WAIT['time'], 'monotonic', self.clock.monotonic), \
                mock.patch.object(WAIT['time'], 'sleep', self.clock.sleep), \
                contextlib.redirect_stdout(io.StringIO()):
            WAIT['wait_main'](CASE)
        return self.outputs()

    def assert_miss_without_wait(self):
        self.assertEqual(self.run_main(), {'artifact_id': ''})
        self.assertEqual(self.clock.sleeps, [])

    def test_exact_available_artifact_returns_its_id(self):
        self.artifacts = [[case_artifact()]]
        self.assertEqual(self.run_main(), {'artifact_id': '300'})
        self.assertEqual(self.clock.sleeps, [])

    def test_all_artifact_pages_are_inspected(self):
        noise = [{'id': number + 1, 'name': 'unrelated'} for number in range(200)]
        self.artifacts = [noise + [case_artifact()]]
        self.assertEqual(self.run_main(), {'artifact_id': '300'})
        pages = [query['page'] for path, query, _ in self.requests if path.endswith('/artifacts')]
        self.assertEqual(pages, [1, 2, 3])

    def test_all_job_pages_are_inspected(self):
        noise = [{'id': number + 1, 'name': 'unrelated'} for number in range(100)]
        self.jobs = [noise + [case_job('completed')]]
        self.assert_miss_without_wait()
        pages = [query['page'] for path, query, _ in self.requests if path.endswith('/jobs')]
        self.assertEqual(pages, [1, 2])

    def test_exact_name_does_not_accept_other_revision(self):
        artifact = case_artifact()
        artifact['name'] = artifact['name'].replace(PARENT_SHA, 'c' * 40)
        self.artifacts = [[artifact]]
        self.jobs = [[case_job('completed')]]
        self.assert_miss_without_wait()

    def test_wrong_artifact_run_branch_repository_or_head_rejected(self):
        for key, value in [('id', 9007), ('head_sha', 'c' * 40), ('head_branch', 'other'),
                           ('repository_id', 1), ('head_repository_id', 1)]:
            with self.subTest(key=key):
                artifact = case_artifact()
                artifact['workflow_run'][key] = value
                self.artifacts = [[artifact]]
                self.assert_miss_without_wait()

    def test_expired_or_ambiguous_artifact_stops_immediately(self):
        self.artifacts = [[case_artifact() | {'expired': True}]]
        self.assert_miss_without_wait()
        self.artifacts = [[case_artifact(), case_artifact() | {'id': 301}]]
        self.assert_miss_without_wait()

    def test_malformed_artifact_id_or_empty_content_rejected(self):
        for change in ({'id': True}, {'id': 0}, {'size_in_bytes': 0}, {'expired': None}):
            with self.subTest(change=change):
                self.artifacts = [[case_artifact() | change]]
                self.assert_miss_without_wait()

    def test_terminal_parent_case_stops_without_waiting(self):
        for conclusion in ('success', 'failure', 'cancelled', 'timed_out', 'skipped'):
            with self.subTest(conclusion=conclusion):
                self.jobs = [[case_job('completed') | {'conclusion': conclusion}]]
                self.assert_miss_without_wait()

    def test_terminal_parent_run_stops_even_with_stale_job_state(self):
        self.parent['status'] = 'completed'
        self.assert_miss_without_wait()

    def test_parent_terminal_transition_stops_with_stale_matching_job(self):
        self.parent_sequence = [parent_record(), parent_record() | {'status': 'completed', 'conclusion': 'cancelled'}]
        self.jobs = [[case_job('queued')]]
        self.assertEqual(self.run_main(), {'artifact_id': ''})
        self.assertEqual(self.clock.sleeps, [50])
        self.assertEqual(self.parent_requests, 2)

    def test_parent_terminal_transition_keeps_usable_artifact_candidate(self):
        self.parent_sequence = [parent_record(), parent_record() | {'status': 'completed'}]
        self.artifacts = [[], [case_artifact()]]
        self.assertEqual(self.run_main(), {'artifact_id': '300'})
        self.assertEqual(self.clock.sleeps, [50])
        self.assertEqual(self.parent_requests, 2)

    def test_legacy_aggregate_parent_does_not_wait_for_nonexistent_case(self):
        self.jobs = [[{'id': 500, 'name': 'Actual backend accepted-issue proofs and controls', 'status': 'in_progress'}]]
        self.assert_miss_without_wait()

    def test_missing_current_case_among_other_cases_stops(self):
        self.jobs = [[case_job() | {'name': 'Actual issue-formal issue-clustered-reuse'}]]
        self.assert_miss_without_wait()

    def test_queued_parent_case_can_produce_an_artifact(self):
        self.artifacts = [[], [case_artifact()]]
        self.jobs = [[case_job('queued')]]
        self.assertEqual(self.run_main(), {'artifact_id': '300'})
        self.assertEqual(self.clock.sleeps, [50])

    def test_wait_stops_at_sixty_minutes(self):
        self.assertEqual(self.run_main(), {'artifact_id': ''})
        self.assertEqual(self.clock.value, 3600)
        self.assertEqual(self.clock.sleeps, [50] * 72)

    def test_other_parent_job_identity_rejected(self):
        self.jobs = [[case_job() | {'head_sha': 'c' * 40}]]
        self.assert_miss_without_wait()

    def test_ambiguous_parent_case_job_rejected(self):
        self.jobs = [[case_job(), case_job() | {'id': 201}]]
        self.assert_miss_without_wait()

    def test_duplicate_or_incomplete_paginated_inventory_rejected(self):
        self.artifacts = [[case_artifact(), case_artifact()]]
        self.assert_miss_without_wait()
        self.artifacts = [[]]
        self.document_change = lambda key, page, row: {'total_count': 1, key: []}
        self.assert_miss_without_wait()

    def test_lookup_failures_return_empty_selection(self):
        for failure in (TimeoutError('fixture'), OSError('fixture'), ValueError('fixture JSON')):
            with self.subTest(failure=type(failure).__name__):
                self.failure = failure
                self.assert_miss_without_wait()

    def test_requests_are_read_only_and_use_current_repository(self):
        for values in (SOURCE, WAIT):
            captured = []
            def urlopen(request, timeout):
                captured.append((request, timeout))
                return io.BytesIO(b'{"fixture":true}')
            with mock.patch.object(values['urllib'].request, 'urlopen', urlopen):
                self.assertEqual(values['request_json']('actions/runs/9008', {'page': 2}), {'fixture': True})
            request, timeout = captured[0]
            self.assertEqual(request.get_method(), 'GET')
            self.assertEqual(request.full_url, 'https://api.github.com/repos/phoenix-hacking/cpu/actions/runs/9008?page=2')
            self.assertEqual(request.get_header('Authorization'), 'Bearer fixture-token')
            self.assertEqual(timeout, 15)


class CaseStagingTests(Fixture):
    def setUp(self):
        super().setUp()
        self.target = self.root / 'build/cpu14/formal-issue' / CASE
        self.case_cache = self.root / 'build/cpu14/formal-issue-parent-case'
        self.aggregate_cache = self.root / 'build/cpu14/formal-issue-parent'
        self.current_source = self.root / 'cores/current-proof-source.sv'
        self.current_source.parent.mkdir(parents=True)
        self.current_source.write_text('current source remains unchanged')
        self.issue = types.ModuleType('run')
        self.issue.ROOT = self.root
        self.issue.BUILD = self.root / 'build/cpu14/formal-issue'
        self.issue.manifest = lambda: {'cases': [{'name': CASE}], 'negatives': [{'name': 'negative-duplicate-issue'}]}
        self.issue.sha = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()

    def raw(self, cache, text):
        prior = cache / 'build/cpu14/formal-issue' / CASE
        prior.mkdir(parents=True)
        (prior / 'result.json').write_text('{}')
        (prior / 'fixture.txt').write_text(text)
        return prior

    def seed(self, downloaded):
        output = io.StringIO()
        with mock.patch.dict(sys.modules, {'run': self.issue}), \
                mock.patch.object(sys, 'path', list(sys.path)), \
                mock.patch.dict(os.environ, {'CPU14_ISSUE_CASE': CASE, 'CPU14_PARENT_CASE_DOWNLOADED': downloaded}), \
                contextlib.redirect_stdout(output):
            exec(compile(SEED, str(WORKFLOW) + ':seed', 'exec'), {})
        self.assertEqual(self.current_source.read_text(), 'current source remains unchanged')
        return output.getvalue()

    def test_case_artifact_preferred_without_copying_sources_or_other_cases(self):
        self.raw(self.case_cache, 'selected parent case')
        self.raw(self.aggregate_cache, 'aggregate fallback')
        source = self.case_cache / 'cores/current-proof-source.sv'
        source.parent.mkdir(parents=True)
        source.write_text('must never replace current source')
        other = self.case_cache / 'build/cpu14/formal-issue/another-case'
        other.mkdir(parents=True)
        (other / 'result.json').write_text('{}')
        self.assertIn('CPU14_ISSUE_PARENT_CACHE_CANDIDATE', self.seed('true'))
        self.assertEqual((self.target / 'fixture.txt').read_text(), 'selected parent case')
        self.assertFalse((self.issue.BUILD / 'another-case').exists())

    def test_legacy_raw_aggregate_fallback_remains_available(self):
        self.raw(self.aggregate_cache, 'aggregate fallback')
        self.assertIn('CPU14_ISSUE_PARENT_CACHE_CANDIDATE', self.seed('false'))
        self.assertEqual((self.target / 'fixture.txt').read_text(), 'aggregate fallback')

    def test_legacy_zip_aggregate_fallback_remains_available(self):
        prefix = 'build/cpu14/formal-issue/' + CASE + '/'
        members = {prefix + 'result.json': b'{}', prefix + 'fixture.txt': b'complete ZIP candidate'}
        archive = self.aggregate_cache / 'cores/cpu14/verification/formal-issue/evidence-run.zip'
        archive.parent.mkdir(parents=True)
        with zipfile.ZipFile(archive, 'w', zipfile.ZIP_LZMA) as saved:
            for name, data in members.items():
                saved.writestr(name, data)
        metadata = {'path': 'cores/cpu14/verification/formal-issue/evidence-run.zip',
                    'sha256': self.issue.sha(archive), 'bytes': archive.stat().st_size,
                    'member_count': len(members), 'members': {
                        name: {'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
                        for name, data in members.items()}}
        (archive.parent / 'evidence.json').write_text(json.dumps({'execution_archive': metadata}))
        self.assertIn('CPU14_ISSUE_PARENT_CACHE_CANDIDATE', self.seed('false'))
        self.assertEqual((self.target / 'fixture.txt').read_text(), 'complete ZIP candidate')

    def test_malformed_or_nonobject_receipts_leave_fresh_execution_path(self):
        prior = self.raw(self.case_cache, 'candidate')
        for receipt in ('result.json', 'elaboration.json'):
            for data in ('{', '[]', 'null', 'false', '"text"', '3'):
                with self.subTest(receipt=receipt, data=data):
                    (prior / 'result.json').write_text('{}')
                    (prior / 'elaboration.json').write_text('{}')
                    (prior / receipt).write_text(data)
                    self.assertIn('CPU14_ISSUE_PARENT_CACHE_MISS', self.seed('true'))
                    self.assertFalse(self.target.exists())

    def test_symlink_candidate_is_not_staged(self):
        prior = self.raw(self.case_cache, 'candidate')
        (prior / 'linked-source').symlink_to(self.current_source)
        self.assertIn('CPU14_ISSUE_PARENT_CACHE_MISS', self.seed('true'))
        self.assertFalse(self.target.exists())

    def test_missing_artifact_leaves_fresh_execution_path(self):
        self.assertIn('CPU14_ISSUE_PARENT_CACHE_MISS', self.seed('true'))
        self.assertFalse(self.target.exists())


class WorkflowContractTests(unittest.TestCase):
    def test_eligibility_outputs_gate_the_bounded_wait(self):
        self.assertIn('parent_case_run_id: ${{ steps.parent_sources.outputs.run_id }}', TEXT)
        self.assertIn('parent_case_sha: ${{ steps.parent_sources.outputs.sha }}', TEXT)
        self.assertIn("if: needs.issue-formal-plan.outputs.parent_case_run_id != ''", TEXT)
        self.assertIn('run: python3 tools/test-cpu14-ci-parent-case.py', TEXT)

    def test_exact_id_download_is_pinned_isolated_and_optional(self):
        block = TEXT.split('      - name: Download the exact optional parent-case artifact into an isolated cache\n', 1)[1].split('      - name:', 1)[0]
        self.assertIn('continue-on-error: true', block)
        self.assertIn('actions/download-artifact@d3f86a106a0bac45b974a628896c90dbdf5c8093', block)
        self.assertIn('artifact-ids: ${{ steps.parent_case_wait.outputs.artifact_id }}', block)
        self.assertIn('run-id: ${{ needs.issue-formal-plan.outputs.parent_case_run_id }}', block)
        self.assertIn('path: build/cpu14/formal-issue-parent-case', block)
        self.assertIn('merge-multiple: true', block)

    def test_aggregate_fallback_and_unchanged_acceptance_remain(self):
        self.assertIn("if: steps.parent_case.outcome != 'success' && needs.issue-formal-plan.outputs.resume_run_id != ''", TEXT)
        command = 'run: python3 cores/cpu14/verification/formal-issue/run.py --case "$CPU14_ISSUE_CASE" --timeout 1800'
        self.assertEqual(TEXT.count(command), 1)
        self.assertIn('validated = issue.validate_archive()', TEXT)
        self.assertIn("result.testsRun != 22", TEXT)
        self.assertIn("result.testsRun != 98", TEXT)

    def test_orchestration_budget_preserves_fresh_execution_and_parent_jobs(self):
        block = TEXT.split('  issue-formal-cases:\n', 1)[1].split('  issue-formal:\n', 1)[0]
        self.assertIn('timeout-minutes: 300', block)
        self.assertIn('max-parallel: 2', block)
        self.assertEqual(WAIT['WAIT_SECONDS'], 3600)
        self.assertEqual(WAIT['POLL_SECONDS'], 50)
        self.assertNotIn('cancel-in-progress', TEXT)
        self.assertNotIn("method='POST'", script('# CPU14_PARENT_CASE_ARTIFACT_WAIT'))
        self.assertNotIn("method='DELETE'", script('# CPU14_PARENT_CASE_ARTIFACT_WAIT'))


if __name__ == '__main__':
    unittest.main(verbosity=2)

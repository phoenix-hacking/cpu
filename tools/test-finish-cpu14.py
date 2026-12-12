#!/usr/bin/env python3
"""Test graduation bookkeeping; disposable fixtures cannot earn hardware credit."""
import copy
from contextlib import ExitStack
import importlib.util
import itertools
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('cpu14_finish_tested', ROOT / 'tools/finish-cpu14.py')
finish = importlib.util.module_from_spec(spec)
spec.loader.exec_module(finish)


class PreservedContract(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='cpu14-finish-test-')
        self.addCleanup(self.temporary.cleanup)
        root = Path(self.temporary.name)
        baseline = json.loads((ROOT / 'cores/cpu14/verification/qualification-baseline.json').read_text())
        names = {'cores/cpu14/verification/qualification-baseline.json',
                 'cores/cpu14/verification/wave3-baseline.json',
                 'cores/cpu14/verification/wave3-sources.json',
                 'cores/cpu14/verification/requirements.json', 'cores/cpu14/verification.md',
                 *baseline['preserved_inputs'], *baseline['supplemental_manifests']}
        for name in names:
            destination = root / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, destination)
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        for key, value in {'ROOT': root, 'BASE': root / 'cores/cpu14/verification',
                           'OUT': root / 'cores/cpu14/verification/evidence/qualification'}.items():
            self.stack.enter_context(patch.object(finish, key, value))

    def mutate(self, name, update):
        path = finish.ROOT / name
        data = json.loads(path.read_text())
        update(data)
        path.write_text(json.dumps(data))

    def test_preserved_contract_is_accepted(self):
        self.assertEqual(len(finish.original_contract()), 15)

    def test_original_interaction_cannot_be_removed(self):
        self.mutate('cores/cpu14/verification/requirements.json',
                    lambda data: data['requirements'][0].update(required_interactions=[]))
        with self.assertRaises(finish.EvidenceError):
            finish.original_contract()

    def test_original_acceptance_gate_cannot_be_lowered(self):
        self.mutate('cores/cpu14/verification/wave3-sources.json',
                    lambda data: data['tiers']['uvm']['exact'].update(rename_cases=1))
        with self.assertRaises(finish.EvidenceError):
            finish.original_contract()

    def test_port_cube_vertex_cannot_be_duplicated(self):
        def change(data):
            tier = next(t for t in data['tiers'].values() if t['parameters']['SEARCH_PORTS'] == 2)
            tier['parameters']['SEARCH_PORTS'] = 1
        self.mutate('cores/cpu14/verification/bounded-memory-sources.json', change)
        with self.assertRaises(finish.EvidenceError):
            finish.original_contract()

    def test_normative_plan_cannot_be_shortened(self):
        path = finish.ROOT / 'cores/cpu14/verification.md'
        path.write_text(path.read_text().split('## Environment', 1)[0] + '## Environment\nshorter')
        with self.assertRaises(finish.EvidenceError):
            finish.original_contract()

    def test_incomplete_campaign_never_writes_completion(self):
        path = finish.BASE / 'requirements.json'
        before = path.read_bytes()
        with patch.object(finish, 'collect', side_effect=finish.EvidenceError('missing required execution')):
            with self.assertRaises(finish.EvidenceError):
                finish.check(write_evidence=True, bind=True)
        self.assertEqual(path.read_bytes(), before)
        self.assertFalse(finish.OUT.exists())


class InheritedInventory(unittest.TestCase):
    def setUp(self):
        self.data = json.loads((ROOT / 'cores/cpu14/verification/inherited/sources.json').read_text())
        self.original = json.loads((ROOT / 'cores/cpu14/verification/inherited/original-contract.json').read_text())
        self.width = json.loads((ROOT / 'cores/cpu14/verification/inherited/width/sources.json').read_text())

    def check(self):
        finish.inherited_contracts(self.data, self.original, self.width)

    def test_all_unchanged_original_commands_and_profiles(self):
        self.check()

    def test_one_origin_missing_profile_cannot_hide_in_global_coverage(self):
        row = next(row for row in self.data['runs'] if row['profile'] == 3)
        row['profile'] = 2
        with self.assertRaises(finish.EvidenceError):
            self.check()

    def test_lowered_original_negative_is_rejected(self):
        row = next(row for row in self.data['runs'] if row.get('fatal_id'))
        row['fatal_id'] = 'UNRELATED_FAILURE'
        with self.assertRaises(finish.EvidenceError):
            self.check()

    def test_changed_affected_instance_count_is_rejected(self):
        self.data['tiers']['smp']['profile_instances'] = 0
        with self.assertRaises(finish.EvidenceError):
            self.check()

    def test_missing_internal_operand_control_is_rejected(self):
        controls = self.data['adapter_controls']
        controls.remove(next(row for row in controls if row['tier'] == 'uvm' and 'internal' in row['name']))
        with self.assertRaises(finish.EvidenceError):
            self.check()

    def test_wrong_multicore_durable_owner_control_is_rejected(self):
        row = next(row for row in self.data['adapter_controls']
                   if row['tier'] == 'soc' and 'durable-owner' in row['name'])
        row['standalone_fatal'] = 'UNRELATED_FAILURE'
        with self.assertRaises(finish.EvidenceError):
            self.check()

    def test_width_profile_duplication_is_rejected(self):
        self.width['runs'][-1]['profile'] = 0
        with self.assertRaises(finish.EvidenceError):
            self.check()


class MetadataPublication(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='cpu14-metadata-test-')
        self.addCleanup(self.temporary.cleanup)
        root = Path(self.temporary.name)
        self.names = ('curriculum/cpus.json', 'verification/suite-index.json', 'README.md',
                      'cores/cpu14/README.md', 'cores/cpu14/verification.md',
                      'cores/cpu14/wave-plan.md')
        for name in self.names:
            destination = root / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, destination)
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        for key, value in {'ROOT': root, 'BASE': root / 'cores/cpu14/verification',
                           'OUT': root / 'cores/cpu14/verification/evidence/qualification'}.items():
            self.stack.enter_context(patch.object(finish, key, value))
        self.result = {'status': 'pass', 'summary': {'requirements': 15,
                       'positive_runs': 2412, 'checker_negatives': 207}}

    def test_publication_is_idempotent_and_preserves_other_stages(self):
        course_before = finish.read(finish.ROOT / self.names[0])
        suites_before = finish.read(finish.ROOT / self.names[1])
        plan_before = (finish.BASE.parent / 'verification.md').read_text().split('## Environment', 1)[1]
        wave_before = (finish.BASE.parent / 'wave-plan.md').read_bytes()
        finish.publish_metadata(self.result)
        first = {name: (finish.ROOT / name).read_bytes() for name in self.names}
        finish.publish_metadata(self.result)
        self.assertEqual(first, {name: (finish.ROOT / name).read_bytes() for name in self.names})
        course_after = finish.read(finish.ROOT / self.names[0])
        suites_after = finish.read(finish.ROOT / self.names[1])
        self.assertEqual([row for row in course_before['cpus'] if row['id'] != 'cpu14'],
                         [row for row in course_after['cpus'] if row['id'] != 'cpu14'])
        self.assertEqual([row for row in suites_before['suites'] if row['cpu'] != 'cpu14'],
                         [row for row in suites_after['suites'] if row['cpu'] != 'cpu14'])
        self.assertEqual(plan_before, (finish.BASE.parent / 'verification.md').read_text().split('## Environment', 1)[1])
        self.assertEqual(wave_before, (finish.BASE.parent / 'wave-plan.md').read_bytes())

    def test_unqualified_result_cannot_publish_metadata(self):
        before = {name: (finish.ROOT / name).read_bytes() for name in self.names}
        for status, requirements in (('fail', 15), ('pass', 14)):
            self.result.update(status=status)
            self.result['summary']['requirements'] = requirements
            with self.assertRaises(finish.EvidenceError):
                finish.publish_metadata(self.result)
        self.assertEqual(before, {name: (finish.ROOT / name).read_bytes() for name in self.names})


def measured_fixture():
    runs, logs = [], {}
    for seed in (1, 42):
        name = 'fixture-' + str(seed)
        runs.append({'name': name, 'tier': 'core', 'status': 'pass',
                     'observations': {'tests': 36}, 'log_sha256': '0' * 64})
        lines = []
        for workload, mode, steering, stall in itertools.product(range(3), range(3), range(2), range(2)):
            lines.append('CPU14_W3_CORE_CASE ' + ' '.join(f'{key}={value}' for key, value in {
                'seed': seed, 'workload': workload, 'mode': mode, 'steering': steering, 'stall': stall,
                'width': 6, 'events': 248, 'cycles': 1000, 'reads': 12, 'remote': 3, 'bank_waits': 2}.items()))
        logs[name] = '\n'.join(lines)
    return {'report': {'runs': runs}, 'logs': logs}


class ObservedMeasurements(unittest.TestCase):
    def test_ipc_excludes_the_terminal_trap(self):
        result = finish.measurements(measured_fixture())
        self.assertEqual(len(result['cases']), 72)
        self.assertTrue(all(row['ipc'] == 0.247 for row in result['cases']))
        self.assertTrue(all(group['instructions'] == 12 * 247 for group in result['groups'].values()))

    def test_missing_point_is_rejected(self):
        data = measured_fixture()
        data['logs']['fixture-1'] = '\n'.join(data['logs']['fixture-1'].splitlines()[1:])
        with self.assertRaises(finish.EvidenceError):
            finish.measurements(data)

    def test_duplicate_point_cannot_replace_a_missing_configuration(self):
        data = measured_fixture()
        lines = data['logs']['fixture-1'].splitlines()
        lines[-1] = lines[0]
        data['logs']['fixture-1'] = '\n'.join(lines)
        with self.assertRaises(finish.EvidenceError):
            finish.measurements(data)

    def test_negative_run_cannot_contribute_measurements(self):
        data = measured_fixture()
        data['report']['runs'][0]['status'] = 'expected_failure'
        with self.assertRaises(finish.EvidenceError):
            finish.measurements(data)

    def test_invalid_retirement_or_cycle_count_is_rejected(self):
        for old, new in [('events=248', 'events=247'), ('cycles=1000', 'cycles=0')]:
            with self.subTest(field=old):
                data = measured_fixture()
                data['logs']['fixture-1'] = data['logs']['fixture-1'].replace(old, new)
                with self.assertRaises(finish.EvidenceError):
                    finish.measurements(data)


class RecoveryTeaching(unittest.TestCase):
    def setUp(self):
        report = json.loads((ROOT / 'cores/cpu14/verification/evidence/recovery-composition/report.json').read_text())
        with zipfile.ZipFile(ROOT / report['execution_archive']['path']) as bundle:
            logs = {row['name']: bundle.read('results/' + row['name'] + '.log').decode()
                    for row in report['runs']}
        self.campaign = {'report': report, 'logs': logs}

    def test_trace_uses_actual_checked_edges(self):
        trace = finish.teaching_trace(self.campaign)
        self.assertEqual(trace['defined'], 8)
        self.assertEqual({tuple(row['domain'][key] for key in ('branch_older', 'completed', 'probe'))
                          for row in trace['cases']}, set(itertools.product(range(2), repeat=3)))
        for row in trace['cases']:
            self.assertEqual(row['edge']['commit_ready'], 1)
            self.assertIn('cycle=' + str(row['edge']['cycle']), self.campaign['logs'][row['run']])

    def test_unpaired_marker_cannot_become_a_teaching_trace(self):
        name = next(row['name'] for row in self.campaign['report']['runs']
                    if row['status'] == 'pass' and row['seed'] == 1)
        lines = self.campaign['logs'][name].splitlines()
        del lines[next(i for i, line in enumerate(lines) if line.startswith('CPU14_RECOVERY_EDGE '))]
        self.campaign['logs'][name] = '\n'.join(lines)
        with self.assertRaises(finish.EvidenceError):
            finish.teaching_trace(self.campaign)

    def test_failed_run_cannot_supply_the_trace(self):
        for row in self.campaign['report']['runs']:
            row['status'] = 'expected_failure'
        with self.assertRaises(finish.EvidenceError):
            finish.teaching_trace(self.campaign)


if __name__ == '__main__':
    unittest.main(verbosity=2)
